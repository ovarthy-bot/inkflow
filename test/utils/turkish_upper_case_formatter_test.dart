import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/utils/turkish_upper_case_formatter.dart';

TextEditingValue _format(String text, {int? caret}) {
  const formatter = TurkishUpperCaseFormatter();
  final newValue = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: caret ?? text.length),
  );
  return formatter.formatEditUpdate(TextEditingValue.empty, newValue);
}

void main() {
  test('i harfi Türkçe kurala göre İ olur', () {
    expect(_format('tamir').text, 'TAMİR');
    expect(_format('i').text, 'İ');
  });

  test('ı harfi I olur', () {
    expect(_format('ılık').text, 'ILIK');
  });

  test('Türkçe karakterler büyütülür', () {
    expect(_format('çığöşü').text, 'ÇIĞÖŞÜ');
  });

  test('zaten büyük harfli metin değişmez', () {
    final value = _format('TAMAM');
    expect(value.text, 'TAMAM');
  });

  test('imleç konumu korunur', () {
    final value = _format('tamam', caret: 2);
    expect(value.text, 'TAMAM');
    expect(value.selection.baseOffset, 2);
  });

  test('klavye kelime yazarken (composing) metne dokunmaz', () {
    const formatter = TurkishUpperCaseFormatter();
    const newValue = TextEditingValue(
      text: 'tam',
      selection: TextSelection.collapsed(offset: 3),
      composing: TextRange(start: 0, end: 3),
    );
    final value = formatter.formatEditUpdate(TextEditingValue.empty, newValue);
    expect(value.text, 'tam');
    expect(value.composing, const TextRange(start: 0, end: 3));
  });

  test('uzunluğu değişen dönüşüm karakteri olduğu gibi bırakır', () {
    expect(_format('straße').text.length, 'straße'.length);
  });
}
