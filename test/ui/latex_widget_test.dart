import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/widgets/latex_widget.dart';
import 'package:inkflow/data/models/inknote_model.dart';

void main() {
  testWidgets('LatexWidget renders valid TeX without throwing', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LatexWidget(tex: r'\frac{a}{b} + \sqrt{x}')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('LatexWidget shows an inline red warning for invalid TeX', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LatexWidget(tex: r'\frac{a}{')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final text = tester.widget<Text>(find.textContaining('Geçersiz LaTeX'));
    expect(text.style?.color, Colors.red);
  });

  test('LatexData toJson/fromJson round-trip preserves fields', () {
    final original = LatexData(
      id: '1',
      tex: r'E=mc^2',
      x: 10,
      y: 20,
      width: 150,
      height: 60,
      rotation: 0.5,
      colorValue: 0xFF112233,
      fontSize: 30,
    );

    final restored = LatexData.fromJson(original.toJson());

    expect(restored.id, original.id);
    expect(restored.tex, original.tex);
    expect(restored.x, original.x);
    expect(restored.y, original.y);
    expect(restored.width, original.width);
    expect(restored.height, original.height);
    expect(restored.rotation, original.rotation);
    expect(restored.colorValue, original.colorValue);
    expect(restored.fontSize, original.fontSize);
  });

  test('InknoteModel carries latexEquations through JSON round-trip', () {
    final note = InknoteModel(
      id: 'n1',
      createdAt: DateTime(2024, 1, 1),
      updatedAt: DateTime(2024, 1, 1),
      latexEquations: [
        LatexData(id: 'e1', tex: r'x^2', x: 0, y: 0),
      ],
    );

    expect(note.isEmptyContent, isFalse);

    final restored = InknoteModel.fromJson(note.toJson());
    expect(restored.latexEquations, hasLength(1));
    expect(restored.latexEquations.first.tex, r'x^2');
  });
}
