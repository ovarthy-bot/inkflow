import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/tag_provider.dart';

/// Masaüstünde ekranın köşesindeki etiket düğmesinin açtığı panel: tüm
/// etiketleri listeler ve seçim yaptırır. Her değişiklikte [onChanged]
/// çağrılır, böylece not listesi panel kapanmadan filtrelenir.
Future<void> showTagQuickPanel(
  BuildContext context, {
  required Set<String> selectedTagIds,
  required ValueChanged<Set<String>> onChanged,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Etiketler',
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (_, _, _) => const SizedBox.shrink(),
    transitionBuilder: (dialogContext, animation, _, _) {
      return Stack(
        children: [
          Positioned(
            right: 16,
            bottom: 16,
            child: FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.95, end: 1).animate(animation),
                alignment: Alignment.bottomRight,
                child: _TagQuickPanel(
                  initialTagIds: selectedTagIds,
                  onChanged: onChanged,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _TagQuickPanel extends ConsumerStatefulWidget {
  final Set<String> initialTagIds;
  final ValueChanged<Set<String>> onChanged;

  const _TagQuickPanel({required this.initialTagIds, required this.onChanged});

  @override
  ConsumerState<_TagQuickPanel> createState() => _TagQuickPanelState();
}

class _TagQuickPanelState extends ConsumerState<_TagQuickPanel> {
  late Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = {...widget.initialTagIds};
  }

  void _toggle(String tagId) {
    setState(() {
      if (!_selected.remove(tagId)) _selected.add(tagId);
    });
    widget.onChanged({..._selected});
  }

  void _clear() {
    setState(_selected.clear);
    widget.onChanged(const {});
  }

  @override
  Widget build(BuildContext context) {
    final tags = ref.watch(tagsProvider);
    final theme = Theme.of(context);

    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280, maxHeight: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Etiketler', style: theme.textTheme.titleSmall),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    tooltip: 'Kapat',
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: tags.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Henüz etiket yok. Etiketler, notu açıp "Etiketle" '
                        'düğmesinden eklenir.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      children: [
                        for (final tag in tags)
                          CheckboxListTile(
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _selected.contains(tag.id),
                            onChanged: (_) => _toggle(tag.id),
                            secondary: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: tag.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                            title: Text(
                              tag.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
            ),
            if (_selected.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_selected.length} etiket seçili',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(onPressed: _clear, child: const Text('Temizle')),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
