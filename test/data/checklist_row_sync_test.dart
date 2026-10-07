import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/checklist_row_sync.dart';
import 'package:inkflow/data/models/inknote_model.dart';

/// Düzenleyici metni ile satır listesi arasındaki eşleme: Enter, Backspace ve
/// satır silme senaryolarında kimliklerin ve işaretlerin doğru satırda kalması.
void main() {
  var seq = 0;
  String newId() => 'new${seq++}';

  setUp(() => seq = 0);

  ChecklistRow row(String id, String text, {bool checked = false}) =>
      ChecklistRow(id: id, text: text, checked: checked);

  List<String> texts(List<ChecklistRow> rows) => [for (final r in rows) r.text];
  List<String> ids(List<ChecklistRow> rows) => [for (final r in rows) r.id];
  List<bool> checks(List<ChecklistRow> rows) => [for (final r in rows) r.checked];

  test('metin değişmemişse satırlar aynen kalır', () {
    final rows = [row('a', 'A', checked: true), row('b', 'B')];
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'A\nB',
      newRowId: newId,
    );
    expect(ids(next), ['a', 'b']);
    expect(checks(next), [true, false]);
  });

  test('Enter ile araya satır eklemek: yeni satır işaretsiz açılır', () {
    final rows = [row('a', 'A', checked: true), row('b', 'B', checked: true)];
    // "A" ile "B" arasına Enter: B1 + yeni boş satır + B2 gibi bir durum yerine
    // basit ekleme: A, yeni X, B.
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'A\nX\nB',
      newRowId: newId,
    );
    expect(texts(next), ['A', 'X', 'B']);
    expect(ids(next), ['a', 'new0', 'b']);
    expect(checks(next), [true, false, true]);
  });

  test('Enter satırı ortadan böldüğünde ilk parça kimliği ve işaretini korur', () {
    final rows = [row('a', 'A'), row('b', 'BCD', checked: true), row('c', 'C')];
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'A\nB\nCD\nC',
      newRowId: newId,
    );
    expect(texts(next), ['A', 'B', 'CD', 'C']);
    expect(ids(next), ['a', 'b', 'new0', 'c']);
    expect(checks(next), [false, true, false, false]);
  });

  test('Backspace ile iki satırı birleştirmek: ilk satırın işareti korunur', () {
    final rows = [
      row('a', 'A', checked: true),
      row('b', 'B'),
      row('c', 'C', checked: true),
    ];
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'AB\nC',
      newRowId: newId,
    );
    expect(texts(next), ['AB', 'C']);
    expect(ids(next), ['a', 'c']);
    expect(checks(next), [true, true]);
  });

  test('ortadaki bir satırı silmek yalnızca o satırı kaldırır', () {
    final rows = [
      row('a', 'A'),
      row('b', 'B', checked: true),
      row('c', 'C', checked: true),
    ];
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'A\nC',
      newRowId: newId,
    );
    expect(ids(next), ['a', 'c']);
    expect(checks(next), [false, true]);
  });

  test('bir satırın metnini değiştirmek kimliği ve işareti korur', () {
    final rows = [row('a', 'A'), row('b', 'B', checked: true), row('c', 'C')];
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'A\nBx\nC',
      newRowId: newId,
    );
    expect(texts(next), ['A', 'Bx', 'C']);
    expect(ids(next), ['a', 'b', 'c']);
    expect(checks(next), [false, true, false]);
  });

  test('sona yeni satır (sondaki Enter) boş satır olarak eklenir', () {
    final rows = [row('a', 'A')];
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'A\n',
      newRowId: newId,
    );
    expect(texts(next), ['A', '']);
    expect(ids(next), ['a', 'new0']);
  });

  test('tüm metin silindiğinde tek boş satır kalır, ilk satırın kimliği korunur', () {
    final rows = [row('a', 'A', checked: true), row('b', 'B')];
    final next = reconcileChecklistRows(
      rows: rows,
      text: '',
      newRowId: newId,
    );
    expect(texts(next), ['']);
    expect(ids(next), ['a']);
  });

  test('aynı metinli satırlar sayılarıyla doğru eşlenir', () {
    final rows = [row('a', 'X'), row('b', 'X', checked: true)];
    final next = reconcileChecklistRows(
      rows: rows,
      text: 'X',
      newRowId: newId,
    );
    expect(ids(next), ['a']);
    expect(checks(next), [false]);
  });
}
