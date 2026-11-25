import 'package:math_expressions/math_expressions.dart';

/// MyScript iink'ten gelen LaTeX çıktısını, [solve] tarafından
/// değerlendirilebilecek düz bir aritmetik ifadeye çevirir.
///
/// Sadece "çözülebilir" (sayısal sonucu olan) basit aritmetik/cebirsel
/// ifadeleri hedefler; "x+2=5" gibi denklemler veya tanınamayan LaTeX
/// yapıları normalize sonrası parse edilemeyip [solve] tarafından null
/// olarak ele alınır.
String normalizeLatexForEval(String latex) {
  var s = latex;

  // \frac{a}{b} -> ((a)/(b)) — iç içe geçmişleri de çözmek için tekrarla.
  final fracPattern = RegExp(r'\\frac\{([^{}]*)\}\{([^{}]*)\}');
  while (fracPattern.hasMatch(s)) {
    s = s.replaceAllMapped(
      fracPattern,
      (m) => '((${m.group(1)})/(${m.group(2)}))',
    );
  }

  // \sqrt{x} -> sqrt(x)
  final sqrtPattern = RegExp(r'\\sqrt\{([^{}]*)\}');
  while (sqrtPattern.hasMatch(s)) {
    s = s.replaceAllMapped(sqrtPattern, (m) => 'sqrt(${m.group(1)})');
  }

  // Üst simge: x^{2} -> x^2 ; math_expressions '^' operatörünü destekler.
  s = s.replaceAllMapped(
    RegExp(r'\^\{([^{}]*)\}'),
    (m) => '^(${m.group(1)})',
  );

  const replacements = <String, String>{
    r'\times': '*',
    r'\cdot': '*',
    r'\div': '/',
    r'\pi': 'pi',
    r'\left': '',
    r'\right': '',
    r'\,': '',
    r'\!': '',
    ' ': '',
  };
  replacements.forEach((from, to) {
    s = s.replaceAll(from, to);
  });

  // Kalan tanınmayan LaTeX komutlarını (örn. \alpha, \sum) temizlemeye
  // çalışmıyoruz — bunlar parse hatasına yol açar ve solve() null döner,
  // ki bu da istenen davranıştır (sembolik ifadeler için sonuç gösterilmez).
  return s;
}

/// [normalized] ifadesini sayısal olarak değerlendirir. Parse edilemezse
/// veya serbest değişken içeriyorsa (örn. "x+2=5" ya da "x+1") null döner.
num? solve(String normalized) {
  if (normalized.trim().isEmpty) return null;
  // Denklem ("=" içeren) bu basit çözücünün kapsamı dışında.
  if (normalized.contains('=')) return null;

  try {
    final parser = Parser();
    final exp = parser.parse(normalized);
    final context = ContextModel()
      ..bindVariableName('pi', Number(3.141592653589793));
    final result = exp.evaluate(EvaluationType.REAL, context);
    if (result is num && result.isFinite) return result;
    return null;
  } catch (_) {
    return null;
  }
}
