// ignore_for_file: avoid_print
import 'dart:io' show Platform;
import 'package:material_ui/material_ui.dart' hide Ink;
import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart';
import '../data/models/inknote_model.dart' as model;
import 'windows_ocr_helper.dart';

const _ocrLanguages = ['tr', 'en-US'];

// Strokes closer than this distance (in canvas units) are grouped as one word
const double _strokeGroupingDistance = 120.0;

// How many top candidates to keep per recognition call
const int _topCandidatesPerGroup = 3;

class OcrService {
  final DigitalInkRecognizerModelManager? _modelManager;
  final Map<String, DigitalInkRecognizer> _recognizers = {};

  OcrService()
    : _modelManager = (Platform.isAndroid || Platform.isIOS)
          ? DigitalInkRecognizerModelManager()
          : null {
    if (Platform.isAndroid || Platform.isIOS) {
      for (final lang in _ocrLanguages) {
        _recognizers[lang] = DigitalInkRecognizer(languageCode: lang);
      }
    }
  }

  Future<void> downloadModelsIfNeeded() async {
    if (_modelManager == null) return;
    for (final lang in _ocrLanguages) {
      try {
        final isDownloaded = await _modelManager.isModelDownloaded(lang);
        if (!isDownloaded) {
          await _modelManager.downloadModel(lang);
        }
      } catch (e) {
        print('[OCR] Failed to download model: $e');
      }
    }
  }

  /// Groups strokes by proximity so each group represents a single word/phrase.
  /// Strokes whose bounding-box centres are within [_strokeGroupingDistance]
  /// of each other (in canvas coordinates) are placed in the same group.
  List<List<model.Stroke>> _groupStrokes(List<model.Stroke> strokes) {
    // Only include opaque strokes
    final valid = strokes.where((s) {
      if (s.points.isEmpty) return false;
      int alpha = 255;
      if (s.color.startsWith('#')) {
        final hex = s.color.substring(1);
        if (hex.length == 8) {
          alpha = int.parse(hex.substring(0, 2), radix: 16);
        }
      }
      return alpha >= 200; // Skip highlighter (semi-transparent)
    }).toList();

    if (valid.isEmpty) return [];

    // Compute centroid for each stroke
    Offset centroid(model.Stroke s) {
      double sx = 0, sy = 0;
      for (final p in s.points) {
        sx += p.x;
        sy += p.y;
      }
      return Offset(sx / s.points.length, sy / s.points.length);
    }

    // Simple greedy grouping: assign each stroke to the nearest existing group
    // whose centroid is within the threshold; otherwise start a new group.
    final List<List<model.Stroke>> groups = [];
    final List<Offset> groupCentroids = [];

    for (final stroke in valid) {
      final c = centroid(stroke);
      double bestDist = double.infinity;
      int bestIdx = -1;

      for (int i = 0; i < groupCentroids.length; i++) {
        final d = (groupCentroids[i] - c).distance;
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }

      if (bestIdx >= 0 && bestDist <= _strokeGroupingDistance) {
        groups[bestIdx].add(stroke);
        // Update group centroid (running average)
        final n = groups[bestIdx].length;
        groupCentroids[bestIdx] = Offset(
          (groupCentroids[bestIdx].dx * (n - 1) + c.dx) / n,
          (groupCentroids[bestIdx].dy * (n - 1) + c.dy) / n,
        );
      } else {
        groups.add([stroke]);
        groupCentroids.add(c);
      }
    }

    return groups;
  }

  Ink _buildInkFromGroup(List<model.Stroke> strokes) {
    final ink = Ink();
    int syntheticTimeMs = DateTime.now().millisecondsSinceEpoch;
    for (final stroke in strokes) {
      final inkStroke = Stroke();
      int? previousTime;
      for (final point in stroke.points) {
        // We don't have timeMs in the new Point model, so we simulate time completely
        final int safeTime = previousTime == null
            ? syntheticTimeMs
            : previousTime + 15;
        inkStroke.points.add(StrokePoint(x: point.x, y: point.y, t: safeTime));
        previousTime = safeTime;
        syntheticTimeMs = safeTime;
      }
      if (inkStroke.points.length == 1) {
        final p = inkStroke.points.first;
        inkStroke.points.add(
          StrokePoint(x: p.x + 0.5, y: p.y + 0.5, t: p.t + 15),
        );
      }
      if (inkStroke.points.isNotEmpty) {
        ink.strokes.add(inkStroke);
        syntheticTimeMs += 50;
      }
    }
    return ink;
  }

  /// Recognizes a single ink group and returns the top [_topCandidatesPerGroup]
  /// candidates across all configured languages.
  Future<List<String>> _recognizeGroup(
    List<model.Stroke> group,
    WritingArea writingArea,
  ) async {
    final ink = _buildInkFromGroup(group);
    if (ink.strokes.isEmpty) return [];

    if (_recognizers.isEmpty) return []; // Skip on unsupported platforms

    final context = DigitalInkRecognitionContext(writingArea: writingArea);

    // Collect candidates from all language recognizers
    final Map<String, int> scoreMap = {};
    for (final lang in _ocrLanguages) {
      try {
        final candidates = await _recognizers[lang]!.recognize(
          ink,
          context: context,
        );
        for (int i = 0; i < candidates.length; i++) {
          final text = candidates[i].text.trim();
          if (text.isEmpty) continue;
          // Lower index = better candidate → lower score = better
          scoreMap[text] = (scoreMap[text] ?? 9999) < i ? scoreMap[text]! : i;
        }
      } catch (e) {
        print('[OCR] Recognition error for lang=$lang: $e');
      }
    }

    if (scoreMap.isEmpty) return [];

    final sorted = scoreMap.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));

    return sorted.take(_topCandidatesPerGroup).map((e) => e.key).toList();
  }

  /// Recognizes all strokes and returns a rich content string containing:
  /// - The best candidate for each stroke group (top line)
  /// - All alternative candidates (for search indexing)
  ///
  /// Example result: "Merhaba TC-LOK\n[alts: Merhaba|Merhaba|TC-L0K|TC-LOK]"
  Future<String> recognizeStrokes(List<model.Stroke> strokes) async {
    if (strokes.isEmpty) return '';

    // Windows platformu: dart:ui PNG render → PowerShell Windows.Media.Ocr
    if (Platform.isWindows) {
      return await WindowsOcrHelper.recognizeStrokes(strokes);
    }

    try {
      await downloadModelsIfNeeded();

      final groups = _groupStrokes(strokes);
      if (groups.isEmpty) return '';

      // Sort groups left-to-right, top-to-bottom (reading order)
      // Use the Y of the first stroke's first point as the primary sort key
      groups.sort((a, b) {
        final ay = a.first.points.first.y;
        final by = b.first.points.first.y;
        if ((ay - by).abs() > 60) return ay.compareTo(by);
        // Same line → sort by X
        return a.first.points.first.x.compareTo(b.first.points.first.x);
      });

      // Determine the bounding writing area from the actual stroke positions
      double minX = double.infinity, minY = double.infinity;
      double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
      for (final group in groups) {
        for (final stroke in group) {
          for (final pt in stroke.points) {
            if (pt.x < minX) minX = pt.x;
            if (pt.y < minY) minY = pt.y;
            if (pt.x > maxX) maxX = pt.x;
            if (pt.y > maxY) maxY = pt.y;
          }
        }
      }
      final writingArea = WritingArea(
        width: (maxX - minX).clamp(100, 800),
        height: (maxY - minY).clamp(60, 1131),
      );

      final List<String> bestPerGroup = [];
      final Set<String> allCandidates = {};

      for (final group in groups) {
        final candidates = await _recognizeGroup(group, writingArea);
        if (candidates.isNotEmpty) {
          bestPerGroup.add(candidates.first);
          allCandidates.addAll(candidates);
        }
      }

      if (bestPerGroup.isEmpty) return '';

      // Build the content string:
      // Line 1: best recognition per group (space-separated) — human readable
      // Line 2: all candidates joined by space — for search indexing
      final bestLine = bestPerGroup.join(' ');
      final allLine = allCandidates.join(' ');

      // Return combined so searching finds any variant
      return '$bestLine\n$allLine';
    } catch (e) {
      print('[OCR] recognizeStrokes error: $e');
      return '';
    }
  }

  void dispose() {
    for (final recognizer in _recognizers.values) {
      recognizer.close();
    }
  }
}
