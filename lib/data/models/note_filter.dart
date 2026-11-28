import 'package:material_ui/material_ui.dart';
import 'inknote_model.dart';

enum QuickMemoFilter { all, onlyQuickMemo, excludeQuickMemo }

enum DateFilter { all, today, last7Days, last30Days, custom }

/// Not listesi filtresi. Varsayılan (boş) filtre tüm notları geçirir.
class NoteFilter {
  /// Seçili etiketlerden en az birine sahip notlar geçer.
  final Set<String> tagIds;
  final DateFilter date;

  /// [DateFilter.custom] seçiliyken kullanılan aralık (başlangıç/bitiş dahil).
  final DateTimeRange? customRange;
  final QuickMemoFilter quickMemo;

  const NoteFilter({
    this.tagIds = const {},
    this.date = DateFilter.all,
    this.customRange,
    this.quickMemo = QuickMemoFilter.all,
  });

  bool get isActive =>
      tagIds.isNotEmpty ||
      date != DateFilter.all ||
      quickMemo != QuickMemoFilter.all;

  /// Artık var olmayan (silinmiş) etiketleri filtreden çıkarır; aksi halde
  /// silinmiş bir etiket yüzünden hiçbir not görünmez ve neden anlaşılmaz.
  NoteFilter retainingTags(Set<String> existingTagIds) {
    return NoteFilter(
      tagIds: tagIds.intersection(existingTagIds),
      date: date,
      customRange: customRange,
      quickMemo: quickMemo,
    );
  }

  /// Tarih filtresi notun son düzenleme tarihine (updatedAt) göre uygulanır;
  /// not listesindeki kartta gösterilen tarih de budur.
  bool matches(InknoteModel note, DateTime now) {
    if (tagIds.isNotEmpty && !note.tags.any(tagIds.contains)) return false;
    if (!_matchesDate(note.updatedAt, now)) return false;

    switch (quickMemo) {
      case QuickMemoFilter.all:
        return true;
      case QuickMemoFilter.onlyQuickMemo:
        return note.isQuickMemo;
      case QuickMemoFilter.excludeQuickMemo:
        return !note.isQuickMemo;
    }
  }

  bool _matchesDate(DateTime updatedAt, DateTime now) {
    switch (date) {
      case DateFilter.all:
        return true;
      case DateFilter.today:
        return updatedAt.year == now.year &&
            updatedAt.month == now.month &&
            updatedAt.day == now.day;
      case DateFilter.last7Days:
        return !updatedAt.isBefore(now.subtract(const Duration(days: 7)));
      case DateFilter.last30Days:
        return !updatedAt.isBefore(now.subtract(const Duration(days: 30)));
      case DateFilter.custom:
        final range = customRange;
        if (range == null) return true;
        final start = DateTime(
          range.start.year,
          range.start.month,
          range.start.day,
        );
        final endExclusive = DateTime(
          range.end.year,
          range.end.month,
          range.end.day + 1,
        );
        return !updatedAt.isBefore(start) && updatedAt.isBefore(endExclusive);
    }
  }
}
