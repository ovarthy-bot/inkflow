class InknoteModel {
  String id;
  String title;
  String content;
  List<String> tags;

  /// Notun bulunduğu klasörün kimliği (bkz. [NoteFolder]); null ise not
  /// klasörsüzdür ve yalnızca "Tümü" / "Klasörsüz" görünümünde listelenir.
  String? folderId;
  DateTime createdAt;
  DateTime updatedAt;
  List<Stroke> strokes;
  List<TextData> texts;
  List<ImageData> images;
  List<AudioNoteData> audioNotes;
  List<ChecklistData> checklists;
  List<ReminderData> reminders;
  // El yazısından MyScript iink ile tanınan matematik ifadeleri (bkz.
  // MathRecognizerBackend) — her biri texts/checklists ile aynı desende.
  List<MathBlockData> mathBlocks;
  // "/" blok menüsünden eklenen yeni blok türleri (bkz. CanvasWidget
  // _handleSlashMenuSelect) — her biri texts/checklists ile aynı desende
  // (ayrı tipli liste, ayrı toJson/fromJson), notion-killer'daki tek
  // polimorfik Block{type,content} modelinden FARKLI olarak inkflow'un
  // mevcut "her blok türü kendi listesi" kuralını izler.
  List<DividerData> dividers;
  List<ToggleData> toggles;
  List<TableData> tables;
  List<CodeBlockData> codeBlocks;
  List<BookmarkData> bookmarks;
  List<EmbedData> embeds;
  List<FileAttachmentData> fileAttachments;
  bool isDeleted;
  DateTime? deletedAt;
  String? pdfPath;

  /// S Pen hızlı notu (QuickMemoScreen ile oluşturulan not). Not listesindeki
  /// "Quick Memo" filtresi bu alana göre çalışır.
  bool isQuickMemo;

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
    this.folderId,
    required this.createdAt,
    required this.updatedAt,
    List<Stroke>? strokes,
    List<TextData>? texts,
    List<ImageData>? images,
    List<AudioNoteData>? audioNotes,
    List<ChecklistData>? checklists,
    List<ReminderData>? reminders,
    List<DividerData>? dividers,
    List<ToggleData>? toggles,
    List<TableData>? tables,
    List<CodeBlockData>? codeBlocks,
    List<BookmarkData>? bookmarks,
    List<EmbedData>? embeds,
    List<FileAttachmentData>? fileAttachments,
    List<MathBlockData>? mathBlocks,
    this.isDeleted = false,
    this.deletedAt,
    this.pdfPath,
    this._imagePath,
    this.pageCount = 1,
    this.isQuickMemo = false,
  }) : tags = tags ?? [],
       strokes = strokes ?? [],
       texts = texts ?? [],
       images = images ?? [],
       audioNotes = audioNotes ?? [],
       checklists = checklists ?? [],
       reminders = reminders ?? [],
       dividers = dividers ?? [],
       toggles = toggles ?? [],
       tables = tables ?? [],
       codeBlocks = codeBlocks ?? [],
       bookmarks = bookmarks ?? [],
       embeds = embeds ?? [],
       fileAttachments = fileAttachments ?? [],
       mathBlocks = mathBlocks ?? [];

  bool get isEmptyContent =>
      strokes.isEmpty &&
      content.isEmpty &&
      texts.isEmpty &&
      pdfPath == null &&
      imagePath == null &&
      images.isEmpty &&
      audioNotes.isEmpty &&
      checklists.isEmpty &&
      reminders.isEmpty &&
      dividers.isEmpty &&
      toggles.isEmpty &&
      tables.isEmpty &&
      codeBlocks.isEmpty &&
      bookmarks.isEmpty &&
      embeds.isEmpty &&
      fileAttachments.isEmpty &&
      mathBlocks.isEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'tags': tags,
    'folderId': folderId,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'strokes': strokes.map((s) => s.toJson()).toList(),
    'texts': texts.map((t) => t.toJson()).toList(),
    'images': images.map((i) => i.toJson()).toList(),
    'audioNotes': audioNotes.map((a) => a.toJson()).toList(),
    'checklists': checklists.map((c) => c.toJson()).toList(),
    'reminders': reminders.map((r) => r.toJson()).toList(),
    'dividers': dividers.map((d) => d.toJson()).toList(),
    'toggles': toggles.map((t) => t.toJson()).toList(),
    'tables': tables.map((t) => t.toJson()).toList(),
    'codeBlocks': codeBlocks.map((c) => c.toJson()).toList(),
    'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
    'embeds': embeds.map((e) => e.toJson()).toList(),
    'fileAttachments': fileAttachments.map((f) => f.toJson()).toList(),
    'mathBlocks': mathBlocks.map((m) => m.toJson()).toList(),
    'isDeleted': isDeleted,
    'deletedAt': deletedAt?.toIso8601String(),
    'pdfPath': pdfPath,
    'imagePath': imagePath,
    'pageCount': pageCount,
    'isQuickMemo': isQuickMemo,
  };

  factory InknoteModel.fromJson(Map<String, dynamic> json) {
    final model = InknoteModel(
      id: json['id'],
      title: json['title'] ?? '',
      content: json['content'] ?? '',
      tags: List<String>.from(json['tags'] ?? []),
      folderId: json['folderId'] as String?,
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
      audioNotes:
          (json['audioNotes'] as List<dynamic>?)
              ?.map((a) => AudioNoteData.fromJson(a as Map<String, dynamic>))
              .toList() ??
          [],
      checklists:
          (json['checklists'] as List<dynamic>?)
              ?.map((c) => ChecklistData.fromJson(c as Map<String, dynamic>))
              .toList() ??
          [],
      reminders:
          (json['reminders'] as List<dynamic>?)
              ?.map((r) => ReminderData.fromJson(r as Map<String, dynamic>))
              .toList() ??
          [],
      dividers:
          (json['dividers'] as List<dynamic>?)
              ?.map((d) => DividerData.fromJson(d as Map<String, dynamic>))
              .toList() ??
          [],
      toggles:
          (json['toggles'] as List<dynamic>?)
              ?.map((t) => ToggleData.fromJson(t as Map<String, dynamic>))
              .toList() ??
          [],
      tables:
          (json['tables'] as List<dynamic>?)
              ?.map((t) => TableData.fromJson(t as Map<String, dynamic>))
              .toList() ??
          [],
      codeBlocks:
          (json['codeBlocks'] as List<dynamic>?)
              ?.map((c) => CodeBlockData.fromJson(c as Map<String, dynamic>))
              .toList() ??
          [],
      bookmarks:
          (json['bookmarks'] as List<dynamic>?)
              ?.map((b) => BookmarkData.fromJson(b as Map<String, dynamic>))
              .toList() ??
          [],
      embeds:
          (json['embeds'] as List<dynamic>?)
              ?.map((e) => EmbedData.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      fileAttachments:
          (json['fileAttachments'] as List<dynamic>?)
              ?.map(
                (f) => FileAttachmentData.fromJson(f as Map<String, dynamic>),
              )
              .toList() ??
          [],
      mathBlocks:
          (json['mathBlocks'] as List<dynamic>?)
              ?.map((m) => MathBlockData.fromJson(m as Map<String, dynamic>))
              .toList() ??
          [],
      isDeleted: json['isDeleted'] ?? false,
      deletedAt: json['deletedAt'] != null
          ? DateTime.parse(json['deletedAt'])
          : null,
      pdfPath: json['pdfPath'],
      imagePath: json['imagePath'],
      pageCount: json['pageCount'] ?? 1,
      // Bayrak eklenmeden önce kaydedilmiş hızlı notlar için başlık ön ekinden
      // çıkarım yapılır (QuickMemoScreen başlığı 'Quick Memo - ...' biçimindedir).
      isQuickMemo:
          json['isQuickMemo'] ??
          ((json['pdfPath'] == null) &&
              ((json['title'] as String?) ?? '').startsWith('Quick Memo - ')),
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

class TranscriptSegment {
  double start; // seconds
  double end; // seconds
  String text;

  TranscriptSegment({
    required this.start,
    required this.end,
    required this.text,
  });

  Map<String, dynamic> toJson() => {'start': start, 'end': end, 'text': text};

  factory TranscriptSegment.fromJson(Map<String, dynamic> json) =>
      TranscriptSegment(
        start: (json['start'] as num).toDouble(),
        end: (json['end'] as num).toDouble(),
        text: json['text'] ?? '',
      );
}

class AudioNoteData {
  String id;
  String path;
  int durationMs;
  DateTime createdAt;
  String? language;
  String? transcriptText;
  List<TranscriptSegment> transcriptSegments;

  AudioNoteData({
    required this.id,
    required this.path,
    required this.durationMs,
    required this.createdAt,
    this.language,
    this.transcriptText,
    List<TranscriptSegment>? transcriptSegments,
  }) : transcriptSegments = transcriptSegments ?? [];

  bool get hasTranscript =>
      transcriptSegments.isNotEmpty ||
      (transcriptText != null && transcriptText!.isNotEmpty);

  Map<String, dynamic> toJson() => {
    'id': id,
    'path': path,
    'durationMs': durationMs,
    'createdAt': createdAt.toIso8601String(),
    'language': language,
    'transcriptText': transcriptText,
    'transcriptSegments': transcriptSegments.map((s) => s.toJson()).toList(),
  };

  factory AudioNoteData.fromJson(Map<String, dynamic> json) => AudioNoteData(
    id: json['id'],
    path: json['path'],
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
    createdAt: json['createdAt'] != null
        ? DateTime.parse(json['createdAt'])
        : DateTime.now(),
    language: json['language'],
    transcriptText: json['transcriptText'],
    transcriptSegments:
        (json['transcriptSegments'] as List<dynamic>?)
            ?.map((s) => TranscriptSegment.fromJson(s as Map<String, dynamic>))
            .toList() ??
        [],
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

/// A sub-range of a [TextData.text] rendered in a color different from the
/// block's base [TextData.colorValue] — lets the user recolor just the
/// selected words instead of the whole text box. Ranges are kept
/// non-overlapping (see [TextData.setColorForRange]); offsets are UTF-16
/// code-unit indices, matching [TextSelection] and [String.substring].
class TextColorRange {
  int start;
  int end;
  int colorValue;

  TextColorRange({
    required this.start,
    required this.end,
    required this.colorValue,
  });

  Map<String, dynamic> toJson() => {
    'start': start,
    'end': end,
    'colorValue': colorValue,
  };

  factory TextColorRange.fromJson(Map<String, dynamic> json) => TextColorRange(
    start: json['start'] as int,
    end: json['end'] as int,
    colorValue: json['colorValue'] as int,
  );
}

class TextData {
  String id;
  String text;
  double x;
  double y;
  // Legacy: box width/left position from before text blocks became fixed,
  // full-page-width inline blocks (see CanvasWidget's `_kTextBoxWidth`/
  // `_kPageContentLeft`, which the renderer now uses instead). Kept only so
  // notes saved by older app versions still deserialize.
  double width;
  // Minimum height; 0.0 means "no explicit minimum — just fit the content",
  // which also matches every note saved before this field existed. The
  // actually-rendered height is always max(height, content-required-height).
  double height;
  int colorValue;
  double fontSize;
  bool isBold;
  bool isItalic;
  // "/" blok menüsünden gelen Alıntı/Not kutusu varyantları (bkz.
  // CanvasWidget._handleSlashMenuSelect) — isBold/isItalic ile aynı desende,
  // ayrı bir blok sınıfı yerine mevcut metin düzenleme/undo/yerleşim/kaydetme
  // altyapısını birebir yeniden kullanır. Arayüzde birbirini dışlar (biri
  // seçilince diğeri temizlenir) ama modelde bağımsız iki alandır. Eski
  // notlarda bu alanlar yoktur ve varsayılanları (false/null) davranışı
  // değiştirmez.
  bool isQuote;
  // null ise normal/alıntı metin; değilse bu bir "Not kutusu" (callout)
  // bloğudur ve değer, kutunun başında gösterilen emoji'dir (varsayılan 💡).
  String? calloutEmoji;
  // Selected-text coloring (see TextColorRange doc): ranges override
  // [colorValue] for the substring they cover; everything else renders in
  // [colorValue] as before. Empty for every block that was never recolored.
  List<TextColorRange> colorRanges;

  static const double defaultWidth = 220.0;

  TextData({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    this.width = defaultWidth,
    this.height = 0.0,
    required this.colorValue,
    required this.fontSize,
    this.isBold = false,
    this.isItalic = false,
    this.isQuote = false,
    this.calloutEmoji,
    List<TextColorRange>? colorRanges,
  }) : colorRanges = colorRanges ?? [];

  /// Recolors [start, end) to [newColorValue], splitting/trimming any
  /// existing ranges that overlap it so ranges never overlap afterwards.
  void setColorForRange(int start, int end, int newColorValue) {
    final len = text.length;
    final s = start.clamp(0, len);
    final e = end.clamp(0, len);
    if (s >= e) return;
    final kept = <TextColorRange>[];
    for (final r in colorRanges) {
      if (r.end <= s || r.start >= e) {
        kept.add(r);
        continue;
      }
      if (r.start < s) {
        kept.add(
          TextColorRange(start: r.start, end: s, colorValue: r.colorValue),
        );
      }
      if (r.end > e) {
        kept.add(
          TextColorRange(start: e, end: r.end, colorValue: r.colorValue),
        );
      }
    }
    kept.add(TextColorRange(start: s, end: e, colorValue: newColorValue));
    kept.sort((a, b) => a.start.compareTo(b.start));
    colorRanges = kept;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'colorValue': colorValue,
    'fontSize': fontSize,
    'isBold': isBold,
    'isItalic': isItalic,
    'isQuote': isQuote,
    'calloutEmoji': calloutEmoji,
    'colorRanges': colorRanges.map((r) => r.toJson()).toList(),
  };

  factory TextData.fromJson(Map<String, dynamic> json) {
    final x = (json['x'] as num).toDouble();
    // Notes saved before width/height existed: backfill using the exact
    // formula the old renderer used (page width 800 - x - 16 margin), so
    // upgraded notes keep wrapping identically instead of suddenly reflowing.
    final legacyWidth = (800.0 - x - 16.0).clamp(60.0, 800.0);
    return TextData(
      id: json['id'],
      text: json['text'],
      x: x,
      y: (json['y'] as num).toDouble(),
      width: (json['width'] as num?)?.toDouble() ?? legacyWidth,
      height: (json['height'] as num?)?.toDouble() ?? 0.0,
      colorValue: json['colorValue'],
      fontSize: (json['fontSize'] as num).toDouble(),
      isBold: json['isBold'] ?? false,
      isItalic: json['isItalic'] ?? false,
      isQuote: json['isQuote'] ?? false,
      calloutEmoji: json['calloutEmoji'],
      colorRanges: (json['colorRanges'] as List<dynamic>?)
          ?.map((r) => TextColorRange.fromJson(r as Map<String, dynamic>))
          .toList(),
    );
  }
}

class ChecklistRow {
  String id;
  String text;
  bool checked;

  ChecklistRow({required this.id, required this.text, this.checked = false});

  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'checked': checked};

  factory ChecklistRow.fromJson(Map<String, dynamic> json) => ChecklistRow(
    id: json['id'],
    text: json['text'] ?? '',
    checked: json['checked'] ?? false,
  );
}

/// Tek bir "yapılacaklar" bloğu: sayfada tek bir nesne olarak taşınır;
/// içindeki satırlar (checkbox + metin) blok içinde ayrı ayrı eklenir,
/// silinir, düzenlenir ve işaretlenir.
class ChecklistData {
  String id;
  double x;
  double y;
  double width;
  int colorValue;
  List<ChecklistRow> rows;
  // true ise bu blok bir madde işaretli LİSTE'dir: satırlar checkbox yerine
  // bir madde noktasıyla gösterilir ve "checked" alanı yok sayılır (bkz.
  // toolbar'daki "Liste" düğmesi). Eski notlarda bu alan yoktur ve varsayılan
  // false, yani her zamanki yapılacaklar-listesi davranışı değişmez.
  bool isBulletList;
  // true ise bu blok NUMARALI listedir: satırlar checkbox/madde noktası
  // yerine "1. 2. 3." ile gösterilir ve "checked" yok sayılır — isBulletList
  // ile aynı önceliğe sahip görsel bir varyant (bkz. "/" blok menüsü).
  // isBulletList ile birlikte true olmamalı; öncelik sırası (numbered >
  // bullet > checkbox) render tarafında uygulanır. Eski notlarda bu alan
  // yoktur ve varsayılan false, davranış değişmez.
  bool isNumberedList;

  ChecklistData({
    required this.id,
    required this.x,
    required this.y,
    this.width = 260.0,
    this.colorValue = 0xFF000000,
    List<ChecklistRow>? rows,
    this.isBulletList = false,
    this.isNumberedList = false,
  }) : rows = rows ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'colorValue': colorValue,
    'rows': rows.map((r) => r.toJson()).toList(),
    'isBulletList': isBulletList,
    'isNumberedList': isNumberedList,
  };

  factory ChecklistData.fromJson(Map<String, dynamic> json) => ChecklistData(
    id: json['id'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num?)?.toDouble() ?? 260.0,
    colorValue: json['colorValue'] ?? 0xFF000000,
    rows:
        (json['rows'] as List<dynamic>?)
            ?.map((r) => ChecklistRow.fromJson(r as Map<String, dynamic>))
            .toList() ??
        [],
    isBulletList: json['isBulletList'] ?? false,
    isNumberedList: json['isNumberedList'] ?? false,
  );
}

/// Bir nota bağlı tek bir hatırlatma. [notificationId], işletim sistemi
/// bildirim planlayıcısında (flutter_local_notifications) bu hatırlatmayı
/// tanımlayan sabit tam sayıdır — güncelleme/iptal için kullanılır.
class ReminderData {
  String id;
  DateTime triggerAt;
  DateTime createdAt;
  int notificationId;

  ReminderData({
    required this.id,
    required this.triggerAt,
    required this.createdAt,
    required this.notificationId,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'triggerAt': triggerAt.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'notificationId': notificationId,
  };

  factory ReminderData.fromJson(Map<String, dynamic> json) => ReminderData(
    id: json['id'],
    triggerAt: DateTime.parse(json['triggerAt']),
    createdAt: json['createdAt'] != null
        ? DateTime.parse(json['createdAt'])
        : DateTime.now(),
    notificationId: (json['notificationId'] as num).toInt(),
  );
}

/// MyScript iink ile el yazısından tanınan tek bir matematik ifadesi.
/// [latex] tanınan ifadenin LaTeX gösterimidir; [plainResult] kullanıcı
/// "Sonucu Göster"e bastığında hesaplanan sayısal sonuçtur (bkz.
/// math_expression_solver.dart) — ifade sembolikse (çözülemiyorsa) null
/// kalır ve UI sadece tanımayı gösterir.
class MathBlockData {
  String id;
  double x;
  double y;
  double width;
  double height;
  int colorValue;
  String latex;
  String? plainResult;
  DateTime createdAt;

  MathBlockData({
    required this.id,
    required this.x,
    required this.y,
    this.width = 260.0,
    this.height = 80.0,
    this.colorValue = 0xFF000000,
    required this.latex,
    this.plainResult,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'colorValue': colorValue,
    'latex': latex,
    'plainResult': plainResult,
    'createdAt': createdAt.toIso8601String(),
  };

  factory MathBlockData.fromJson(Map<String, dynamic> json) => MathBlockData(
    id: json['id'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num?)?.toDouble() ?? 260.0,
    height: (json['height'] as num?)?.toDouble() ?? 80.0,
    colorValue: json['colorValue'] ?? 0xFF000000,
    latex: json['latex'] ?? '',
    plainResult: json['plainResult'],
    createdAt: json['createdAt'] != null
        ? DateTime.parse(json['createdAt'])
        : DateTime.now(),
  );
}

/// "/" blok menüsünden eklenen yatay ayırıcı çizgi. Metin/checklist ile aynı
/// "akış bloğu" modelindedir (bkz. CanvasWidget._kPageContentLeft/
/// _kTextBoxWidth): yalnızca [y] anlamlıdır, x/genişlik sabittir ve
/// düzenlenecek bir içeriği yoktur.
class DividerData {
  String id;
  double y;
  int colorValue;

  DividerData({
    required this.id,
    required this.y,
    this.colorValue = 0xFF000000,
  });

  Map<String, dynamic> toJson() => {'id': id, 'y': y, 'colorValue': colorValue};

  factory DividerData.fromJson(Map<String, dynamic> json) => DividerData(
    id: json['id'],
    y: (json['y'] as num).toDouble(),
    colorValue: json['colorValue'] ?? 0xFF000000,
  );
}

/// "/" blok menüsünden eklenen katlanır liste: bir başlık satırı ve
/// genişletilince görünen bir gövde metni. Notion'daki gibi rastgele iç içe
/// bloklar DEĞİL — inkflow'da henüz blok içinde blok kavramı olmadığından,
/// tek başlık + tek gövde ile sınırlı bilinçli bir uyarlama (bkz. plan
/// dosyası, "Explicitly out of scope").
class ToggleData {
  String id;
  double x;
  double y;
  double width;
  int colorValue;
  String title;
  String body;
  bool isExpanded;

  static const double defaultWidth = 740.0;

  ToggleData({
    required this.id,
    required this.x,
    required this.y,
    this.width = defaultWidth,
    this.colorValue = 0xFF000000,
    this.title = '',
    this.body = '',
    this.isExpanded = true,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'colorValue': colorValue,
    'title': title,
    'body': body,
    'isExpanded': isExpanded,
  };

  factory ToggleData.fromJson(Map<String, dynamic> json) => ToggleData(
    id: json['id'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num?)?.toDouble() ?? defaultWidth,
    colorValue: json['colorValue'] ?? 0xFF000000,
    title: json['title'] ?? '',
    body: json['body'] ?? '',
    isExpanded: json['isExpanded'] ?? true,
  );
}

/// "/" blok menüsünden eklenen basit tablo: düz metin hücrelerden oluşan bir
/// ızgara (bkz. plan dosyası — hücre biçimlendirme/birleştirme/sütun
/// yeniden boyutlandırma kapsam dışı). [rows] her biri aynı uzunlukta
/// olması beklenen satır listesidir ([rows[r][c]] = r. satır, c. sütun).
class TableData {
  String id;
  double x;
  double y;
  double width;
  int colorValue;
  List<List<String>> rows;

  static const double defaultWidth = 740.0;

  TableData({
    required this.id,
    required this.x,
    required this.y,
    this.width = defaultWidth,
    this.colorValue = 0xFF000000,
    List<List<String>>? rows,
  }) : rows =
           rows ??
           [
             ['', ''],
             ['', ''],
           ];

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'colorValue': colorValue,
    'rows': rows,
  };

  factory TableData.fromJson(Map<String, dynamic> json) => TableData(
    id: json['id'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num?)?.toDouble() ?? defaultWidth,
    colorValue: json['colorValue'] ?? 0xFF000000,
    rows:
        (json['rows'] as List<dynamic>?)
            ?.map(
              (row) => (row as List<dynamic>).map((c) => c.toString()).toList(),
            )
            .toList() ??
        [
          ['', ''],
          ['', ''],
        ],
  );
}

/// "/" blok menüsünden eklenen kod bloğu: tek stilli (vurgusuz) sabit
/// genişlikli yazı tipiyle gösterilen düz metin (bkz. plan dosyası — söz
/// dizimi vurgulama kapsam dışı, yeni bağımlılık eklenmedi).
class CodeBlockData {
  String id;
  double x;
  double y;
  double width;
  int colorValue;
  String code;
  String? language;

  static const double defaultWidth = 740.0;

  CodeBlockData({
    required this.id,
    required this.x,
    required this.y,
    this.width = defaultWidth,
    this.colorValue = 0xFF000000,
    this.code = '',
    this.language,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'colorValue': colorValue,
    'code': code,
    'language': language,
  };

  factory CodeBlockData.fromJson(Map<String, dynamic> json) => CodeBlockData(
    id: json['id'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num?)?.toDouble() ?? defaultWidth,
    colorValue: json['colorValue'] ?? 0xFF000000,
    code: json['code'] ?? '',
    language: json['language'],
  );
}

/// "/" blok menüsünden eklenen yer işareti: bir URL'ye işaret eden, kenarlıklı
/// bir kart olarak gösterilir (bkz. plan dosyası — zengin önizleme/og-meta
/// kapsam dışı, yalnızca ham URL + "Aç" eylemi).
class BookmarkData {
  String id;
  double x;
  double y;
  double width;
  int colorValue;
  String url;

  // Notion tarzı zengin önizleme alanları — URL'den otomatik çekilen
  // og:title/og:description/og:image + favicon (bkz. LinkPreviewService).
  // [metadataFetched], bir çekim denemesinin yapılıp yapılmadığını işaretler
  // (başarısız/boş sonuçta bile true olur) ki aynı URL için sonsuz yeniden
  // deneme yapılmasın.
  String title;
  String description;
  String imageUrl;
  String faviconUrl;
  bool metadataFetched;

  static const double defaultWidth = 740.0;

  BookmarkData({
    required this.id,
    required this.x,
    required this.y,
    this.width = defaultWidth,
    this.colorValue = 0xFF000000,
    this.url = '',
    this.title = '',
    this.description = '',
    this.imageUrl = '',
    this.faviconUrl = '',
    this.metadataFetched = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'colorValue': colorValue,
    'url': url,
    'title': title,
    'description': description,
    'imageUrl': imageUrl,
    'faviconUrl': faviconUrl,
    'metadataFetched': metadataFetched,
  };

  factory BookmarkData.fromJson(Map<String, dynamic> json) => BookmarkData(
    id: json['id'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num?)?.toDouble() ?? defaultWidth,
    colorValue: json['colorValue'] ?? 0xFF000000,
    url: json['url'] ?? '',
    title: json['title'] ?? '',
    description: json['description'] ?? '',
    imageUrl: json['imageUrl'] ?? '',
    faviconUrl: json['faviconUrl'] ?? '',
    metadataFetched: json['metadataFetched'] ?? false,
  );
}

/// "/" blok menüsünden eklenen gömülü içerik. v1'de BookmarkData ile aynı
/// şekle sahiptir (bkz. plan dosyası — gerçek canlı iframe/webview için yeni
/// bir bağımlılık gerekir, bilinçli olarak eklenmedi); ayrı bir sınıf/liste
/// olarak tutulur ki ileride gerçek bir canlı önizlemeye genişletilebilsin.
class EmbedData {
  String id;
  double x;
  double y;
  double width;
  int colorValue;
  String url;

  static const double defaultWidth = 740.0;

  EmbedData({
    required this.id,
    required this.x,
    required this.y,
    this.width = defaultWidth,
    this.colorValue = 0xFF000000,
    this.url = '',
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'colorValue': colorValue,
    'url': url,
  };

  factory EmbedData.fromJson(Map<String, dynamic> json) => EmbedData(
    id: json['id'],
    x: (json['x'] as num).toDouble(),
    y: (json['y'] as num).toDouble(),
    width: (json['width'] as num?)?.toDouble() ?? defaultWidth,
    colorValue: json['colorValue'] ?? 0xFF000000,
    url: json['url'] ?? '',
  );
}

/// "/" blok menüsünden eklenen dosya eki. [path], image/audio ile aynı
/// yöntemle (file_picker + copyFileToAppStorage) uygulama deposuna
/// kopyalanmış yerel bir dosya yoludur — bkz. InknoteManager.assetNamesOfNote
/// / assetNamesFromJson / _remapAssetPaths: bu alan senkron/cihazlar-arası
/// taşıma için oralara da eklenmelidir.
class FileAttachmentData {
  String id;
  double x;
  double y;
  double width;
  int colorValue;
  String path;
  String fileName;

  static const double defaultWidth = 740.0;

  FileAttachmentData({
    required this.id,
    required this.x,
    required this.y,
    this.width = defaultWidth,
    this.colorValue = 0xFF000000,
    required this.path,
    required this.fileName,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'colorValue': colorValue,
    'path': path,
    'fileName': fileName,
  };

  factory FileAttachmentData.fromJson(Map<String, dynamic> json) =>
      FileAttachmentData(
        id: json['id'],
        x: (json['x'] as num).toDouble(),
        y: (json['y'] as num).toDouble(),
        width: (json['width'] as num?)?.toDouble() ?? defaultWidth,
        colorValue: json['colorValue'] ?? 0xFF000000,
        path: json['path'],
        fileName: json['fileName'] ?? '',
      );
}
