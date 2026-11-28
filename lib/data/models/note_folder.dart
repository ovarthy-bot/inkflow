import 'package:material_ui/material_ui.dart';

/// Kullanıcının oluşturduğu not klasörü. Notlar klasöre [InknoteModel.folderId]
/// alanıyla bağlanır; klasörün kendisi yalnızca kimlik, ad ve renk taşır.
///
/// Etiketlerdeki ([NoteTag]) desenle aynı şekilde her kayıt son değişiklik
/// zamanını ([updatedAtMs]) ve silinme işaretini ([deleted], tombstone) taşır.
/// Böylece bir klasörün silinmesi, notların klasörsüz kalmasıyla tutarlı olur.
class NoteFolder {
  final String id;
  final String name;
  final int colorValue;

  /// Son değişiklik zamanı (epoch ms).
  final int updatedAtMs;

  /// Silinmiş klasör. Kayıt olarak tutulur ki eski bir kopya geri gelmesin.
  final bool deleted;

  const NoteFolder({
    required this.id,
    required this.name,
    required this.colorValue,
    this.updatedAtMs = 0,
    this.deleted = false,
  });

  Color get color => Color(colorValue);

  NoteFolder copyWith({
    String? name,
    int? colorValue,
    int? updatedAtMs,
    bool? deleted,
  }) {
    return NoteFolder(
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

  /// Eski kayıtlarda [updatedAtMs] ve [deleted] yoktur; 0 ve false kabul edilir.
  factory NoteFolder.fromJson(Map<String, dynamic> json) => NoteFolder(
    id: json['id'] as String,
    name: json['name'] as String,
    colorValue: json['colorValue'] as int,
    updatedAtMs: (json['updatedAtMs'] as int?) ?? 0,
    deleted: (json['deleted'] as bool?) ?? false,
  );

  @override
  bool operator ==(Object other) =>
      other is NoteFolder &&
      other.id == id &&
      other.name == name &&
      other.colorValue == colorValue &&
      other.updatedAtMs == updatedAtMs &&
      other.deleted == deleted;

  @override
  int get hashCode => Object.hash(id, name, colorValue, updatedAtMs, deleted);
}

/// Yerel klasör kayıtlarını uzak kayıtlarla birleştirir. Her klasör için en
/// son değişen kayıt (updatedAtMs) kazanır; eşitlikte yerel kayıt korunur.
Map<String, NoteFolder> mergeFolderRecords(
  Map<String, NoteFolder> local,
  Iterable<NoteFolder> incoming,
) {
  final merged = Map<String, NoteFolder>.of(local);
  for (final record in incoming) {
    final current = merged[record.id];
    if (current == null || record.updatedAtMs > current.updatedAtMs) {
      merged[record.id] = record;
    }
  }
  return merged;
}

/// Klasörlere atanabilecek renkler. Etiketlerden farklı olarak renk tekilliği
/// aranmaz; renk yalnızca görsel ayrım içindir.
const List<Color> noteFolderPalette = [
  Color(0xFF1E88E5), // Mavi
  Color(0xFF00897B), // Yeşil-mavi
  Color(0xFF7CB342), // Yeşil
  Color(0xFFFB8C00), // Turuncu
  Color(0xFF8E24AA), // Mor
  Color(0xFFD81B60), // Pembe
  Color(0xFF6D4C41), // Kahverengi
  Color(0xFF546E7A), // Gri-mavi
];
