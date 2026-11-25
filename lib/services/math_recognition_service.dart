/// El yazısından matematik ifadesi tanıma için platform bağımsız arayüz.
///
/// Gerçek implementasyon (MyScript iink native SDK, Android/Windows) henüz
/// yok — bunun için developer.myscript.com hesabı + SDK indirmesi gerekiyor
/// (bkz. proje planı). Şimdilik [UnavailableMathBackend] varsayılan backend
/// olarak kullanılıyor; SDK hazır olduğunda [MathRecognizerBackend]'i
/// implemente eden yeni bir sınıf (native MethodChannel'a bağlanan) bu
/// servisin yerine takılacak ve çağıran kodda (canvas_widget.dart) hiçbir
/// değişiklik gerekmeyecek.
library;

/// Matematik giriş kutusuna çizilen tek bir ink noktası. Ana uygulamanın
/// `model.Point`'inden FARKLI ve kasıtlı olarak ayrı tutuluyor: MyScript'in
/// zaman-tabanlı tanıması için gerçek zaman damgası ([tMs]) taşıyor, ama ana
/// not modelinin (strokes) serileştirmesine/şemasına hiç dokunmuyor.
class MathInkPoint {
  final double x;
  final double y;
  final int tMs;
  final double pressure;

  const MathInkPoint({
    required this.x,
    required this.y,
    required this.tMs,
    this.pressure = 1.0,
  });
}

/// Tek bir stroke (pointer down -> up arası) için toplanan noktalar.
typedef MathInkStroke = List<MathInkPoint>;

class MathRecognitionResult {
  final String latex;
  final double? confidence;

  const MathRecognitionResult({required this.latex, this.confidence});
}

class MathRecognitionUnavailableException implements Exception {
  final String message;
  const MathRecognitionUnavailableException([
    this.message = 'MyScript matematik tanıma SDK\'sı henüz kurulmadı.',
  ]);

  @override
  String toString() => message;
}

abstract class MathRecognizerBackend {
  Future<void> init();

  /// [strokes]: kullanıcının matematik giriş kutusuna çizdiği tüm stroke'lar
  /// (her biri zaman sıralı noktalar). Döndürülen LaTeX, tüm kutunun tek bir
  /// tanıma sonucudur.
  Future<MathRecognitionResult> recognize(List<MathInkStroke> strokes);

  void dispose();
}

/// Gerçek MyScript native entegrasyonu takılana kadar kullanılan varsayılan
/// backend. Sessizce boş sonuç döndürmek yerine açıkça fırlatır ki UI
/// tarafı kullanıcıya anlamlı bir mesaj gösterebilsin (bkz.
/// canvas_widget.dart math-mode SnackBar).
class UnavailableMathBackend implements MathRecognizerBackend {
  @override
  Future<void> init() async {}

  @override
  Future<MathRecognitionResult> recognize(List<MathInkStroke> strokes) async {
    throw const MathRecognitionUnavailableException();
  }

  @override
  void dispose() {}
}

class MathRecognitionService {
  final MathRecognizerBackend _backend;
  bool _initialized = false;

  MathRecognitionService({MathRecognizerBackend? backend})
    : _backend = backend ?? UnavailableMathBackend();

  Future<MathRecognitionResult> recognize(List<MathInkStroke> strokes) async {
    if (!_initialized) {
      await _backend.init();
      _initialized = true;
    }
    return _backend.recognize(strokes);
  }

  void dispose() {
    _backend.dispose();
  }
}
