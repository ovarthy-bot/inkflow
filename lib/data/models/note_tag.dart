import 'package:material_ui/material_ui.dart';

/// Kullanıcının oluşturduğu etiket. Her etiketin kendine özel bir rengi vardır;
/// renkler [noteTagPalette] içinden seçilir ve etiketler arasında tekil tutulur.
///
/// Etiketler cihazlar arasında `tags.json` ile senkronize edilir. Bu yüzden
/// her kayıt son değişiklik zamanını ([updatedAtMs]) ve silinme işaretini
/// ([deleted], tombstone) taşır.
class NoteTag {
  final String id;
  final String name;
  final int colorValue;

  /// Son değişiklik zamanı (epoch ms). Birleştirmede en yeni kayıt kazanır.
  final int updatedAtMs;

  /// Silinmiş etiket. Silme de diğer cihazlara ulaşsın diye kayıt olarak tutulur.
  final bool deleted;

  const NoteTag({
    required this.id,
    required this.name,
    required this.colorValue,
    this.updatedAtMs = 0,
    this.deleted = false,
  });

  Color get color => Color(colorValue);

  NoteTag copyWith({
    String? name,
    int? colorValue,
    int? updatedAtMs,
    bool? deleted,
  }) {
    return NoteTag(
      id: id,
      name: name ?? this.name,
      colorValue: colorValue ?? this.colorValue,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      deleted: deleted ?? this.deleted,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorValue': colorValue,
    'updatedAtMs': updatedAtMs,
    'deleted': deleted,
  };

  /// Eski sürümlerin kaydettiği kayıtlarda [updatedAtMs] ve [deleted] yoktur;
  /// bu durumda sırasıyla 0 ve false kabul edilir.
  factory NoteTag.fromJson(Map<String, dynamic> json) => NoteTag(
    id: json['id'] as String,
    name: json['name'] as String,
    colorValue: json['colorValue'] as int,
    updatedAtMs: (json['updatedAtMs'] as int?) ?? 0,
    deleted: (json['deleted'] as bool?) ?? false,
  );

  @override
  bool operator ==(Object other) =>
      other is NoteTag &&
      other.id == id &&
      other.name == name &&
      other.colorValue == colorValue &&
      other.updatedAtMs == updatedAtMs &&
      other.deleted == deleted;

  @override
  int get hashCode => Object.hash(id, name, colorValue, updatedAtMs, deleted);
}

/// Yerel etiket kayıtlarını uzak kayıtlarla birleştirir. Her etiket için en
/// son değişen kayıt (updatedAtMs) kazanır; eşitlikte yerel kayıt korunur.
/// Yerelde olup uzakta olmayan kayıtlar silinmez.
Map<String, NoteTag> mergeTagRecords(
  Map<String, NoteTag> local,
  Iterable<NoteTag> incoming,
) {
  final merged = Map<String, NoteTag>.of(local);
  for (final record in incoming) {
    final current = merged[record.id];
    if (current == null || record.updatedAtMs > current.updatedAtMs) {
      merged[record.id] = record;
    }
  }
  return merged;
}

/// Etiketlere atanabilecek renkler. Bir renk aynı anda yalnızca bir etiket
/// tarafından kullanılabilir, bu yüzden en fazla bu kadar etiket olabilir.
const List<Color> noteTagPalette = [
  Color(0xFFE53935), // Kırmızı
  Color(0xFFFB8C00), // Turuncu
  Color(0xFFFDD835), // Sarı
  Color(0xFF7CB342), // Yeşil
  Color(0xFF00897B), // Yeşil-mavi
  Color(0xFF00ACC1), // Turkuaz
  Color(0xFF1E88E5), // Mavi
  Color(0xFF3949AB), // Lacivert
  Color(0xFF8E24AA), // Mor
  Color(0xFFD81B60), // Pembe
  Color(0xFF6D4C41), // Kahverengi
  Color(0xFF607D8B), // Gri-mavi
];
