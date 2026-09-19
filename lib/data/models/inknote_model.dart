class InknoteModel {
  String id;
  String title;
  String content;
  List<String> tags;
  DateTime createdAt;
  DateTime updatedAt;
  List<Stroke> strokes;
  List<TextData> texts;
  List<ImageData> images;
  bool isDeleted;
  DateTime? deletedAt;
  String? pdfPath;

  String? _imagePath;
  String? get imagePath => images.isNotEmpty ? images.first.path : _imagePath;
  set imagePath(String? value) {
    _imagePath = value;
  }

  int pageCount;

  InknoteModel({
    required this.id,
    this.title = '',
    this.content = '',
    List<String>? tags,
    required this.createdAt,
    required this.updatedAt,
    List<Stroke>? strokes,
    List<TextData>? texts,
    List<ImageData>? images,
    this.isDeleted = false,
    this.deletedAt,
    this.pdfPath,
    String? imagePath,
    this.pageCount = 1,
  }) : tags = tags ?? [],
       strokes = strokes ?? [],
       texts = texts ?? [],
       images = images ?? [],
       _imagePath = imagePath;

  bool get isEmptyContent =>
      strokes.isEmpty &&
      content.isEmpty &&
      texts.isEmpty &&
      pdfPath == null &&
      imagePath == null &&
      images.isEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'tags': tags,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'strokes': strokes.map((s) => s.toJson()).toList(),
    'texts': texts.map((t) => t.toJson()).toList(),
    'images': images.map((i) => i.toJson()).toList(),
    'isDeleted': isDeleted,
    'deletedAt': deletedAt?.toIso8601String(),
    'pdfPath': pdfPath,
    'imagePath': imagePath,
    'pageCount': pageCount,
  };

  factory InknoteModel.fromJson(Map<String, dynamic> json) {
    final model = InknoteModel(
      id: json['id'],
      title: json['title'] ?? '',
      content: json['content'] ?? '',
      tags: List<String>.from(json['tags'] ?? []),
      createdAt: DateTime.parse(json['createdAt']),
      updatedAt: DateTime.parse(json['updatedAt']),
      strokes:
          (json['strokes'] as List<dynamic>?)
              ?.map((s) => Stroke.fromJson(s as Map<String, dynamic>))
              .toList() ??
          [],
      texts:
          (json['texts'] as List<dynamic>?)
              ?.map((t) => TextData.fromJson(t as Map<String, dynamic>))
              .toList() ??
          [],
      images:
          (json['images'] as List<dynamic>?)
              ?.map((i) => ImageData.fromJson(i as Map<String, dynamic>))
              .toList() ??
          [],
      isDeleted: json['isDeleted'] ?? false,
      deletedAt: json['deletedAt'] != null
          ? DateTime.parse(json['deletedAt'])
          : null,
      pdfPath: json['pdfPath'],
      imagePath: json['imagePath'],
      pageCount: json['pageCount'] ?? 1,
    );

    // Migrate existing single imagePath to images list if it exists and list is empty
    if (model.images.isEmpty && model._imagePath != null) {
      model.images.add(
        ImageData(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          path: model._imagePath!,
          x: 0,
          y: 50,
          width: 800,
          height: 800, // placeholder, will be constrained by UI
        ),
      );
    }
    return model;
  }
}

class ImageData {
  String id;
  String path;
  double x;
  double y;
  double width;
  double height;
  double rotation;

  ImageData({
    required this.id,
    required this.path,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0.0,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'path': path,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'rotation': rotation,
  };

  factory ImageData.fromJson(Map<String, dynamic> json) => ImageData(
    id: json['id'],
    path: json['path'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num).toDouble(),
    height: (json['height'] as num).toDouble(),
    rotation: (json['rotation'] as num?)?.toDouble() ?? 0.0,
  );
}

class Stroke {
  List<Point> points;
  List<double> pressure;
  String color;
  double strokeWidth;

  Stroke({
    required this.points,
    required this.pressure,
    required this.color,
    required this.strokeWidth,
  });

  Map<String, dynamic> toJson() => {
    'points': points.map((p) => p.toJson()).toList(),
    'pressure': pressure,
    'color': color,
    'strokeWidth': strokeWidth,
  };

  factory Stroke.fromJson(Map<String, dynamic> json) => Stroke(
    points: (json['points'] as List<dynamic>)
        .map((p) => Point.fromJson(p as Map<String, dynamic>))
        .toList(),
    pressure: List<double>.from(json['pressure'] ?? []),
    color: json['color'] ?? '#000000',
    strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 1.0,
  );
}

class Point {
  double x;
  double y;

  Point(this.x, this.y);

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  factory Point.fromJson(Map<String, dynamic> json) =>
      Point((json['x'] as num).toDouble(), (json['y'] as num).toDouble());
}

class TextData {
  String id;
  String text;
  double x;
  double y;
  int colorValue;
  double fontSize;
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

  factory TextData.fromJson(Map<String, dynamic> json) => TextData(
    id: json['id'],
    text: json['text'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    colorValue: json['colorValue'],
    fontSize: (json['fontSize'] as num).toDouble(),
    isBold: json['isBold'] ?? false,
  );
}
