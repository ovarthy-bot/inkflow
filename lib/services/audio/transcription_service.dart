import 'dart:io';

import 'package:whisper_ggml_plus/whisper_ggml_plus.dart';

import '../../data/models/inknote_model.dart';

/// [TranscriptionService.transcribe]'ın hangi aşamada olduğunu bildirir;
/// UI "Model indiriliyor..." ile "Transkribe ediliyor..." mesajlarını
/// ayırt edebilsin diye.
enum TranscriptionPhase { downloadingModel, transcribing }

class TranscriptionException implements Exception {
  final String message;

  /// true ise tekrar denenebilir bir hata (ör. model indirme sırasında ağ
  /// hatası); false ise kalıcı bir hata (ör. bozuk ses dosyası).
  final bool retryable;

  TranscriptionException(this.message, {this.retryable = false});

  @override
  String toString() => message;
}

class TranscriptionResult {
  final String fullText;
  final List<TranscriptSegment> segments;

  TranscriptionResult(this.fullText, this.segments);
}

/// whisper.cpp ile cihaz üzerinde (tamamen çevrimdışı) transkripsiyon yapar.
/// Ücretsizdir: ne API anahtarı ne de kullanım başına ücret gerekir. Model
/// dosyası yalnızca ilk kullanımda internet üzerinden indirilir (~466MB,
/// bir kereye özgü); sonraki tüm transkripsiyonlar tamamen çevrimdışı çalışır.
///
/// Ses dosyasının 16kHz mono WAV olması beklenir (bkz. AudioRecorderService);
/// whisper_ggml_plus başka formatlar için ayrı bir dönüştürme paketi
/// gerektirdiğinden, kayıt doğrudan bu formatta alınarak o adım atlanıyor.
class TranscriptionService {
  static const WhisperModel _model = WhisperModel.small;

  final WhisperController _controller = WhisperController();

  Future<TranscriptionResult> transcribe(
    String audioPath,
    String language, {
    void Function(TranscriptionPhase phase)? onPhase,
  }) async {
    final audioFile = File(audioPath);
    if (!await audioFile.exists()) {
      throw TranscriptionException('Ses dosyası bulunamadı.');
    }

    try {
      final modelFile = File(await _controller.getPath(_model));
      if (!await modelFile.exists()) {
        onPhase?.call(TranscriptionPhase.downloadingModel);
        await _controller.downloadModel(_model);
      }
    } catch (e) {
      throw TranscriptionException(
        'Model indirilemedi. İnternet bağlantınızı kontrol edip tekrar deneyin.',
        retryable: true,
      );
    }

    onPhase?.call(TranscriptionPhase.transcribing);
    try {
      final result = await _controller.transcribe(
        model: _model,
        audioPath: audioPath,
        lang: language,
        withTimestamps: true,
      );

      final transcription = result?.transcription;
      if (transcription == null) {
        throw TranscriptionException('Ses dosyası işlenemedi.');
      }

      final segments = (transcription.segments ?? [])
          .map(
            (s) => TranscriptSegment(
              start: s.fromTs.inMilliseconds / 1000.0,
              end: s.toTs.inMilliseconds / 1000.0,
              text: s.text.trim(),
            ),
          )
          .toList();

      return TranscriptionResult(transcription.text.trim(), segments);
    } on TranscriptionException {
      rethrow;
    } catch (e) {
      throw TranscriptionException(
        'Transkripsiyon başarısız oldu: $e',
        retryable: true,
      );
    }
  }
}
