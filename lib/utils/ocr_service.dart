import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart';
import '../../data/models/note_model.dart' as model;

class OcrService {
  final DigitalInkRecognizer _digitalInkRecognizer;
  final DigitalInkRecognizerModelManager _modelManager;
  final String _language = 'tr'; // You can change this to 'en-US' or provide a setting

  OcrService()
      : _digitalInkRecognizer = DigitalInkRecognizer(languageCode: 'tr'),
        _modelManager = DigitalInkRecognizerModelManager();

  Future<void> downloadModelIfNeeded() async {
    final bool isDownloaded = await _modelManager.isModelDownloaded(_language);
    if (!isDownloaded) {
      await _modelManager.downloadModel(_language);
    }
  }

  Future<String> recognizeStrokes(List<model.StrokeData> strokes) async {
    if (strokes.isEmpty) return '';

    try {
      await downloadModelIfNeeded();

      final ink = Ink();
      int globalTimeMs = 0;
      for (final stroke in strokes) {
        if (stroke.isEraser) continue; // Skip eraser strokes

        final inkStroke = Stroke();
        for (final point in stroke.points) {
          int t = point.timeMs ?? globalTimeMs;
          inkStroke.points.add(StrokePoint(
            x: point.dx,
            y: point.dy,
            t: t,
          ));
          if (point.timeMs == null) {
            globalTimeMs += 15; // Mock time since we don't store it
          } else {
            globalTimeMs = point.timeMs!;
          }
        }
        if (stroke.points.isNotEmpty && stroke.points.first.timeMs == null) {
          globalTimeMs += 200; // Mock gap between strokes
        }
        ink.strokes.add(inkStroke);
      }

      if (ink.strokes.isEmpty) return '';

      final List<RecognitionCandidate> candidates =
          await _digitalInkRecognizer.recognize(ink);

      if (candidates.isNotEmpty) {
        return candidates.first.text;
      }
    } catch (e) {
      print('OCR Error: $e');
    }

    return '';
  }

  void dispose() {
    _digitalInkRecognizer.close();
  }
}
