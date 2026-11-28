import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../data/models/note_filter.dart';
import '../../providers/tag_provider.dart';

/// Not listesi filtre paneli. Kapatılırsa (vazgeçilirse) null döner ve
/// mevcut filtre korunur.
Future<NoteFilter?> showNoteFilterSheet(
  BuildContext context,
  NoteFilter current,
) {
  return showModalBottomSheet<NoteFilter>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _NoteFilterSheet(initial: current),
  );
}

class _NoteFilterSheet extends ConsumerStatefulWidget {
  final NoteFilter initial;

  const _NoteFilterSheet({required this.initial});

  @override
  ConsumerState<_NoteFilterSheet> createState() => _NoteFilterSheetState();
}

class _NoteFilterSheetState extends ConsumerState<_NoteFilterSheet> {
  static final DateFormat _dateFormat = DateFormat('dd.MM.yyyy');

  late Set<String> _tagIds;
  late DateFilter _date;
  DateTimeRange? _customRange;
  late QuickMemoFilter _quickMemo;

  @override
  void initState() {
    super.initState();
    _tagIds = {...widget.initial.tagIds};
    _date = widget.initial.date;
    _customRange = widget.initial.customRange;
    _quickMemo = widget.initial.quickMemo;
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year, now.month, now.day + 1),
      initialDateRange: _customRange,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _customRange = picked;
      _date = DateFilter.custom;
    });
  }

  NoteFilter _buildFilter() {
    return NoteFilter(
      tagIds: _tagIds,
      date: _date,
      customRange: _date == DateFilter.custom ? _customRange : null,
      quickMemo: _quickMemo,
    );
  }

  String get _customLabel {
    final range = _customRange;
    if (range == null) return 'Tarih aralığı';
    return '${_dateFormat.format(range.start)} – ${_dateFormat.format(range.end)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tags = ref.watch(tagsProvider);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Filtrele', style: theme.textTheme.titleMedium),
            _sectionTitle(theme, 'Etiket'),
            if (tags.isEmpty)
              Text(
                'Henüz etiket yok. Etiketler, notu açıp etiket düğmesinden eklenir.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in tags)
                  FilterChip(
                    avatar: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: tag.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    label: Text(tag.name),
                    selected: _tagIds.contains(tag.id),
                    showCheckmark: false,
                    selectedColor: tag.color.withValues(alpha: 0.3),
                    onSelected: (selected) => setState(() {
                      if (selected) {
                        _tagIds.add(tag.id);
                      } else {
                        _tagIds.remove(tag.id);
                      }
                    }),
                  ),
              ],
            ),
            _sectionTitle(theme, 'Tarih (son düzenleme)'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _dateChip(DateFilter.all, 'Tümü'),
                _dateChip(DateFilter.today, 'Bugün'),
                _dateChip(DateFilter.last7Days, 'Son 7 gün'),
                _dateChip(DateFilter.last30Days, 'Son 30 gün'),
                ChoiceChip(
                  avatar: const Icon(Icons.date_range, size: 18),
                  label: Text(_customLabel),
                  selected: _date == DateFilter.custom,
                  onSelected: (_) => _pickCustomRange(),
                ),
              ],
            ),
            _sectionTitle(theme, 'Quick Memo'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _quickMemoChip(QuickMemoFilter.all, 'Tümü'),
                _quickMemoChip(
                  QuickMemoFilter.onlyQuickMemo,
                  'Yalnız Quick Memo',
                ),
                _quickMemoChip(
                  QuickMemoFilter.excludeQuickMemo,
                  'Quick Memo hariç',
                ),
              ],
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, const NoteFilter()),
                    child: const Text('Temizle'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, _buildFilter()),
                    child: const Text('Uygula'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _dateChip(DateFilter value, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _date == value,
      onSelected: (_) => setState(() => _date = value),
    );
  }

  Widget _quickMemoChip(QuickMemoFilter value, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _quickMemo == value,
      onSelected: (_) => setState(() => _quickMemo = value),
    );
  }
}
