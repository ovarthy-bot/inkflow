import 'package:audioplayers/audioplayers.dart';

/// Tek bir ses kaydının oynatılmasını sarmalar. Uygulama genelinde tek bir
/// örneği olmadığından (her VoiceNotePlayerWidget kendi kaydını çalar)
/// Riverpod'a kaydedilmez; widget'ın State'i içinde oluşturulur ve
/// dispose() içinde kapatılır.
class AudioPlayerController {
  final AudioPlayer _player = AudioPlayer();

  Stream<Duration> get onPositionChanged => _player.onPositionChanged;
  Stream<Duration> get onDurationChanged => _player.onDurationChanged;
  Stream<PlayerState> get onPlayerStateChanged => _player.onPlayerStateChanged;
  Stream<void> get onPlayerComplete => _player.onPlayerComplete;

  Future<void> load(String path) => _player.setSource(DeviceFileSource(path));

  Future<void> play() => _player.resume();

  Future<void> pause() => _player.pause();

  Future<void> stop() => _player.stop();

  Future<void> seek(Duration position) => _player.seek(position);

  Future<void> setSpeed(double speed) => _player.setPlaybackRate(speed);

  Future<Duration?> getDuration() => _player.getDuration();

  Future<Duration?> getCurrentPosition() => _player.getCurrentPosition();

  void dispose() {
    _player.dispose();
  }
}
