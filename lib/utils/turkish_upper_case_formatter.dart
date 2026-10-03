import 'package:flutter/services.dart';

import '../services/suggestion/turkish_text.dart';

/// Yazılan metni anında Türkçe kurallarıyla büyük harfe çevirir (i → İ, ı → I).
/// Her karakter yine tek karakter kalacak şekilde dönüştürülür; böylece imleç ve
/// seçim konumları kaymaz. Uzunluğu değişecek bir dönüşüm (ör. 'ß' → 'SS') olursa
/// karakter olduğu gibi bırakılır.
class TurkishUpperCaseFormatter extends TextInputFormatter {
  const TurkishUpperCaseFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // Klavye kelimeyi yazarken (composing) metne dokunulmaz: metin uygulama
    // tarafında değişince Samsung klavyesinin tahmin çubuğu sıfırlanıyor. Kelime
    // bitince (composing kapanınca) dönüşüm uygulanır.
    if (!newValue.composing.isCollapsed) return newValue;
    final buffer = StringBuffer();
    for (final rune in newValue.text.runes) {
      final ch = String.fromCharCode(rune);
      final upper = TurkishText.toUpper(ch);
      buffer.write(upper.length == ch.length ? upper : ch);
    }
    final converted = buffer.toString();
    if (converted == newValue.text) return newValue;
    return newValue.copyWith(text: converted);
  }
}
