import 'package:flutter/services.dart';
import 'math_recognition_service.dart';

/// Android için MyScript iink tabanlı matematik tanıma backend'i.
///
/// Windows tarafında (myscript_windows_backend.dart) uçtan uca doğrulanan
/// mimariyle birebir aynı ("Raw Content" + SetItemsType("Math") + konfigüra-
/// syon enjeksiyonu, bkz. MyScriptMathEngine.kt) -- buradaki fark yalnızca
/// ayrı bir yardımcı process yerine doğrudan bir MethodChannel üzerinden
/// native Kotlin koduna gitmesi (Android'de ayrı process'e gerek yok, iink
/// SDK'sı doğrudan JVM içinde, proje APK'sının kendi doğal diliyle çalışıyor).
class MyScriptAndroidBackend implements MathRecognizerBackend {
  static const MethodChannel _channel = MethodChannel('inkflow/myscript_math');

  // Dart tarafındaki ink koordinatları (mantıksal piksel) ile motorun
  // beklediği milimetre arasındaki ölçek -- Windows tarafındaki varsayılanla
  // aynı olmalı (bkz. myscript_windows_backend.dart).
  static const double _scaleUnitsPerMm = 10.0;

  @override
  Future<void> init() async {}

  @override
  Future<MathRecognitionResult> recognize(List<MathInkStroke> strokes) async {
    try {
      final latex = await _channel.invokeMethod<String>('recognize', {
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
      });
      return MathRecognitionResult(latex: latex ?? '');
    } on PlatformException catch (e) {
      throw MathRecognitionUnavailableException(
        e.message ?? 'MyScript matematik tanıma başarısız oldu.',
      );
    } on MissingPluginException {
      throw const MathRecognitionUnavailableException(
        'MyScript matematik tanıma bileşeni bu cihazda bulunamadı.',
      );
    }
  }

  @override
  void dispose() {}
}
