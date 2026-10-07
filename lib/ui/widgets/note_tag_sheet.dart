import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/inknote_model.dart' as model;
import '../../data/models/note_tag.dart';
import '../../providers/note_providers.dart';
import '../../providers/tag_provider.dart';

/// Düzenleyici ekranından açılan etiket paneli: notun etiketlerini seçtirir,
/// yeni etiket oluşturulmasını, düzenlenmesini ve silinmesini sağlar.
Future<void> showNoteTagSheet(BuildContext context, model.InknoteModel note) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _NoteTagSheet(note: note),
  );
}

class _NoteTagSheet extends ConsumerWidget {
  final model.InknoteModel note;

  const _NoteTagSheet({required this.note});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Not listesi değiştiğinde (etiket eklenip çıkarıldığında) paneli yeniden çiz.
    ref.watch(notesProvider);
    final tags = ref.watch(tagsProvider);
    final theme = Theme.of(context);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Etiketler', style: theme.textTheme.titleMedium),
          ),
          if (tags.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Henüz etiket yok. Aşağıdan yeni bir etiket oluşturun.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final tag in tags)
                  ListTile(
                    leading: Checkbox(
                      value: note.tags.contains(tag.id),
                      onChanged: (checked) =>
                          _setTagOnNote(ref, tag, checked ?? false),
                    ),
                    title: Row(
                      children: [
                        _ColorDot(color: tag.color),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            tag.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    onTap: () => _setTagOnNote(
                      ref,
                      tag,
                      !note.tags.contains(tag.id),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: 'Düzenle',
                          onPressed: () => _editTag(context, ref, tag),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Sil',
                          onPressed: () => _deleteTag(context, ref, tag),
                        ),
                      ],
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('Yeni etiket'),
                  onTap: () => _createTag(context, ref),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _setTagOnNote(WidgetRef ref, NoteTag tag, bool add) {
    final next = List<String>.of(note.tags);
    if (add) {
      if (!next.contains(tag.id)) next.add(tag.id);
    } else {
      next.remove(tag.id);
    }
    ref.read(notesProvider.notifier).updateTags(note, next);
  }

  Future<void> _createTag(BuildContext context, WidgetRef ref) async {
    final draft = await showDialog<_TagDraft>(
      context: context,
      builder: (_) => const _TagEditDialog(),
    );
    if (draft == null) return;
    final tag = await ref
        .read(tagsProvider.notifier)
        .createTag(name: draft.name, colorValue: draft.colorValue);
    // Yeni oluşturulan etiket bu nota otomatik eklenir.
    _setTagOnNote(ref, tag, true);
  }

  Future<void> _editTag(BuildContext context, WidgetRef ref, NoteTag tag) async {
    final draft = await showDialog<_TagDraft>(
      context: context,
      builder: (_) => _TagEditDialog(existing: tag),
    );
    if (draft == null) return;
    await ref
        .read(tagsProvider.notifier)
        .updateTag(tag.copyWith(name: draft.name, colorValue: draft.colorValue));
  }

  Future<void> _deleteTag(BuildContext context, WidgetRef ref, NoteTag tag) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Etiketi sil'),
        content: Text(
          '"${tag.name}" etiketi silinecek ve tüm notlardan kaldırılacak. '
          'Devam edilsin mi?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Sil', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(tagsProvider.notifier).deleteTag(tag.id);
  }
}

class _ColorDot extends StatelessWidget {
  final Color color;

  const _ColorDot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _TagDraft {
  final String name;
  final int colorValue;

  const _TagDraft(this.name, this.colorValue);
}

/// Yeni etiket veya mevcut etiketin adı/rengi için diyalog. Renkler diğer
/// etiketler tarafından kullanılıyorsa seçilemez (her etiketin rengi özeldir).
class _TagEditDialog extends ConsumerStatefulWidget {
  final NoteTag? existing;

  const _TagEditDialog({this.existing});

  @override
  ConsumerState<_TagEditDialog> createState() => _TagEditDialogState();
}

class _TagEditDialogState extends ConsumerState<_TagEditDialog> {
  late final TextEditingController _nameController;
  int? _colorValue;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _colorValue = existing?.colorValue ?? _firstFreeColor();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  int? _firstFreeColor() {
    final notifier = ref.read(tagsProvider.notifier);
    for (final color in noteTagPalette) {
      if (!_isUsed(color.toARGB32(), notifier)) return color.toARGB32();
    }
    return null;
  }

  bool _isUsed(int colorValue, TagsNotifier notifier) {
    return notifier.isColorUsed(colorValue, exceptTagId: widget.existing?.id);
  }

  bool _isNameTaken(String name) {
    final lower = name.toLowerCase();
    return ref
        .read(tagsProvider)
        .any(
          (t) => t.id != widget.existing?.id && t.name.toLowerCase() == lower,
        );
  }

  void _save() {
    final name = _nameController.text.trim();
    Navigator.pop(context, _TagDraft(name, _colorValue!));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notifier = ref.read(tagsProvider.notifier);
    final name = _nameController.text.trim();
    final nameTaken = name.isNotEmpty && _isNameTaken(name);
    final noColorLeft = _colorValue == null;
    final canSave = name.isNotEmpty && !nameTaken && _colorValue != null;

    return AlertDialog(
      title: Text(widget.existing == null ? 'Yeni etiket' : 'Etiketi düzenle'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              maxLength: 20,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Etiket adı',
                errorText: nameTaken ? 'Bu isimde bir etiket zaten var' : null,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Text('Renk', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final color in noteTagPalette)
                  _ColorChoice(
                    color: color,
                    selected: _colorValue == color.toARGB32(),
                    enabled:
                        _colorValue == color.toARGB32() ||
                        !_isUsed(color.toARGB32(), notifier),
                    onTap: () =>
                        setState(() => _colorValue = color.toARGB32()),
                  ),
              ],
            ),
            if (noColorLeft) ...[
              const SizedBox(height: 12),
              Text(
                'Tüm renkler kullanımda. Yeni etiket için önce bir etiketi silin.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Vazgeç'),
        ),
        FilledButton(
          onPressed: canSave ? _save : null,
          child: const Text('Kaydet'),
        ),
      ],
    );
  }
}

class _ColorChoice extends StatelessWidget {
  final Color color;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _ColorChoice({
    required this.color,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.25,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onTap : null,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? Theme.of(context).colorScheme.onSurface
                  : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: selected
              ? const Icon(Icons.check, color: Colors.white, size: 20)
              : null,
        ),
      ),
    );
  }
}
