import 'inknote_model.dart';

/// Düzenleyici metnini (satırları '\n' ile ayrılmış) mevcut checklist satırlarıyla
/// eşler ve yeni satır listesini döndürür.
///
/// Ortak önek ve sonek satırları olduğu gibi kalır (kimlik ve işaret korunur).
/// Aradaki değişen satırlar sırayla eşlenir: eşleşen eski satırın kimliği ve
/// işareti yeni satıra aktarılır, fazla yeni satırlar [newRowId] ile yeni
/// kimlik alır, fazla eski satırlar kaldırılır. Bu sayede:
///  * iki satırı birleştirmek (Backspace) ilk satırın işaretini korur,
///  * araya Enter ile satır eklemek yeni satırı işaretsiz açar,
///  * bir satırı silmek yalnızca o satırı kaldırır.
List<ChecklistRow> reconcileChecklistRows({
  required List<ChecklistRow> rows,
  required String text,
  required String Function() newRowId,
}) {
  final newLines = text.split('\n');
  final oldLines = [for (final r in rows) r.text];

  var prefix = 0;
  while (prefix < oldLines.length &&
      prefix < newLines.length &&
      oldLines[prefix] == newLines[prefix]) {
    prefix++;
  }

  var suffix = 0;
  while (suffix < oldLines.length - prefix &&
      suffix < newLines.length - prefix &&
      oldLines[oldLines.length - 1 - suffix] ==
          newLines[newLines.length - 1 - suffix]) {
    suffix++;
  }

  final oldEnd = oldLines.length - suffix;
  final newEnd = newLines.length - suffix;
  final oldMidCount = oldEnd - prefix;

  final result = <ChecklistRow>[
    ...rows.take(prefix),
  ];
  for (var j = prefix; j < newEnd; j++) {
    final k = j - prefix;
    if (k < oldMidCount) {
      final old = rows[prefix + k];
      result.add(
        ChecklistRow(id: old.id, text: newLines[j], checked: old.checked),
      );
    } else {
      result.add(ChecklistRow(id: newRowId(), text: newLines[j]));
    }
  }
  result.addAll(rows.skip(oldEnd));
  return result;
}
