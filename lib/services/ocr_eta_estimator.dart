/// PDF OCR taraması sırasında geçen ilerlemeye bakarak kalan süreyi tahmin
/// eder.
///
/// Mantık: sabit bir "%5'te dondurulmuş" tahmin yerine, tamamlanan her
/// sayfanın süresi ölçülüp son [windowSize] sayfanın kayan ortalaması
/// alınır. Kalan süre = (kayan ortalama sayfa süresi) × (kalan sayfa sayısı).
///
/// İlk sayfa kasıtlı olarak ölçüme dahil edilmez: Windows'ta PowerShell
/// OCR sürecinin başlatılması, Android'de ML Kit recognizer'ının ilk
/// çalıştırmada ısınması gibi "soğuk başlangıç" maliyetleri ilk sayfayı
/// olduğundan çok daha yavaş gösterir ve tahmini şişirir.
///
/// Kayan ortalama, sabit tek-nokta tahminin aksine sayfa karmaşıklığındaki
/// (resim yoğun/az yoğun sayfalar) değişimlere de uyum sağlar.
class OcrEtaEstimator {
  final int windowSize;
  final Stopwatch _stopwatch = Stopwatch();
  final List<Duration> _recentPageDurations = [];

  Duration _lastElapsed = Duration.zero;
  int _lastPage = -1;

  OcrEtaEstimator({this.windowSize = 5});

  void start() {
    _stopwatch
      ..reset()
      ..start();
    _recentPageDurations.clear();
    _lastElapsed = Duration.zero;
    _lastPage = -1;
  }

  void stop() {
    _stopwatch.stop();
  }

  void reset() {
    _stopwatch
      ..stop()
      ..reset();
    _recentPageDurations.clear();
    _lastElapsed = Duration.zero;
    _lastPage = -1;
  }

  /// [page] tamamlanan sayfa sayısı (0-based ilerleme bildirimi),
  /// [total] toplam sayfa sayısı. Henüz güvenilir bir örnek yoksa
  /// (ilk sayfa hariç en az bir sayfa bitmediyse) `null` döner.
  Duration? update(int page, int total) {
    if (total <= 0) return null;

    final Duration elapsed = _stopwatch.elapsed;

    if (page > _lastPage) {
      final int pagesSinceLast = page - _lastPage;
      // _lastPage == -1: henüz hiçbir sayfa başlamadı, sadece başlangıç
      // noktasını kaydet. _lastPage == 0: az önce biten sayfa (0) soğuk
      // başlangıç sayfasıydı — ölçüme katma.
      if (_lastPage >= 1) {
        final Duration delta = elapsed - _lastElapsed;
        final int perPageMicros =
            (delta.inMicroseconds / pagesSinceLast).round();
        for (int i = 0; i < pagesSinceLast; i++) {
          _recentPageDurations.add(Duration(microseconds: perPageMicros));
        }
        while (_recentPageDurations.length > windowSize) {
          _recentPageDurations.removeAt(0);
        }
      }
      _lastElapsed = elapsed;
      _lastPage = page;
    }

    if (_recentPageDurations.isEmpty) return null;

    final double avgMicros = _recentPageDurations
            .fold<int>(0, (sum, d) => sum + d.inMicroseconds) /
        _recentPageDurations.length;
    final int remainingPages = (total - page).clamp(0, total);
    final int remainingMicros = (avgMicros * remainingPages)
        .round()
        .clamp(0, 1 << 40);
    return Duration(microseconds: remainingMicros);
  }

  /// `mm:ss`, bir saatten uzunsa `hh:mm` formatında yazdırır.
  static String format(Duration d) {
    if (d.inHours > 0) {
      final hours = d.inHours;
      final minutes = d.inMinutes % 60;
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
    }
    final totalSeconds = d.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}
