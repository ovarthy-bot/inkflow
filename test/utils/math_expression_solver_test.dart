import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/utils/math_expression_solver.dart';

void main() {
  group('normalizeLatexForEval', () {
    test('passes through plain arithmetic', () {
      expect(normalizeLatexForEval('2+2'), '2+2');
    });

    test('converts \\frac to a division', () {
      expect(normalizeLatexForEval(r'\frac{6}{3}'), '((6)/(3))');
    });

    test('converts \\times and \\div', () {
      expect(normalizeLatexForEval(r'2\times3\div6'), '2*3/6');
    });

    test('converts \\sqrt', () {
      expect(normalizeLatexForEval(r'\sqrt{9}'), 'sqrt(9)');
    });
  });

  group('solve', () {
    test('evaluates simple addition', () {
      expect(solve(normalizeLatexForEval('2+2')), 4);
    });

    test('evaluates a fraction', () {
      expect(solve(normalizeLatexForEval(r'\frac{6}{3}')), 2);
    });

    test('evaluates a square root', () {
      expect(solve(normalizeLatexForEval(r'\sqrt{9}')), 3);
    });

    test('returns null for an equation', () {
      expect(solve(normalizeLatexForEval('x+2=5')), isNull);
    });

    test('returns null for unparseable input', () {
      expect(solve(normalizeLatexForEval(r'\alpha+\beta')), isNull);
    });

    test('returns null for empty input', () {
      expect(solve(''), isNull);
    });
  });
}
