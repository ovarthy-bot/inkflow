import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Copies an external file (e.g. from picker cache) to app's persistent storage
Future<String> copyFileToAppStorage(String sourcePath, String noteId) async {
  try {
    final appDir = await getApplicationDocumentsDirectory();
    final assetsDir = Directory(p.join(appDir.path, 'note_assets'));
    if (!await assetsDir.exists()) {
      await assetsDir.create(recursive: true);
    }
    final ext = p.extension(sourcePath);
    final targetName = '${noteId}_${DateTime.now().millisecondsSinceEpoch}$ext';
    final targetFile = File(p.join(assetsDir.path, targetName));
    await File(sourcePath).copy(targetFile.path);
    return targetFile.path;
  } catch (e) {
    // If copying fails for any reason, return the original path
    return sourcePath;
  }
}
