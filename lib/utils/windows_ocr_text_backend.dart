// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Bir OCR motorunun tek bir satır için döndürdüğü, ham (piksel) görüntü
/// koordinatlarındaki sonuç. Sayfa/point uzayına dönüşüm çağıran tarafta
/// yapılır (bkz. OcrTextBlock.toCanvasRect benzeri mantık).
class WindowsOcrLine {
  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  const WindowsOcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });
}

/// Windows için google_mlkit_text_recognition'ın yerine geçen, gerçek
/// bounding-box döndüren OCR arka ucu. google_mlkit_text_recognition
/// paketi yalnızca Android/iOS platform implementasyonuna sahiptir (bkz.
/// paketin pubspec.yaml'ında `windows:` girdisinin bulunmaması) — bu yüzden
/// Windows'ta aynı MethodChannel'ı çağırmak `MissingPluginException` fırlatır.
/// Bunun yerine işletim sistemine yerleşik Windows.Media.Ocr (WinRT) motorunu
/// PowerShell üzerinden kullanıyoruz: tamamen offline çalışır, ek bağımlılık
/// gerektirmez ve satır bazında bounding box döndürür.
class WindowsOcrTextBackend {
  static const String _psScript = r'''
param([string]$imagePath)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null
    [void][Windows.Media.Ocr.OcrEngine, Windows.Media.Ocr, ContentType=WindowsRuntime]
    [void][Windows.Storage.StorageFile, Windows.Storage, ContentType=WindowsRuntime]
    [void][Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    [void][Windows.Graphics.Imaging.SoftwareBitmap, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    [void][Windows.Globalization.Language, Windows.Globalization, ContentType=WindowsRuntime]

    function Await {
        param($Task, [Type]$ResultType)
        $method = ([System.WindowsRuntimeSystemExtensions].GetMethods() |
            Where-Object { $_.Name -eq 'AsTask' -and
                           $_.GetParameters().Count -eq 1 -and
                           $_.IsGenericMethodDefinition } |
            Select-Object -First 1)
        $generic = $method.MakeGenericMethod($ResultType)
        $netTask = $generic.Invoke($null, @($Task))
        $netTask.Wait(20000) | Out-Null
        if (-not $netTask.IsCompleted) { throw [System.TimeoutException]::new('OCR wait timeout') }
        $netTask.Result
    }

    $absPath = (Resolve-Path $imagePath).Path
    $file    = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($absPath)) ([Windows.Storage.StorageFile])
    $stream  = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
    $bitmap  = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])

    $lines = [System.Collections.Generic.List[object]]::new()
    $langsToTry = @("tr-TR", "en-US")
    $usedLang = $null
    foreach ($langTag in $langsToTry) {
        try {
            $lang   = [Windows.Globalization.Language]::new($langTag)
            $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)
            if ($null -eq $engine) { continue }
            $ocr = Await ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
            if ($ocr.Lines.Count -gt 0) {
                $usedLang = $langTag
                foreach ($line in $ocr.Lines) {
                    $minX = [double]::MaxValue; $minY = [double]::MaxValue
                    $maxX = [double]::MinValue; $maxY = [double]::MinValue
                    foreach ($word in $line.Words) {
                        $r = $word.BoundingRect
                        if ($r.X -lt $minX) { $minX = $r.X }
                        if ($r.Y -lt $minY) { $minY = $r.Y }
                        if (($r.X + $r.Width) -gt $maxX) { $maxX = $r.X + $r.Width }
                        if (($r.Y + $r.Height) -gt $maxY) { $maxY = $r.Y + $r.Height }
                    }
                    if ($minX -eq [double]::MaxValue) { continue }
                    $lines.Add([ordered]@{
                        t = $line.Text
                        x = $minX
                        y = $minY
                        w = ($maxX - $minX)
                        h = ($maxY - $minY)
                    })
                }
                break
            }
        } catch { continue }
    }

    $stream.Dispose()

    $resultObj = [ordered]@{
        imageWidth  = $bitmap.PixelWidth
        imageHeight = $bitmap.PixelHeight
        lines       = $lines
    }
    Write-Output ($resultObj | ConvertTo-Json -Compress -Depth 6)
} catch {
    [Console]::Error.WriteLine("inkflow OCR error: $_")
    Write-Output (@{ imageWidth = 0; imageHeight = 0; lines = @() } | ConvertTo-Json -Compress)
}
''';

  /// Verilen görüntü dosyasını OCR'dan geçirir ve satır bazında metin +
  /// piksel-uzayı bounding box döndürür. Görüntünün gerçek piksel boyutunu
  /// (`imageWidth`/`imageHeight`) da döndürür ki çağıran taraf, render
  /// sırasında kullanılan ölçeği bilmeden de doğru sayfa-uzayı dönüşümü
  /// yapabilsin.
  static Future<({List<WindowsOcrLine> lines, double imageWidth, double imageHeight})>
      recognizeImageFile(String imagePath) async {
    if (!Platform.isWindows) {
      return (lines: <WindowsOcrLine>[], imageWidth: 0.0, imageHeight: 0.0);
    }
    try {
      final tempDir = await getTemporaryDirectory();
      final ts = DateTime.now().microsecondsSinceEpoch;
      final psPath = '${tempDir.path}\\inkflow_ocr_txt_$ts.ps1';
      await File(psPath).writeAsString(_psScript);

      final process = await Process.start(
        'powershell',
        [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          psPath,
          '-imagePath',
          imagePath,
        ],
        runInShell: false,
      );
      final stdoutBuf = StringBuffer();
      final stderrBuf = StringBuffer();
      process.stdout.transform(utf8.decoder).listen(stdoutBuf.write);
      process.stderr.transform(utf8.decoder).listen(stderrBuf.write);
      final int exitCode = await process.exitCode.timeout(
        const Duration(seconds: 25),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      final resultStdout = stdoutBuf.toString();
      final resultStderr = stderrBuf.toString();

      try {
        File(psPath).deleteSync();
      } catch (_) {}

      final output = resultStdout.trim();
      if (resultStderr.trim().isNotEmpty) {
        // Betiğin iç try/catch'i her zaman geçerli bir JSON (0 satırlı)
        // döndürür, bu yüzden stdout asla boş değildir — asıl hata (ör.
        // eksik OCR dil paketi) yalnızca stderr'de görünür; aksi hâlde bu
        // tamamen sessizce yutuluyor ve "düğmeye basıyorum ama bir şey
        // olmuyor" gibi teşhis edilemez bir davranışa yol açıyordu.
        print('[WindowsOcrTextBackend] PowerShell stderr: $resultStderr');
      }
      if (output.isEmpty) {
        if (exitCode != 0) {
          print('[WindowsOcrTextBackend] PowerShell hata (exit $exitCode)');
        }
        return (lines: <WindowsOcrLine>[], imageWidth: 0.0, imageHeight: 0.0);
      }

      final Map<String, dynamic> decoded = jsonDecode(output) as Map<String, dynamic>;
      final double imgW = (decoded['imageWidth'] as num?)?.toDouble() ?? 0.0;
      final double imgH = (decoded['imageHeight'] as num?)?.toDouble() ?? 0.0;
      final rawLines = decoded['lines'];
      final List<WindowsOcrLine> lines = [];
      if (rawLines is List) {
        for (final item in rawLines) {
          if (item is Map) {
            lines.add(WindowsOcrLine(
              text: (item['t'] ?? '').toString(),
              left: (item['x'] as num?)?.toDouble() ?? 0.0,
              top: (item['y'] as num?)?.toDouble() ?? 0.0,
              width: (item['w'] as num?)?.toDouble() ?? 0.0,
              height: (item['h'] as num?)?.toDouble() ?? 0.0,
            ));
          }
        }
      } else if (rawLines is Map) {
        // PowerShell tek elemanlı diziyi obje olarak serileştirebilir.
        lines.add(WindowsOcrLine(
          text: (rawLines['t'] ?? '').toString(),
          left: (rawLines['x'] as num?)?.toDouble() ?? 0.0,
          top: (rawLines['y'] as num?)?.toDouble() ?? 0.0,
          width: (rawLines['w'] as num?)?.toDouble() ?? 0.0,
          height: (rawLines['h'] as num?)?.toDouble() ?? 0.0,
        ));
      }

      return (lines: lines, imageWidth: imgW, imageHeight: imgH);
    } catch (e) {
      print('[WindowsOcrTextBackend] Hata: $e');
      return (lines: <WindowsOcrLine>[], imageWidth: 0.0, imageHeight: 0.0);
    }
  }
}
