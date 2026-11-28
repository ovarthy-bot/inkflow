import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/note_folder.dart';
import '../../providers/folder_provider.dart';

/// Klasör seçiminin sonucu. [folderId] null ise "Klasörsüz" seçilmiştir;
/// seçimin iptal edilmesi ise null bir [FolderChoice] ile karışmasın diye
/// sheet'in kendisi null döner.
class FolderChoice {
  final String? folderId;

  const FolderChoice(this.folderId);
}

/// Bir veya daha fazla notu klasöre taşımak için seçim paneli. Kullanıcı
/// vazgeçerse null döner.
Future<FolderChoice?> showFolderPickerSheet(
  BuildContext context, {
  String? currentFolderId,
  String title = 'Klasöre taşı',
}) {
  return showModalBottomSheet<FolderChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) =>
        _FolderPickerSheet(currentFolderId: currentFolderId, title: title),
  );
}

/// Klasörleri oluşturma, yeniden adlandırma ve silme paneli.
Future<void> showFolderManagerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _FolderManagerSheet(),
  );
}

class _FolderPickerSheet extends ConsumerWidget {
  final String? currentFolderId;
  final String title;

  const _FolderPickerSheet({
    required this.currentFolderId,
    required this.title,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(foldersProvider);
    final theme = Theme.of(context);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(title, style: theme.textTheme.titleMedium),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.folder_off_outlined),
                  title: const Text('Klasörsüz'),
                  trailing: currentFolderId == null
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(context, const FolderChoice(null)),
                ),
                for (final folder in folders)
                  ListTile(
                    leading: _FolderDot(color: folder.color),
                    title: Text(folder.name, overflow: TextOverflow.ellipsis),
                    trailing: currentFolderId == folder.id
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () =>
                        Navigator.pop(context, FolderChoice(folder.id)),
                  ),
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined),
                  title: const Text('Yeni klasör'),
                  onTap: () async {
                    final folder = await showCreateFolderDialog(context, ref);
                    if (folder == null || !context.mounted) return;
                    Navigator.pop(context, FolderChoice(folder.id));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderManagerSheet extends ConsumerWidget {
  const _FolderManagerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(foldersProvider);
    final theme = Theme.of(context);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Klasörler', style: theme.textTheme.titleMedium),
          ),
          if (folders.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Henüz klasör yok. Aşağıdan yeni bir klasör oluşturun.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final folder in folders)
                  ListTile(
                    leading: _FolderDot(color: folder.color),
                    title: Text(folder.name, overflow: TextOverflow.ellipsis),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: 'Yeniden adlandır',
                          onPressed: () => _editFolder(context, ref, folder),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Sil',
                          onPressed: () => _deleteFolder(context, ref, folder),
                        ),
                      ],
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined),
                  title: const Text('Yeni klasör'),
                  onTap: () => showCreateFolderDialog(context, ref),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderDot extends StatelessWidget {
  final Color color;

  const _FolderDot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Icon(Icons.folder, color: color);
  }
}

class _FolderDraft {
  final String name;
  final int colorValue;

  const _FolderDraft(this.name, this.colorValue);
}

/// Yeni klasör diyalogunu açar ve oluşturulan klasörü döndürür; kullanıcı
/// vazgeçerse null döner.
Future<NoteFolder?> showCreateFolderDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final draft = await showDialog<_FolderDraft>(
    context: context,
    builder: (_) => const _FolderEditDialog(),
  );
  if (draft == null) return null;
  return ref
      .read(foldersProvider.notifier)
      .createFolder(name: draft.name, colorValue: draft.colorValue);
}

Future<void> _editFolder(
  BuildContext context,
  WidgetRef ref,
  NoteFolder folder,
) async {
  final draft = await showDialog<_FolderDraft>(
    context: context,
    builder: (_) => _FolderEditDialog(existing: folder),
  );
  if (draft == null) return;
  await ref
      .read(foldersProvider.notifier)
      .updateFolder(
        folder.copyWith(name: draft.name, colorValue: draft.colorValue),
      );
}

Future<void> _deleteFolder(
  BuildContext context,
  WidgetRef ref,
  NoteFolder folder,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Klasörü sil'),
      content: Text(
        '"${folder.name}" klasörü silinecek. İçindeki notlar silinmez, '
        'klasörsüz olarak listelenir. Devam edilsin mi?',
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
  await ref.read(foldersProvider.notifier).deleteFolder(folder.id);
}

/// Yeni klasör veya mevcut klasörün adı/rengi için diyalog.
class _FolderEditDialog extends ConsumerStatefulWidget {
  final NoteFolder? existing;

  const _FolderEditDialog({this.existing});

  @override
  ConsumerState<_FolderEditDialog> createState() => _FolderEditDialogState();
}

class _FolderEditDialogState extends ConsumerState<_FolderEditDialog> {
  late final TextEditingController _nameController;
  late int _colorValue;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _colorValue = existing?.colorValue ?? noteFolderPalette.first.toARGB32();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool _isNameTaken(String name) {
    return ref
        .read(foldersProvider.notifier)
        .isNameTaken(name, exceptFolderId: widget.existing?.id);
  }

  void _save() {
    final name = _nameController.text.trim();
    Navigator.pop(context, _FolderDraft(name, _colorValue));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _nameController.text.trim();
    final nameTaken = name.isNotEmpty && _isNameTaken(name);
    final canSave = name.isNotEmpty && !nameTaken;

    return AlertDialog(
      title: Text(widget.existing == null ? 'Yeni klasör' : 'Klasörü düzenle'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              maxLength: 30,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Klasör adı',
                errorText: nameTaken ? 'Bu isimde bir klasör zaten var' : null,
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
                for (final color in noteFolderPalette)
                  _ColorChoice(
                    color: color,
                    selected: _colorValue == color.toARGB32(),
                    onTap: () => setState(() => _colorValue = color.toARGB32()),
                  ),
              ],
            ),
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
  final VoidCallback onTap;

  const _ColorChoice({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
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
    );
  }
}
