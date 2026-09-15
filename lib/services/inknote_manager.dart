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
  static Future<File> packInknote(InknoteModel note, {Map<String, File>? assets}) async {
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
    await outFile.writeAsBytes(zipBytes);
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

    return InknoteModel.fromJson(jsonMap);
  }
}
