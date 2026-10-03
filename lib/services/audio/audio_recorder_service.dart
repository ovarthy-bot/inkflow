import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class AudioRecorderException implements Exception {
  final String message;
  AudioRecorderException(this.message);

  @override
  String toString() => message;
}

/// Ses kaydını yönetir (start/pause/resume/stop) ve canlı genlik (amplitude)
/// akışını sunar. Kayıt her zaman geçici bir dosyaya yazılır; not'a
/// eklenmesi (note_assets klasörüne kopyalanması) çağıran taraf sorumluluğundadır,
/// tıpkı PDF/resim içe aktarma akışında olduğu gibi (bkz. copyFileToAppStorage).
class AudioRecorderService {
  final AudioRecorder _recorder = AudioRecorder();

  /// Mikrofon izni olup olmadığını kontrol eder; gerekiyorsa (mobilde) OS
  /// izin isteğini tetikler. Windows'ta record_windows kendi native izin
  /// akışını yönetir.
  Future<bool> hasPermission() => _recorder.hasPermission();

  /// Genliği ~10 kez/saniye bildiren akış (dBFS, sessizlik ~ -45/-60, tepe 0).
  Stream<Amplitude> amplitudeStream({
    Duration interval = const Duration(milliseconds: 100),
  }) => _recorder.onAmplitudeChanged(interval);

  Future<bool> isRecording() => _recorder.isRecording();

  Future<bool> isPaused() => _recorder.isPaused();

  Future<void> start() async {
    final granted = await hasPermission();
    if (!granted) {
      throw AudioRecorderException('Mikrofon izni verilmedi.');
    }
    try {
      final dir = await getTemporaryDirectory();
      final path = p.join(
        dir.path,
        'voice_${DateTime.now().millisecondsSinceEpoch}.wav',
      );
      // 16kHz mono WAV: whisper.cpp'nin (yerel transkripsiyon motoru) native
      // olarak beklediği format. Bu sayede ekstra bir dönüştürme adımına
      // gerek kalmıyor (bkz. TranscriptionService).
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );
    } catch (e) {
      throw AudioRecorderException('Kayıt başlatılamadı: $e');
    }
  }

  Future<void> pause() async {
    try {
      await _recorder.pause();
    } catch (e) {
      throw AudioRecorderException('Kayıt duraklatılamadı: $e');
    }
  }

  Future<void> resume() async {
    try {
      await _recorder.resume();
    } catch (e) {
      throw AudioRecorderException('Kayda devam edilemedi: $e');
    }
  }

  /// Kaydı durdurur ve dosya yolunu döndürür. Beklenmedik bir kesilme
  /// (ör. düşük disk alanı) durumunda dosya yoksa null döner.
  Future<String?> stop() async {
    try {
      return await _recorder.stop();
    } catch (e) {
      throw AudioRecorderException('Kayıt durdurulamadı: $e');
    }
  }

  /// Kaydı durdurur ve dosyayı siler (kullanıcı iptal ettiğinde).
  Future<void> cancel() async {
    try {
      await _recorder.cancel();
    } catch (_) {
      // İptal en iyi çaba (best-effort); dosya zaten yoksa sorun değil.
    }
  }

  void dispose() {
    _recorder.dispose();
  }
}
