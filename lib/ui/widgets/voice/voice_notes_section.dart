import 'package:material_ui/material_ui.dart';

import '../../../data/models/inknote_model.dart';
import 'voice_note_player_widget.dart';

/// Nota eklenmiş ses kayıtlarının sabit listesi (Samsung Notes'taki
/// "Kayıtlar" paneli gibi). Not üzerinde konumlandırılabilir bir tuval
/// objesi DEĞİLDİR; CanvasWidget'ın çizim mantığına dokunmaz.
class VoiceNotesSection extends StatelessWidget {
  final InknoteModel note;

  const VoiceNotesSection({super.key, required this.note});

  @override
  Widget build(BuildContext context) {
    if (note.audioNotes.isEmpty) return const SizedBox.shrink();

    return Container(
      constraints: const BoxConstraints(maxHeight: 280),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: [
          for (final audio in note.audioNotes)
            VoiceNotePlayerWidget(
              key: ValueKey(audio.id),
              note: note,
              audioNote: audio,
            ),
        ],
      ),
    );
  }
}
