import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/note_providers.dart';
import '../../../services/audio/audio_recorder_service.dart';
import '../../../utils/permission_dialog_helper.dart';
import 'waveform_painter.dart';

typedef RecordedAudio = ({String path, int durationMs});

enum _RecState { idle, recording, paused }

/// Toolbar'ın hemen altında açılan kompakt ses kaydı paneli (madde 4).
/// Önceki tam ekran popup'ın (`VoiceNoteRecorderDialog`) yerini alır; aynı
/// kayıt mantığını (başlat/duraklat/devam et/bitir/iptal + canlı dalga)
/// kullanır — sadece kabuk (ayrı bir pencere yerine toolbar altında bir
/// şerit) değişir. Kayıt tamamlandığında [onDone], iptal edilirse
/// [onCancel] çağrılır (üst widget paneli kapatır).
class InlineVoiceRecorderPanel extends ConsumerStatefulWidget {
  final ValueChanged<RecordedAudio> onDone;
  final VoidCallback onCancel;

  const InlineVoiceRecorderPanel({
    super.key,
    required this.onDone,
    required this.onCancel,
  });

  @override
  ConsumerState<InlineVoiceRecorderPanel> createState() =>
      _InlineVoiceRecorderPanelState();
}

class _InlineVoiceRecorderPanelState
    extends ConsumerState<InlineVoiceRecorderPanel> {
  _RecState _state = _RecState.idle;
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _ticker;
  String? _error;
  bool _busy = false;

  AudioRecorderService get _service => ref.read(audioRecorderServiceProvider);

  @override
  void dispose() {
    _ticker?.cancel();
    if (_state == _RecState.recording || _state == _RecState.paused) {
      _service.cancel();
    }
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await _service.start();
      _stopwatch
        ..reset()
        ..start();
      _ticker = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => setState(() {}),
      );
      setState(() {
        _state = _RecState.recording;
        _busy = false;
      });
    } on AudioRecorderException catch (e) {
      setState(() {
        _error = e.message;
        _busy = false;
      });
      if (e.message.contains('izin') && mounted) {
        await showMicPermissionDeniedDialog(context);
      }
    }
  }

  Future<void> _togglePause() async {
    try {
      if (_state == _RecState.recording) {
        await _service.pause();
        _stopwatch.stop();
        setState(() => _state = _RecState.paused);
      } else if (_state == _RecState.paused) {
        await _service.resume();
        _stopwatch.start();
        setState(() => _state = _RecState.recording);
      }
    } on AudioRecorderException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _finish() async {
    setState(() => _busy = true);
    _ticker?.cancel();
    _stopwatch.stop();
    try {
      final path = await _service.stop();
      if (path == null || !(await File(path).exists())) {
        setState(() {
          _error = 'Kayıt dosyası oluşturulamadı.';
          _state = _RecState.idle;
          _busy = false;
        });
        return;
      }
      widget.onDone((path: path, durationMs: _stopwatch.elapsedMilliseconds));
    } on AudioRecorderException catch (e) {
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  Future<void> _cancel() async {
    _ticker?.cancel();
    await _service.cancel();
    widget.onCancel();
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _buildControls(ColorScheme colorScheme) {
    if (_busy) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      );
    }
    if (_state == _RecState.idle) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: widget.onCancel,
            icon: const Icon(Icons.close),
            tooltip: 'Kapat',
          ),
          IconButton.filled(
            onPressed: _start,
            icon: const Icon(Icons.mic),
            tooltip: 'Kaydı Başlat',
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: _cancel,
          icon: const Icon(Icons.close),
          tooltip: 'İptal',
        ),
        IconButton(
          onPressed: _togglePause,
          icon: Icon(
            _state == _RecState.recording
                ? Icons.pause_circle_filled
                : Icons.play_circle_filled,
          ),
          tooltip: _state == _RecState.recording ? 'Duraklat' : 'Devam Et',
        ),
        IconButton(
          onPressed: _finish,
          icon: const Icon(Icons.check_circle),
          color: colorScheme.primary,
          tooltip: 'Bitir ve Kaydet',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isActive =
        _state == _RecState.recording || _state == _RecState.paused;

    return Material(
      color: colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  _formatDuration(_stopwatch.elapsed),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: isActive
                      ? LiveWaveform(
                          amplitudeStream: _service.amplitudeStream(),
                          color: _state == _RecState.paused
                              ? colorScheme.outline
                              : colorScheme.primary,
                        )
                      : Text(
                          'Kaydı başlatmak için mikrofon düğmesine dokunun',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                ),
                const SizedBox(width: 8),
                _buildControls(colorScheme),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
