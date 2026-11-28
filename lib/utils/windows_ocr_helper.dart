// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import '../data/models/inknote_model.dart' as model;

/// Windows platformu için OCR yardımcı sınıfı.
/// Stroke'ları PNG resme çevirir, ardından PowerShell aracılığıyla
/// Windows'un yerleşik Windows.Media.Ocr motoruyla metin tanıma yapar.
/// Türkçe ve İngilizce dil desteği sunar.
class WindowsOcrHelper {
  /// PowerShell scripti: Windows.Media.Ocr (WinRT) üzerinden Türkçe+İngilizce OCR
  static const String _psOcrScript = r'''
param([string]$imagePath)
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null

    # WinRT tiplerini yükle
    [void][Windows.Media.Ocr.OcrEngine, Windows.Media.Ocr, ContentType=WindowsRuntime]
    [void][Windows.Storage.StorageFile, Windows.Storage, ContentType=WindowsRuntime]
    [void][Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    [void][Windows.Graphics.Imaging.SoftwareBitmap, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    [void][Windows.Globalization.Language, Windows.Globalization, ContentType=WindowsRuntime]

    # WinRT async bekleyici yardımcı fonksiyon
    function Await {
        param($Task, [Type]$ResultType)
        $method = ([System.WindowsRuntimeSystemExtensions].GetMethods() |
            Where-Object { $_.Name -eq 'AsTask' -and
                           $_.GetParameters().Count -eq 1 -and
                           $_.IsGenericMethodDefinition } |
            Select-Object -First 1)
        $generic  = $method.MakeGenericMethod($ResultType)
        $netTask  = $generic.Invoke($null, @($Task))
        $netTask.Wait(20000) | Out-Null
        if (-not $netTask.IsCompleted) { throw [System.TimeoutException]::new('OCR wait timeout') }
        $netTask.Result
    }

    $allText = [System.Collections.Generic.List[string]]::new()

    foreach ($langTag in @("tr-TR", "en-US")) {
        try {
            $lang   = [Windows.Globalization.Language]::new($langTag)
            $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)
            if ($null -eq $engine) { continue }

            $absPath = (Resolve-Path $imagePath).Path
            $file    = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($absPath)) `
                             ([Windows.Storage.StorageFile])
            $stream  = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) `
                             ([Windows.Storage.Streams.IRandomAccessStream])
            $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) `
                             ([Windows.Graphics.Imaging.BitmapDecoder])
            $bitmap  = Await ($decoder.GetSoftwareBitmapAsync()) `
                             ([Windows.Graphics.Imaging.SoftwareBitmap])
            $ocr     = Await ($engine.RecognizeAsync($bitmap)) `
                             ([Windows.Media.Ocr.OcrResult])

            $text = $ocr.Text.Trim()
            if ($text.Length -gt 0) { $allText.Add($text) }
            $stream.Dispose()
        } catch { <# Dil paketi yüklü değilse sessizce geç #> }
    }

    if ($allText.Count -gt 0) {
        Write-Output ($allText -join " ")
    } else {
        Write-Output ""
    }
} catch {
    Write-Output ""
}
''';

  /// Stroke listesini alır, PNG'ye çevirir, OCR çalıştırır ve metin döner.
  static Future<String> recognizeStrokes(List<model.Stroke> strokes) async {
    if (strokes.isEmpty) return '';
    try {
      // 1. Stroke'ları PNG'ye çevir
      final pngBytes = await _renderStrokesToPng(strokes);
      if (pngBytes == null || pngBytes.isEmpty) return '';

      // 2. Geçici dosyalara yaz
      final tempDir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final pngPath = '${tempDir.path}\\inkflow_ocr_$ts.png';
      final psPath = '${tempDir.path}\\inkflow_ocr_$ts.ps1';

      await File(pngPath).writeAsBytes(pngBytes);
      await File(psPath).writeAsString(_psOcrScript);

      // 3. PowerShell çalıştır
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        psPath,
        '-imagePath',
        pngPath,
      ], runInShell: false);

      // 4. Temizlik
      try {
        File(pngPath).deleteSync();
      } catch (_) {}
      try {
        File(psPath).deleteSync();
      } catch (_) {}

      final output = (result.stdout as String).trim();
      if (result.exitCode != 0 && output.isEmpty) {
        final err = (result.stderr as String).trim();
        print('[WindowsOCR] PowerShell hata: $err');
      }
      return output;
    } catch (e) {
      print('[WindowsOCR] Hata: $e');
      return '';
    }
  }

  /// Stroke'ları yüksek çözünürlüklü beyaz arka planlı PNG'ye dönüştürür.
  static Future<Uint8List?> _renderStrokesToPng(
    List<model.Stroke> strokes,
  ) async {
    // Yalnızca opak stroke'ları al (highlighter'ı atla)
    final visible = strokes.where((s) {
      if (s.points.isEmpty) return false;
      if (s.color.startsWith('#') && s.color.length == 9) {
        final alpha = int.tryParse(s.color.substring(1, 3), radix: 16) ?? 255;
        return alpha >= 200;
      }
      return true;
    }).toList();

    if (visible.isEmpty) return null;

    // Sınırlayıcı kutu hesapla
    double minX = double.infinity,
        minY = double.infinity,
        maxX = double.negativeInfinity,
        maxY = double.negativeInfinity;

    for (final stroke in visible) {
      for (final pt in stroke.points) {
        if (pt.x < minX) minX = pt.x;
        if (pt.y < minY) minY = pt.y;
        if (pt.x > maxX) maxX = pt.x;
        if (pt.y > maxY) maxY = pt.y;
      }
    }

    const double padding = 30.0;
    const double scale = 2.5; // Daha yüksek çözünürlük → daha iyi OCR

    final double w = ((maxX - minX) + padding * 2) * scale;
    final double h = ((maxY - minY) + padding * 2) * scale;

    if (w < 10 || h < 10) return null;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);

    // Beyaz arka plan
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = Colors.white);

    // Stroke'ları çiz
    final strokePaint = Paint()
      ..color = Colors.black
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0 * scale;

    for (final stroke in visible) {
      if (stroke.points.length < 2) {
        // Tek nokta → küçük daire çiz
        final pt = stroke.points.first;
        canvas.drawCircle(
          Offset(
            (pt.x - minX + padding) * scale,
            (pt.y - minY + padding) * scale,
          ),
          strokePaint.strokeWidth / 2,
          strokePaint..style = PaintingStyle.fill,
        );
        strokePaint.style = PaintingStyle.stroke;
        continue;
      }

      final path = Path();
      final first = stroke.points.first;
      path.moveTo(
        (first.x - minX + padding) * scale,
        (first.y - minY + padding) * scale,
      );

      for (int i = 1; i < stroke.points.length; i++) {
        path.lineTo(
          (stroke.points[i].x - minX + padding) * scale,
          (stroke.points[i].y - minY + padding) * scale,
        );
      }

      canvas.drawPath(path, strokePaint);
    }

    final picture = recorder.endRecording();
    final img = await picture.toImage(w.ceil(), h.ceil());
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }
}
