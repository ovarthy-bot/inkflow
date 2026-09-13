import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

@HiveType(typeId: 0)
class Note extends HiveObject {
  @HiveField(0)
  String id;

  @HiveField(1)
  String title;

  @HiveField(2)
  String content;

  @HiveField(3)
  DateTime lastModified;

  @HiveField(4)
  List<StrokeData> strokes;

  @HiveField(5)
  List<TextData> texts;

  @HiveField(6)
  String? pdfPath;

  Note({
    required this.id,
    this.title = '',
    this.content = '',
    required this.lastModified,
    List<StrokeData>? strokes,
    List<TextData>? texts,
    this.pdfPath,
  }) : strokes = strokes ?? [],
       texts = texts ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'lastModified': lastModified.toIso8601String(),
    'strokes': strokes.map((s) => s.toJson()).toList(),
    'texts': texts.map((t) => t.toJson()).toList(),
    'pdfPath': pdfPath,
  };

  factory Note.fromJson(Map<String, dynamic> json) => Note(
    id: json['id'],
    title: json['title'] ?? '',
    content: json['content'] ?? '',
    lastModified: DateTime.parse(json['lastModified']),
    strokes: (json['strokes'] as List<dynamic>?)
        ?.map((s) => StrokeData.fromJson(s as Map<String, dynamic>))
        .toList() ?? [],
    texts: (json['texts'] as List<dynamic>?)
        ?.map((t) => TextData.fromJson(t as Map<String, dynamic>))
        .toList() ?? [],
    pdfPath: json['pdfPath'],
  );
}

@HiveType(typeId: 1)
class StrokeData {
  @HiveField(0)
  final List<OffsetData> points;

  @HiveField(1)
  final int colorValue;

  @HiveField(2)
  final double size;

  @HiveField(3)
  final bool isEraser;

  StrokeData({
    required this.points,
    required this.colorValue,
    this.size = 5.0,
    this.isEraser = false,
  });

  Map<String, dynamic> toJson() => {
    'points': points.map((p) => p.toJson()).toList(),
    'colorValue': colorValue,
    'size': size,
    'isEraser': isEraser,
  };

  factory StrokeData.fromJson(Map<String, dynamic> json) => StrokeData(
    points: (json['points'] as List<dynamic>)
        .map((p) => OffsetData.fromJson(p as Map<String, dynamic>))
        .toList(),
    colorValue: json['colorValue'],
    size: json['size'] ?? 5.0,
    isEraser: json['isEraser'] ?? false,
  );
}

@HiveType(typeId: 2)
class OffsetData {
  @HiveField(0)
  final double dx;

  @HiveField(1)
  final double dy;

  @HiveField(2)
  final double pressure;

  @HiveField(3)
  final int? timeMs;

  OffsetData(this.dx, this.dy, [this.pressure = 1.0, this.timeMs]);

  Map<String, dynamic> toJson() => {
    'dx': dx,
    'dy': dy,
    'pressure': pressure,
    'timeMs': timeMs,
  };

  factory OffsetData.fromJson(Map<String, dynamic> json) => OffsetData(
    (json['dx'] as num).toDouble(),
    (json['dy'] as num).toDouble(),
    (json['pressure'] as num?)?.toDouble() ?? 1.0,
    json['timeMs'] as int?,
  );
}

// Manual Adapters
class NoteAdapter extends TypeAdapter<Note> {
  @override
  final int typeId = 0;

  @override
  Note read(BinaryReader reader) {
    return Note(
      id: reader.readString(),
      title: reader.readString(),
      content: reader.readString(),
      lastModified: DateTime.fromMillisecondsSinceEpoch(reader.readInt()),
      strokes: List<StrokeData>.from(reader.readList().cast<StrokeData>()),
      texts: reader.availableBytes > 0 ? List<TextData>.from(reader.readList().cast<TextData>()) : [],
      pdfPath: reader.availableBytes > 0 ? reader.readString() : null,
    );
  }

  @override
  void write(BinaryWriter writer, Note obj) {
    writer.writeString(obj.id);
    writer.writeString(obj.title);
    writer.writeString(obj.content);
    writer.writeInt(obj.lastModified.millisecondsSinceEpoch);
    writer.writeList(obj.strokes);
    writer.writeList(obj.texts);
    if (obj.pdfPath != null) {
      writer.writeString(obj.pdfPath!);
    }
  }
}

class StrokeDataAdapter extends TypeAdapter<StrokeData> {
  @override
  final int typeId = 1;

  @override
  StrokeData read(BinaryReader reader) {
    return StrokeData(
      points: List<OffsetData>.from(reader.readList().cast<OffsetData>()),
      colorValue: reader.readInt(),
      size: reader.readDouble(),
      isEraser: reader.readBool(),
    );
  }

  @override
  void write(BinaryWriter writer, StrokeData obj) {
    writer.writeList(obj.points);
    writer.writeInt(obj.colorValue);
    writer.writeDouble(obj.size);
    writer.writeBool(obj.isEraser);
  }
}

class OffsetDataAdapter extends TypeAdapter<OffsetData> {
  @override
  final int typeId = 2;

  @override
  OffsetData read(BinaryReader reader) {
    try {
      final dx = reader.readDouble();
      final dy = reader.readDouble();
      double pressure = 1.0;
      int? timeMs;
      if (reader.availableBytes > 0) {
        try {
          pressure = reader.readDouble();
        } catch (_) {}
      }
      if (reader.availableBytes > 0) {
        try {
          timeMs = reader.readInt();
        } catch (_) {}
      }
      return OffsetData(dx, dy, pressure, timeMs);
    } catch (e) {
      return OffsetData(0, 0, 1.0, null);
    }
  }

  @override
  void write(BinaryWriter writer, OffsetData obj) {
    writer.writeDouble(obj.dx);
    writer.writeDouble(obj.dy);
    writer.writeDouble(obj.pressure);
    if (obj.timeMs != null) {
      writer.writeInt(obj.timeMs!);
    }
  }
}

@HiveType(typeId: 3)
class TextData {
  @HiveField(0)
  final String id;

  @HiveField(1)
  String text;

  @HiveField(2)
  double x;

  @HiveField(3)
  double y;

  @HiveField(4)
  int colorValue;

  @HiveField(5)
  double fontSize;

  @HiveField(6)
  bool isBold;

  TextData({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    required this.colorValue,
    required this.fontSize,
    this.isBold = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'x': x,
    'y': y,
    'colorValue': colorValue,
    'fontSize': fontSize,
    'isBold': isBold,
  };

  factory TextData.fromJson(Map<String, dynamic> json) {
    return TextData(
      id: json['id'],
      text: json['text'],
      x: json['x'] ?? 0.0,
      y: json['y'] ?? 0.0,
      colorValue: json['colorValue'],
      fontSize: json['fontSize'] ?? 24.0,
      isBold: json['isBold'] ?? false,
    );
  }
}

class TextDataAdapter extends TypeAdapter<TextData> {
  @override
  final int typeId = 3;

  @override
  TextData read(BinaryReader reader) {
    return TextData(
      id: reader.readString(),
      text: reader.readString(),
      x: reader.readDouble(),
      y: reader.readDouble(),
      colorValue: reader.readInt(),
      fontSize: reader.readDouble(),
      isBold: reader.availableBytes > 0 ? reader.readBool() : false,
    );
  }

  @override
  void write(BinaryWriter writer, TextData obj) {
    writer.writeString(obj.id);
    writer.writeString(obj.text);
    writer.writeDouble(obj.x);
    writer.writeDouble(obj.y);
    writer.writeInt(obj.colorValue);
    writer.writeDouble(obj.fontSize);
    writer.writeBool(obj.isBold);
  }
}
