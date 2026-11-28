import 'package:material_ui/material_ui.dart';

/// Kimliği: "/" blok ekleme menüsündeki bir satırın hangi eyleme karşılık
/// geldiğini söyler (bkz. CanvasWidget._handleSlashMenuSelect).
enum BlockMenuOptionId {
  text,
  heading1,
  heading2,
  heading3,
  bulletedList,
  numberedList,
  todoList,
  toggleList,
  quote,
  callout,
  divider,
  table,
  image,
  file,
  codeBlock,
  bookmark,
  embed,
}

/// Tek bir blok menüsü satırı: ikon, Türkçe etiket ve filtre için ek anahtar
/// kelimeler (bkz. notion-killer'daki slashKeywords ile aynı fikir).
class BlockMenuOption {
  const BlockMenuOption({
    required this.id,
    required this.icon,
    required this.label,
    this.keywords = const [],
  });

  final BlockMenuOptionId id;
  final IconData icon;
  final String label;
  final List<String> keywords;
}

/// "/" ile açılan, Notion tarzı blok ekleme menüsü. Yalnızca filtrelenmiş
/// [options] listesini, imlecin konumuna göre zaten konumlandırılmış bir
/// ebeveynin (bkz. CanvasWidget._buildSlashMenuOverlay) içinde çizer — kendi
/// konumlandırmasını yapmaz, tuval zoom'undan etkilenmeyen sabit boyutlu bir
/// kutudur.
///
/// Klavye (ok tuşları/Enter/Escape) CanvasWidget'ta global bir
/// `HardwareKeyboard` dinleyicisiyle yönetilir (bkz. o dosyadaki yorum); bu
/// widget yalnızca fare/dokunmatik seçimi ve vurgulamayı uygular.
class BlockInsertMenu extends StatelessWidget {
  const BlockInsertMenu({
    super.key,
    required this.options,
    required this.highlightedIndex,
    required this.onHover,
    required this.onSelect,
  });

  final List<BlockMenuOption> options;
  final int highlightedIndex;
  final ValueChanged<int> onHover;
  final ValueChanged<BlockMenuOption> onSelect;

  static const double width = 240.0;
  static const double maxHeight = 320.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 6,
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: maxHeight),
          child: options.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Text(
                    'Eşleşen blok yok',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  shrinkWrap: true,
                  itemCount: options.length,
                  itemBuilder: (context, index) {
                    final option = options[index];
                    final isHighlighted = index == highlightedIndex;
                    return InkWell(
                      onTap: () => onSelect(option),
                      onHover: (hovering) {
                        if (hovering) onHover(index);
                      },
                      child: Container(
                        color: isHighlighted
                            ? theme.colorScheme.primary.withValues(alpha: 0.12)
                            : Colors.transparent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              option.icon,
                              size: 18,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                option.label,
                                style: TextStyle(
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}
