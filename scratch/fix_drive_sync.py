import re

def process_file():
    with open('lib/services/drive_sync_service.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    retry_helper = """  Future<T> _withRetry<T>(Future<T> Function() action, {int maxRetries = 3}) async {
    int attempts = 0;
    while (attempts < maxRetries) {
      try {
        return await action();
      } catch (e) {
        attempts++;
        if (attempts >= maxRetries) {
          rethrow;
        }
        await Future.delayed(Duration(seconds: 1 << attempts));
      }
    }
    throw Exception('Max retries reached');
  }

  Future<void> _uploadFile(File file, String? existingFileId) async {
    await _withRetry(() async {
      final fileName = p.basename(file.path);
      final media = drive.Media(file.openRead(), file.lengthSync());

      if (existingFileId != null) {
        await _driveApi!.files.update(drive.File(), existingFileId, uploadMedia: media);
      } else {
        final driveFile = drive.File()
          ..name = fileName
          ..parents = [_appFolderId!];
        await _driveApi!.files.create(driveFile, uploadMedia: media);
      }
    });
  }

  Future<void> _downloadFile(String fileId, String fileName, String downloadDir) async {
    await _withRetry(() async {
      final drive.Media media = await _driveApi!.files.get(fileId, downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
      
      final saveFile = File(p.join(downloadDir, fileName));
      final sink = saveFile.openWrite();
      await media.stream.pipe(sink);
      await sink.close();
    });
  }"""

    # We want to replace _uploadFile and _downloadFile with the retry versions
    pattern = re.compile(r'  Future<void> _uploadFile\(File file, String\? existingFileId\).*?_downloadFile.*?\}', re.DOTALL)
    
    match = pattern.search(content)
    if match:
        # Before we replace, make sure it matches correctly
        content = content[:match.start()] + retry_helper + content[match.end()-1:]
        with open('lib/services/drive_sync_service.dart', 'w', encoding='utf-8') as f:
            f.write(content)
        print("Success")
    else:
        print("Could not find pattern")

if __name__ == '__main__':
    process_file()
