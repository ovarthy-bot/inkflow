import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkflow/data/models/note_tag.dart';
import 'package:inkflow/services/drive_sync_service.dart';

// Bu test, etiket kayıtlarının (tags.json) cihazlar arasında gerçekten
// eşitlendiğini doğrular. Google Drive yerine, kullanılan REST uçlarını taklit
// eden sahte bir sunucu (MockClient) ve iki ayrı DriveSyncService örneği
// (iki cihaz) kullanılır. Her cihazın belge klasörü ayrıdır.

/// Drive REST API'sinin bu uygulamanın kullandığı kısmını taklit eder.
class FakeDrive {
  final Map<String, _FakeFile> _files = {};
  final List<_FakeChange> _changes = [];
  int _idCounter = 0;
  int _clock = 0;

  /// Çoklu bölümlü (multipart) yükleme sayısı: gereksiz yüklemeler (döngü)
  /// olup olmadığını kontrol etmek için.
  int uploads = 0;

  late final http.Client client = MockClient(_handle);
  late final drive.DriveApi api = drive.DriveApi(client);

  Future<http.Response> _handle(http.Request request) async {
    final url = request.url;
    final path = url.path;
    final method = request.method;
    final q = url.queryParameters;

    if (method == 'GET' && path == '/drive/v3/changes/startPageToken') {
      return _json({'startPageToken': _changes.length.toString()});
    }
    if (method == 'GET' && path == '/drive/v3/changes') {
      final start = int.parse(q['pageToken'] ?? '0');
      return _json({
        'changes': [for (final c in _changes.skip(start)) c.toJson()],
        'newStartPageToken': _changes.length.toString(),
      });
    }
    if (method == 'GET' && path == '/drive/v3/files') {
      final query = q['q'] ?? '';
      return _json({
        'files': [
          for (final f in _files.values)
            if (_matches(f, query)) f.toJson(),
        ],
      });
    }

    final fileMatch = RegExp(r'^/drive/v3/files/([^/]+)$').firstMatch(path);
    if (fileMatch != null) {
      final file = _files[fileMatch.group(1)!];
      if (file == null) return http.Response('not found', 404);
      if (method == 'GET' && q['alt'] == 'media') {
        return http.Response.bytes(
          file.bytes,
          200,
          headers: {'content-type': 'application/octet-stream'},
        );
      }
      if (method == 'DELETE') {
        _files.remove(file.id);
        _changes.add(_FakeChange.removed(file.id));
        return http.Response('', 204);
      }
    }

    final uploadMatch = RegExp(
      r'^/upload/drive/v3/files(?:/([^/]+))?$',
    ).firstMatch(path);
    final uploadType = q['uploadType'];
    if (uploadMatch != null && (uploadType == 'multipart' || uploadType == 'media')) {
      uploads++;
      final part = uploadType == 'multipart'
          ? _parseMultipart(request)
          : _Multipart(const {}, request.bodyBytes);
      if (method == 'POST') {
        final id = 'f${++_idCounter}';
        final file = _FakeFile(
          id: id,
          name: part.metadata['name'] as String,
          parent: (part.metadata['parents'] as List).first as String,
          bytes: part.media,
          createdMs: ++_clock,
        );
        _files[id] = file;
        _changes.add(_FakeChange.upsert(file));
        return _json(file.toJson());
      }
      if (method == 'PATCH') {
        final file = _files[uploadMatch.group(1)!];
        if (file == null) return http.Response('not found', 404);
        file.bytes = part.media;
        file.modifiedMs = ++_clock;
        _changes.add(_FakeChange.upsert(file));
        return _json(file.toJson());
      }
    }

    return http.Response('Desteklenmeyen istek: $method $path', 500);
  }

  bool _matches(_FakeFile file, String query) {
    final name = RegExp(r"name='((?:[^'\\]|\\.)*)'").firstMatch(query);
    if (name != null && file.name != name.group(1)!.replaceAll(r"\'", "'")) {
      return false;
    }
    final parent = RegExp(r"'([^']+)' in parents").firstMatch(query);
    if (parent != null && file.parent != parent.group(1)) return false;
    return true;
  }

  _Multipart _parseMultipart(http.Request request) {
    final contentType = request.headers['content-type'] ?? '';
    final boundary = RegExp(
      'boundary=(.+)',
    ).firstMatch(contentType)!.group(1)!.replaceAll('"', '');
    // latin1: ikili veriyi (medya) bayt kaybetmeden metne çevirir.
    final body = latin1.decode(request.bodyBytes);
    final sections = body
        .split('--$boundary')
        .where((s) => s.trim().isNotEmpty && s.trim() != '--')
        .toList();

    Map<String, dynamic>? metadata;
    List<int>? media;
    for (var section in sections) {
      if (section.startsWith('\r\n')) section = section.substring(2);
      if (section.endsWith('\r\n')) {
        section = section.substring(0, section.length - 2);
      }
      final headerEnd = section.indexOf('\r\n\r\n');
      final headers = section.substring(0, headerEnd).toLowerCase();
      final content = section.substring(headerEnd + 4);
      // googleapis medya bölümünü base64 kodlayıp işaretler; Drive bunu çözer.
      final bytes = headers.contains('content-transfer-encoding: base64')
          ? base64Decode(content.replaceAll(RegExp(r'\s'), ''))
          : latin1.encode(content);
      if (metadata == null) {
        metadata = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      } else {
        media = bytes;
      }
    }
    return _Multipart(metadata ?? {}, media ?? const []);
  }

  http.Response _json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

class _Multipart {
  final Map<String, dynamic> metadata;
  final List<int> media;

  _Multipart(this.metadata, this.media);
}

class _FakeFile {
  final String id;
  final String name;
  final String parent;
  List<int> bytes;
  final DateTime createdTime;
  int modifiedMs;

  _FakeFile({
    required this.id,
    required this.name,
    required this.parent,
    required this.bytes,
    required int createdMs,
  }) : createdTime = DateTime.fromMillisecondsSinceEpoch(createdMs, isUtc: true),
       modifiedMs = createdMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'parents': [parent],
    'md5Checksum': md5.convert(bytes).toString(),
    'createdTime': createdTime.toIso8601String(),
    'trashed': false,
    'mimeType': 'application/octet-stream',
  };
}

class _FakeChange {
  final String fileId;
  final _FakeFile? file;
  final bool removed;

  _FakeChange._(this.fileId, this.file, this.removed);

  factory _FakeChange.upsert(_FakeFile file) =>
      _FakeChange._(file.id, file, false);

  factory _FakeChange.removed(String fileId) =>
      _FakeChange._(fileId, null, true);

  Map<String, dynamic> toJson() => {
    'fileId': fileId,
    'removed': removed,
    if (file != null) 'file': file!.toJson(),
  };
}

/// Bir cihaz: kendi belge klasörü, kendi yerel etiket kayıtları ve kendi
/// DriveSyncService örneği. Gerçek TagsNotifier'ın yaptığı birleştirme aynı
/// [mergeTagRecords] ile yapılır.
class Device {
  final String name;
  final String docsDir;
  final DriveSyncService sync = DriveSyncService();
  Map<String, NoteTag> records = {};

  Device(this.name, FakeDrive drive)
    : docsDir = Directory.systemTemp.createTempSync('inkflow_$name').path {
    sync.useDriveForTesting(drive.api, 'folder');
    sync.attachTagSync(readLocal: _registry, mergeRemote: _merge);
  }

  List<NoteTag> _sorted() =>
      records.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  Map<String, dynamic> _registry() => {
    'v': 1,
    'tags': [for (final t in _sorted()) t.toJson()],
  };

  Future<Map<String, dynamic>> _merge(Map<String, dynamic> remote) async {
    final incoming = [
      for (final e in (remote['tags'] as List?) ?? const [])
        NoteTag.fromJson(e as Map<String, dynamic>),
    ];
    records = mergeTagRecords(records, incoming);
    return _registry();
  }

  Set<String> get activeIds => {
    for (final t in records.values)
      if (!t.deleted) t.id,
  };

  Future<T> _run<T>(Future<T> Function() op) {
    _currentDocsDir = docsDir;
    return op();
  }

  Future<void> create(String id, String name, {required int at}) => _run(() async {
    records[id] = NoteTag(
      id: id,
      name: name,
      colorValue: 0xFF1E88E5,
      updatedAtMs: at,
    );
    await sync.markTagsDirty();
  });

  Future<void> rename(String id, String name, {required int at}) => _run(() async {
    records[id] = records[id]!.copyWith(name: name, updatedAtMs: at);
    await sync.markTagsDirty();
  });

  Future<void> delete(String id, {required int at}) => _run(() async {
    records[id] = records[id]!.copyWith(deleted: true, updatedAtMs: at);
    await sync.markTagsDirty();
  });

  Future<void> syncNow({bool full = false}) =>
      _run(() => sync.sync(full: full));
}

/// Path provider kanalına verilen belge klasörü; her cihaz işleminden önce
/// [Device._run] ile ayarlanır.
String _currentDocsDir = '';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => _currentDocsDir,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  test('bir cihazda oluşturulan etiket diğer cihaza iner ve yankı yaratmaz', () async {
    final drive = FakeDrive();
    final a = Device('a', drive);
    final b = Device('b', drive);

    await a.create('100', 'İş', at: 100);
    await a.syncNow(full: true);
    await b.syncNow(full: true);

    expect(b.activeIds, {'100'});
    expect(b.records['100']!.name, 'İş');

    // Kendi yüklemesinin yankısı geldiğinde yeniden yükleme olmamalı.
    final uploadsBefore = drive.uploads;
    await a.syncNow();
    await b.syncNow();
    await a.syncNow();
    expect(drive.uploads, uploadsBefore);
  });

  test('yeniden adlandırma ve silme (tombstone) diğer cihaza yayılır', () async {
    final drive = FakeDrive();
    final a = Device('a', drive);
    final b = Device('b', drive);

    await a.create('100', 'İş', at: 100);
    await a.syncNow(full: true);
    await b.syncNow(full: true);

    await b.rename('100', 'Ev', at: 200);
    await b.syncNow();
    await a.syncNow();
    expect(a.records['100']!.name, 'Ev');

    await a.delete('100', at: 300);
    await a.syncNow();
    await b.syncNow();
    expect(b.records['100']!.deleted, isTrue);
    expect(b.activeIds, isEmpty);
  });

  test('iki cihazda aynı anda yapılan farklı oluşturmalar birleşir', () async {
    final drive = FakeDrive();
    final a = Device('a', drive);
    final b = Device('b', drive);

    await a.create('100', 'Ortak', at: 100);
    await a.syncNow(full: true);
    await b.syncNow(full: true);

    // Senkronize etmeden iki tarafta da yeni etiket.
    await a.create('200', 'A-yeni', at: 200);
    await b.create('300', 'B-yeni', at: 300);

    await a.syncNow();
    await b.syncNow();
    await a.syncNow();

    expect(a.activeIds, {'100', '200', '300'});
    expect(b.activeIds, {'100', '200', '300'});
  });

  test('eski bir silme, daha yeni kaydı geri getirmez', () async {
    final drive = FakeDrive();
    final a = Device('a', drive);
    final b = Device('b', drive);

    await a.create('100', 'İş', at: 100);
    await a.syncNow(full: true);
    await b.syncNow(full: true);

    // A siler (zaman 300); B aynı etiketi daha sonra (zaman 400) yeniden adlandırır.
    await a.delete('100', at: 300);
    await b.rename('100', 'Yeni ad', at: 400);
    await a.syncNow();
    await b.syncNow();
    await a.syncNow();

    expect(a.records['100']!.deleted, isFalse);
    expect(a.records['100']!.name, 'Yeni ad');
    expect(b.records['100']!.deleted, isFalse);
  });
}
