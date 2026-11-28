import 'dart:async';

import 'package:audioplayers/audioplayers.dart' show PlayerState;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/inknote_model.dart';
import '../../../providers/note_providers.dart';
import '../../../providers/canvas_history_provider.dart';
import '../../../services/audio/audio_player_controller.dart';
import '../../../services/audio/transcription_service.dart'
    show TranscriptionException, TranscriptionPhase;
import 'interactive_transcript_widget.dart';

const List<double> _kSpeedOptions = [1.0, 1.25, 1.5, 2.0];
const List<(String, String)> _kLanguages = [
  ('tr', 'Türkçe'),
  ('de', 'Almanca'),
  ('en', 'İngilizce'),
];

/// Bir ses kaydının oynatıcısı: ilerleme çubuğu, oynat/duraklat, hız seçimi
/// ve (transkript yoksa) dil seçip transkribe etme; transkript varsa altında
/// [InteractiveTranscriptWidget] gösterir.
class VoiceNotePlayerWidget extends ConsumerStatefulWidget {
  final InknoteModel note;
  final AudioNoteData audioNote;

  const VoiceNotePlayerWidget({
    super.key,
    required this.note,
    required this.audioNote,
  });

  @override
  ConsumerState<VoiceNotePlayerWidget> createState() =>
      _VoiceNotePlayerWidgetState();
}

class _VoiceNotePlayerWidgetState extends ConsumerState<VoiceNotePlayerWidget> {
  final AudioPlayerController _controller = AudioPlayerController();

  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _isPlaying = false;
  double _speed = 1.0;
  bool _isTranscribing = false;
  TranscriptionPhase? _transcriptionPhase;
  String? _transcribeError;
  late String _selectedLanguage;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<void>? _completeSub;

  @override
  void initState() {
    super.initState();
    _selectedLanguage = widget.audioNote.language ?? 'tr';
    _duration = Duration(milliseconds: widget.audioNote.durationMs);
    _loadAudio();
  }

  Future<void> _loadAudio() async {
    try {
      await _controller.load(widget.audioNote.path);
    } catch (_) {
      return;
    }
    final dur = await _controller.getDuration();
    if (dur != null && dur > Duration.zero && mounted) {
      setState(() => _duration = dur);
    }
    _posSub = _controller.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _durSub = _controller.onDurationChanged.listen((d) {
      if (mounted && d > Duration.zero) setState(() => _duration = d);
    });
    _stateSub = _controller.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _isPlaying = s == PlayerState.playing);
    });
    _completeSub = _controller.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _position = Duration.zero;
        });
      }
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    _completeSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_isPlaying) {
      await _controller.pause();
    } else {
      await _controller.play();
    }
  }

  void _seek(Duration position) {
    _controller.seek(position);
    setState(() => _position = position);
  }

  Future<void> _setSpeed(double speed) async {
    setState(() => _speed = speed);
    await _controller.setSpeed(speed);
  }

  void _persist() {
    widget.note.updatedAt = DateTime.now();
    ref.read(notesProvider.notifier).updateNote(widget.note);
    ref.read(activeNoteProvider.notifier).setNote(widget.note);
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Kaydı sil'),
        content: const Text('Bu ses kaydı silinecek. Devam edilsin mi?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sil', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    // Dosya burada SİLİNMEZ (görsel kırpmada olduğu gibi, bkz. canvas_widget
    // _confirmInPlaceCrop): undo bu kaydı geri getirebilmeli. Artık hiçbir
    // nottan referans verilmeyen ses dosyaları, notun kendisi kalıcı olarak
    // silindiğinde temizlenir (NotesNotifier.permanentlyDeleteMany).
    final audio = widget.audioNote;
    final note = widget.note;
    note.audioNotes.removeWhere((a) => a.id == audio.id);
    _persist();

    ref
        .read(canvasHistoryProvider.notifier)
        .push(
          UndoableAction(
            undo: () {
              if (!note.audioNotes.any((a) => a.id == audio.id)) {
                note.audioNotes.add(audio);
              }
              note.updatedAt = DateTime.now();
              ref.read(notesProvider.notifier).updateNote(note);
              ref.read(activeNoteProvider.notifier).setNote(note);
            },
            redo: () {
              note.audioNotes.removeWhere((a) => a.id == audio.id);
              note.updatedAt = DateTime.now();
              ref.read(notesProvider.notifier).updateNote(note);
              ref.read(activeNoteProvider.notifier).setNote(note);
            },
          ),
        );
  }

  Future<void> _transcribe() async {
    setState(() {
      _isTranscribing = true;
      _transcriptionPhase = null;
      _transcribeError = null;
    });
    try {
      final service = ref.read(transcriptionServiceProvider);
      final result = await service.transcribe(
        widget.audioNote.path,
        _selectedLanguage,
        onPhase: (phase) {
          if (mounted) setState(() => _transcriptionPhase = phase);
        },
      );
      widget.audioNote.language = _selectedLanguage;
      widget.audioNote.transcriptText = result.fullText;
      widget.audioNote.transcriptSegments = result.segments;
      _persist();
      if (mounted) setState(() => _isTranscribing = false);
    } on TranscriptionException catch (e) {
      if (mounted) {
        setState(() {
          _isTranscribing = false;
          _transcribeError = e.message;
        });
      }
    }
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// Tüm transkripti (zaman damgası olmadan — mevcut UI de göstermiyor)
  /// panoya kopyalar. Not içeriğini değiştirmediği için undo/redo'ya
  /// eklenmez.
  void _copyFullTranscript(AudioNoteData audioNote) {
    final text = (audioNote.transcriptText?.trim().isNotEmpty ?? false)
        ? audioNote.transcriptText!
        : audioNote.transcriptSegments.map((s) => s.text).join(' ');
    if (text.trim().isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kopyalandı'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final audioNote = widget.audioNote;
    final maxMs = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds.toDouble()
        : 1.0;
    final posMs = _position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  icon: Icon(
                    _isPlaying
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_filled,
                    size: 32,
                  ),
                  onPressed: _togglePlay,
                ),
                Expanded(
                  child: Slider(
                    value: posMs,
                    max: maxMs,
                    onChanged: (v) => _seek(Duration(milliseconds: v.toInt())),
                  ),
                ),
                Text(
                  '${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                PopupMenuButton<double>(
                  tooltip: 'Oynatma hızı',
                  initialValue: _speed,
                  onSelected: _setSpeed,
                  itemBuilder: (context) => [
                    for (final s in _kSpeedOptions)
                      PopupMenuItem(value: s, child: Text('${s}x')),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      '${_speed}x',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Kaydı sil',
                  onPressed: _delete,
                ),
              ],
            ),
            if (audioNote.hasTranscript)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () => _copyFullTranscript(audioNote),
                      icon: const Icon(Icons.copy_all, size: 16),
                      label: const Text('Tümünü Kopyala'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    InteractiveTranscriptWidget(
                      segments: audioNote.transcriptSegments,
                      positionStream: _controller.onPositionChanged,
                      onSegmentTap: (seg) => _seek(
                        Duration(milliseconds: (seg.start * 1000).round()),
                      ),
                    ),
                  ],
                ),
              )
            else if (_isTranscribing)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _transcriptionPhase ==
                                TranscriptionPhase.downloadingModel
                            ? 'Model indiriliyor (bir kereye özgü, ~466MB)...'
                            : 'Transkribe ediliyor...',
                      ),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    DropdownButton<String>(
                      value: _selectedLanguage,
                      items: [
                        for (final (code, label) in _kLanguages)
                          DropdownMenuItem(value: code, child: Text(label)),
                      ],
                      onChanged: (v) =>
                          setState(() => _selectedLanguage = v ?? 'tr'),
                    ),
                    TextButton.icon(
                      onPressed: _transcribe,
                      icon: const Icon(Icons.subtitles_outlined),
                      label: const Text('Transkribe Et'),
                    ),
                  ],
                ),
              ),
            if (_transcribeError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _transcribeError!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                    TextButton(
                      onPressed: _transcribe,
                      child: const Text('Tekrar Dene'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
