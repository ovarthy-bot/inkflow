import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'math_recognition_service.dart';

/// Windows için MyScript iink tabanlı matematik tanıma backend'i.
///
/// MyScript'in .NET SDK'sı (MyScript.InteractiveInk.Wpf) doğrudan Dart/
/// Flutter'dan çağrılamaz (native .NET interop) -- bu yüzden, bu projedeki
/// windows_ocr_text_backend.dart'ın PowerShell'e kabuk açma deseniyle aynı
/// felsefeyle, ayrı bir .NET Framework 4.8.1 konsol yardımcı işlemine
/// (windows/myscript_helper/, derlenmiş hâli inkflow.exe'nin yanındaki
/// "myscript/" klasörüne kopyalanır -- bkz. windows/CMakeLists.txt) stroke
/// verisini bir JSON dosyasıyla gönderip sonucu başka bir JSON dosyasından
/// okuyarak çalışır.
///
/// ÖNEMLİ: Yardımcı .exe'nin adı ("com.example.inkflow.exe") MyScript
/// sertifikasının bağlı olduğu kimlikle AYNI olmalıdır -- bkz.
/// windows/myscript_helper/MyScriptMathHelper.csproj'daki not.
class MyScriptWindowsBackend implements MathRecognizerBackend {
  static const String _helperExeName = 'com.example.inkflow.exe';

  // Dart tarafındaki ink koordinatları (mantıksal piksel) ile motorun
  // beklediği milimetre arasındaki ölçek -- yardımcı işlemdeki varsayılanla
  // (bkz. HelperInput.ScaleUnitsPerMm) aynı olmalı.
  static const double _scaleUnitsPerMm = 10.0;

  String? _helperExePath;

  @override
  Future<void> init() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidate = p.join(exeDir, 'myscript', _helperExeName);
    if (await File(candidate).exists()) {
      _helperExePath = candidate;
    }
  }

  @override
  Future<MathRecognitionResult> recognize(List<MathInkStroke> strokes) async {
    final exePath = _helperExePath;
    if (exePath == null) {
      throw const MathRecognitionUnavailableException(
        'MyScript matematik tanıma bileşeni bulunamadı (windows/myscript_helper '
        'derlenip "flutter build windows" ile paketlenmemiş olabilir).',
      );
    }

    final tempDir = await Directory.systemTemp.createTemp('inkflow_myscript_');
    try {
      final inputFile = File(p.join(tempDir.path, 'input.json'));
      final outputFile = File(p.join(tempDir.path, 'output.json'));

      await inputFile.writeAsString(jsonEncode(_buildInput(strokes)));

      final result = await Process.run(exePath, [
        inputFile.path,
        outputFile.path,
      ]);

      if (!await outputFile.exists()) {
        throw MathRecognitionUnavailableException(
          'MyScript yardımcı işlemi beklenmedik şekilde sonlandı '
          '(exit code ${result.exitCode}): ${result.stderr}',
        );
      }

      final output =
          jsonDecode(await outputFile.readAsString()) as Map<String, dynamic>;
      final error = output['error'] as String?;
      if (error != null) {
        throw MathRecognitionUnavailableException(error);
      }
      final latex = (output['latex'] as String?) ?? '';
      return MathRecognitionResult(latex: latex);
    } finally {
      await tempDir.delete(recursive: true);
    }
  }

  Map<String, dynamic> _buildInput(List<MathInkStroke> strokes) {
    return {
      'scaleUnitsPerMm': _scaleUnitsPerMm,
      'strokes': strokes
          .map(
            (stroke) => stroke
                .map(
                  (pt) => {
                    'x': pt.x,
                    'y': pt.y,
                    't': pt.tMs,
                    'p': pt.pressure,
                  },
                )
                .toList(),
          )
          .toList(),
    };
  }

  @override
  void dispose() {}
}
