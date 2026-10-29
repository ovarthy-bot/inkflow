import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../data/models/inknote_model.dart';

class InknoteManager {
  static const String _dataFileName = 'data.json';
  static const String _assetsFolderName = 'assets';

  /// Resim / PDF dosyalarının tutulduğu yerel klasör adı (bkz. file_storage_helper.dart).
  static const String noteAssetsDirName = 'note_assets';

  static String? _assetsDirCache;

  /// `<Belgeler>/note_assets` klasörünün yolu.
  static Future<String> assetsDirPath() async {
    final cached = _assetsDirCache;
    if (cached != null) return cached;
    final appDir = await getApplicationDocumentsDirectory();
    final path = p.join(appDir.path, noteAssetsDirName);
    _assetsDirCache = path;
    return path;
  }

  /// Verilen yol uygulamanın `note_assets` klasöründeki bir dosyaya işaret
  /// ediyorsa dosya adını döndürür (Windows / Android yol biçimlerinden
  /// bağımsız). Aksi halde null.
  ///
  /// Not dosyasında resim/PDF yolları cihaza özgü mutlak yollar olarak
  /// saklandığı için, başka bir cihazdan gelen yol bu sayede yerel klasöre
  /// eşlenebilir.
  static String? assetNameOfPath(String? path) {
    if (path == null || path.isEmpty) return null;
    final norm = path.replaceAll('\\', '/');
    const marker = '/$noteAssetsDirName/';
    final idx = norm.lastIndexOf(marker);
    if (idx < 0) return null;
    final name = norm.substring(idx + marker.length);
    if (name.isEmpty || name.contains('/')) return null;
    return name;
  }

  /// Bir notun başvurduğu (senkronize edilebilir) asset dosya adları.
  static Set<String> assetNamesOfNote(InknoteModel note) {
    final names = <String>{};
    void add(String? path) {
      final name = assetNameOfPath(path);
      if (name != null) names.add(name);
    }

    add(note.pdfPath);
    add(note.imagePath);
    for (final img in note.images) {
      add(img.path);
    }
    for (final audio in note.audioNotes) {
      add(audio.path);
    }
    for (final file in note.fileAttachments) {
      add(file.path);
    }
    return names;
  }

  /// data.json içeriğinden asset adlarını çıkarır.
  static Set<String> assetNamesFromJson(Map<String, dynamic> json) {
    final names = <String>{};
    void add(dynamic value) {
      if (value is String) {
        final name = assetNameOfPath(value);
        if (name != null) names.add(name);
      }
    }

    add(json['pdfPath']);
    add(json['imagePath']);
    final images = json['images'];
    if (images is List) {
      for (final item in images) {
        if (item is Map) add(item['path']);
      }
    }
    final audioNotes = json['audioNotes'];
    if (audioNotes is List) {
      for (final item in audioNotes) {
        if (item is Map) add(item['path']);
      }
    }
    final fileAttachments = json['fileAttachments'];
    if (fileAttachments is List) {
      for (final item in fileAttachments) {
        if (item is Map) add(item['path']);
      }
    }
    return names;
  }

  static void _remapAssetPaths(Map<String, dynamic> json, String assetsDir) {
    dynamic remap(dynamic value) {
      if (value is! String) return value;
      final name = assetNameOfPath(value);
      return name == null ? value : p.join(assetsDir, name);
    }

    if (json.containsKey('pdfPath')) json['pdfPath'] = remap(json['pdfPath']);
    if (json.containsKey('imagePath')) {
      json['imagePath'] = remap(json['imagePath']);
    }
    final images = json['images'];
    if (images is List) {
      for (final item in images) {
        if (item is Map && item.containsKey('path')) {
          item['path'] = remap(item['path']);
        }
      }
    }
    final audioNotes = json['audioNotes'];
    if (audioNotes is List) {
      for (final item in audioNotes) {
        if (item is Map && item.containsKey('path')) {
          item['path'] = remap(item['path']);
        }
      }
    }
    final fileAttachments = json['fileAttachments'];
    if (fileAttachments is List) {
      for (final item in fileAttachments) {
        if (item is Map && item.containsKey('path')) {
          item['path'] = remap(item['path']);
        }
      }
    }
  }

  // Runs the heavy encoding in a background isolate
  static List<int>? _encodeZipArchive(Map<String, dynamic> params) {
    final archive = Archive();
    final noteJsonMap = params['noteJson'] as Map<String, dynamic>;
    final assetsBytes = params['assetsBytes'] as Map<String, List<int>>?;

    final dataJson = jsonEncode(noteJsonMap);
    final dataBytes = utf8.encode(dataJson);
    archive.addFile(ArchiveFile(_dataFileName, dataBytes.length, dataBytes));

    if (assetsBytes != null) {
      for (final entry in assetsBytes.entries) {
        final pathInZip = '$_assetsFolderName/${entry.key}';
        archive.addFile(ArchiveFile(pathInZip, entry.value.length, entry.value));
      }
    }

    return ZipEncoder().encode(archive);
  }

  /// Packs an InknoteModel into a .inknote file (ZIP archive) using a background isolate
  static Future<File> packInknote(
    InknoteModel note, {
    Map<String, File>? assets,
  }) async {
    // Read files on main thread
    Map<String, List<int>>? assetsBytes;
    if (assets != null) {
      assetsBytes = {};
      for (final entry in assets.entries) {
        if (await entry.value.exists()) {
          assetsBytes[entry.key] = await entry.value.readAsBytes();
        }
      }
    }

    final noteJson = note.toJson();

    // Offload JSON encoding and Zipping to isolate
    final zipBytes = await compute(_encodeZipArchive, {
      'noteJson': noteJson,
      'assetsBytes': assetsBytes,
    });

    if (zipBytes == null) {
      throw Exception('Failed to encode inknote archive.');
    }

    // Save to local directory
    final appDir = await getApplicationDocumentsDirectory();
    final inknoteDir = Directory(p.join(appDir.path, 'inknotes'));
    if (!await inknoteDir.exists()) {
      await inknoteDir.create(recursive: true);
    }

    final outFile = File(p.join(inknoteDir.path, '${note.id}.inknote'));

    // Atomik yazma: önce geçici dosyaya yaz, sonra yeniden adlandır. Böylece
    // senkronizasyon / liste okuması yarım yazılmış bir dosya görmez.
    final tmpFile = File('${outFile.path}.tmp');
    await tmpFile.writeAsBytes(zipBytes, flush: true);
    try {
      await tmpFile.rename(outFile.path);
    } catch (_) {
      // Bazı durumlarda (ör. hedef dosya kısa süreliğine kilitliyse) doğrudan yaz.
      await outFile.writeAsBytes(zipBytes, flush: true);
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
    }
    return outFile;
  }

  // Runs the heavy decoding in a background isolate
  static Map<String, dynamic>? _decodeZipArchive(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    for (final file in archive) {
      if (file.isFile && file.name == _dataFileName) {
        final dataStr = utf8.decode(file.content as List<int>);
        return jsonDecode(dataStr) as Map<String, dynamic>;
      }
    }
    return null;
  }

  /// Unpacks a .inknote file into an InknoteModel using a background isolate
  static Future<InknoteModel> unpackInknote(File inknoteFile) async {
    if (!await inknoteFile.exists()) {
      throw Exception('Inknote file does not exist.');
    }

    final bytes = await inknoteFile.readAsBytes();

    // Offload Zip decoding and JSON decoding to isolate
    final jsonMap = await compute(_decodeZipArchive, bytes);

    if (jsonMap == null) {
      throw Exception('Invalid inknote format: data.json missing.');
    }

    // Başka cihazda (Windows <-> Android) kaydedilmiş mutlak resim/PDF
    // yollarını bu cihazın note_assets klasörüne eşle.
    _remapAssetPaths(jsonMap, await assetsDirPath());

    return InknoteModel.fromJson(jsonMap);
  }

  /// Bir .inknote dosyasının başvurduğu asset dosya adlarını döndürür.
  /// Dosya geçerli bir arşiv değilse hata fırlatır (indirilen dosyanın
  /// doğrulanması için de kullanılır).
  static Future<Set<String>> readAssetNames(File inknoteFile) async {
    final bytes = await inknoteFile.readAsBytes();
    final jsonMap = await compute(_decodeZipArchive, bytes);
    if (jsonMap == null) {
      throw Exception('Invalid inknote format: data.json missing.');
    }
    return assetNamesFromJson(jsonMap);
  }
}
