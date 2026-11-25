import 'dart:async';
import 'dart:io';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../drive_sync_service.dart';

class DriveOcrCacheRepository {
  static const String _hashKey = 'inkflowPdfHash';
  static const String _schemaKey = 'inkflowOcrSchema';
  static const String _pageCountKey = 'inkflowPageCount';
  static const String _sourceKey = 'inkflowOcrSource';
  static const int _schemaVersion = 1;

  final DriveSyncService driveSyncService;

  const DriveOcrCacheRepository(this.driveSyncService);

  Future<bool> get isAvailable async {
    return driveSyncService.isSignedIn && driveSyncService.driveApi != null;
  }

  Future<File?> findAndDownload(
    String pdfHash, {
    int? expectedPageCount,
  }) async {
    final api = driveSyncService.driveApi;
    if (api == null) return null;

    try {
      final list = await _withRetry(
        () => api.files.list(
          q: "appProperties has { key='$_hashKey' and value='$pdfHash' } and trashed=false",
          spaces: 'appDataFolder',
          pageSize: 10,
          $fields: 'files(id,name,mimeType,appProperties,modifiedTime)',
        ),
      );

      final remote = (list.files == null || list.files!.isEmpty)
          ? null
          : list.files!.first;
      if (remote?.id == null) return null;

      final properties = remote!.appProperties;
      if (properties == null ||
          properties[_schemaKey] != _schemaVersion.toString()) {
        return null;
      }
      if (expectedPageCount != null &&
          properties[_pageCountKey] != null &&
          int.tryParse(properties[_pageCountKey]!) != expectedPageCount) {
        return null;
      }

      final media = await _withRetry(
        () => api.files.get(
          remote.id!,
          downloadOptions: drive.DownloadOptions.fullMedia,
        ),
      );

      if (media is! drive.Media) return null;

      final temp = await getTemporaryDirectory();
      final target = File(
        p.join(
          temp.path,
          'inkflow_drive_ocr_${pdfHash}_${DateTime.now().microsecondsSinceEpoch}.jsonl',
        ),
      );

      final sink = target.openWrite();
      try {
        await media.stream.timeout(const Duration(seconds: 30)).pipe(sink);
      } finally {
        await sink.close();
      }
      return target;
    } catch (_) {
      // Drive cache yardımcı bir katmandır; ağ/auth problemi lokal OCR'ı
      // engellememelidir.
      return null;
    }
  }

  /// [pdfHash] içerik hash'ine sahip Drive OCR önbelleği kaydını
  /// (appDataFolder) siler. Not kalıcı silindiğinde çağrılır; aksi halde
  /// önbellek Drive'da öksüz olarak kalır. Ağ/auth hatası not silme
  /// işlemini engellemez — bu yardımcı katman best-effort çalışır.
  Future<void> delete(String pdfHash) async {
    final api = driveSyncService.driveApi;
    if (api == null) return;

    try {
      final list = await _withRetry(
        () => api.files.list(
          q: "appProperties has { key='$_hashKey' and value='$pdfHash' } and trashed=false",
          spaces: 'appDataFolder',
          pageSize: 10,
          $fields: 'files(id)',
        ),
      );

      final files = list.files;
      if (files == null || files.isEmpty) return;

      for (final file in files) {
        final id = file.id;
        if (id == null) continue;
        await _withRetry(() => api.files.delete(id));
      }
    } catch (_) {
      // Drive cache yardımcı bir katmandır; silme sırasında ağ/auth
      // problemi olsa da not silme işlemi engellenmemeli.
    }
  }

  Future<void> upload({
    required String pdfHash,
    required File jsonlFile,
    required int pageCount,
    required String source,
  }) async {
    final api = driveSyncService.driveApi;
    if (api == null) return;

    try {
      final query =
          "appProperties has { key='$_hashKey' and value='$pdfHash' } and trashed=false";
      final existing = await _withRetry(
        () => api.files.list(
          q: query,
          spaces: 'appDataFolder',
          pageSize: 10,
          $fields: 'files(id,name)',
        ),
      );

      final media = drive.Media(
        jsonlFile.openRead(),
        await jsonlFile.length(),
        contentType: 'application/json',
      );

      final metadata = drive.File()
        ..name = 'inkflow_ocr_$pdfHash.jsonl'
        ..mimeType = 'application/json'
        ..parents = ['appDataFolder']
        ..appProperties = <String, String>{
          _hashKey: pdfHash,
          _schemaKey: _schemaVersion.toString(),
          _pageCountKey: pageCount.toString(),
          _sourceKey: source,
        };

      final current = (existing.files == null || existing.files!.isEmpty)
          ? null
          : existing.files!.first;
      if (current?.id != null) {
        await _withRetry(
          () => api.files.update(
            metadata,
            current!.id!,
            uploadMedia: media,
            $fields: 'id,name,appProperties',
          ),
        );
      } else {
        await _withRetry(
          () => api.files.create(
            metadata,
            uploadMedia: media,
            $fields: 'id,name,appProperties',
          ),
        );
      }
    } catch (_) {
      // Background cache yazımı asla ana import/OCR işini başarısız kılmaz.
    }
  }

  Future<T> _withRetry<T>(
    Future<T> Function() action, {
    int maxRetries = 3,
  }) async {
    Object? lastError;
    StackTrace? lastStack;

    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        return await action().timeout(const Duration(seconds: 60));
      } catch (e, st) {
        lastError = e;
        lastStack = st;
        if (attempt == maxRetries) break;
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      }
    }

    Error.throwWithStackTrace(
      lastError ?? StateError('Drive retry hatası'),
      lastStack ?? StackTrace.current,
    );
  }
}
