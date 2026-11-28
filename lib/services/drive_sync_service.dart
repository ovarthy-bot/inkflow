import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart';
import 'package:google_sign_in/google_sign_in.dart' as gsi;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/models/inknote_model.dart';
import 'inknote_manager.dart';

class GoogleAuthClient extends http.BaseClient {
  final Future<Map<String, String>> Function() _headersProvider;
  final http.Client _client = http.Client();

  GoogleAuthClient(this._headersProvider);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final headers = await _headersProvider();
    request.headers.addAll(headers);
    return _client.send(request);
  }

  @override
  void close() {
    _client.close();
    super.close();
  }
}

/// Bir senkronizasyon turunun sonucu. Yalnızca UI'ın yeniden yüklemesi
/// gereken notları içerir.
class SyncResult {
  /// Uzaktan indirilen / güncellenen not id'leri.
  final Set<String> changed;

  /// Başka bir cihazda kalıcı silindiği için yerelden kaldırılan not id'leri.
  final Set<String> removed;

  /// Drive'a gönderilen not sayısı.
  final int pushed;

  const SyncResult({
    this.changed = const <String>{},
    this.removed = const <String>{},
    this.pushed = 0,
  });

  bool get hasRemoteChanges => changed.isNotEmpty || removed.isNotEmpty;
}

/// Kalıcı silinecek bir not ve Drive'dan da kaldırılacak asset dosyaları.
class NoteDeletion {
  final String noteId;
  final List<String> assetNames;

  const NoteDeletion(this.noteId, [this.assetNames = const <String>[]]);
}

/// Yerel senkronizasyon durumu (drive_sync_metadata.json).
class _SyncMeta {
  /// Drive Changes API başlangıç belirteci.
  String? changeToken;

  /// noteId -> Drive dosya id'si
  Map<String, String> noteFileIds = {};

  /// noteId -> son başarılı senkronizasyondaki içerik MD5'i
  Map<String, String> noteMd5 = {};

  /// asset dosya adı -> Drive dosya id'si
  Map<String, String> assetFileIds = {};

  /// Drive'a gönderilmesi gereken (yerelde değişmiş) notlar.
  Set<String> dirty = {};

  /// Drive'daki etiket dosyasının (tags.json) id'si ve son eşitlenen MD5'i.
  String? tagsFileId;
  String? tagsMd5;

  /// Etiketler yerelde değişti ve Drive'a gönderilmesi gerekiyor.
  bool tagsDirty = false;

  /// Drive'daki klasör dosyasının (folders.json) id'si ve son eşitlenen MD5'i.
  String? foldersFileId;
  String? foldersMd5;

  /// Klasörler yerelde değişti ve Drive'a gönderilmesi gerekiyor.
  bool foldersDirty = false;

  /// Drive'dan silinmesi gereken notlar (noteId -> asset adları).
  Map<String, List<String>> pendingDeletions = {};

  /// Eski (v1) biçimden okunan, daha önce eşitlenmiş not id'leri.
  Set<String> legacySynced = {};

  Map<String, dynamic> toJson() => {
    'v': 2,
    'changeToken': changeToken,
    'noteFileIds': noteFileIds,
    'noteMd5': noteMd5,
    'assetFileIds': assetFileIds,
    'dirty': dirty.toList(),
    'pendingDeletions': pendingDeletions,
    'tagsFileId': tagsFileId,
    'tagsMd5': tagsMd5,
    'tagsDirty': tagsDirty,
    'foldersFileId': foldersFileId,
    'foldersMd5': foldersMd5,
    'foldersDirty': foldersDirty,
  };

  static _SyncMeta fromJson(Map<String, dynamic> json) {
    final meta = _SyncMeta();
    if (json['v'] == 2) {
      meta.changeToken = json['changeToken'] as String?;
      meta.noteFileIds = Map<String, String>.from(
        (json['noteFileIds'] as Map?) ?? const {},
      );
      meta.noteMd5 = Map<String, String>.from(
        (json['noteMd5'] as Map?) ?? const {},
      );
      meta.assetFileIds = Map<String, String>.from(
        (json['assetFileIds'] as Map?) ?? const {},
      );
      meta.dirty = Set<String>.from((json['dirty'] as List?) ?? const []);
      final pending = json['pendingDeletions'];
      if (pending is Map) {
        pending.forEach((key, value) {
          meta.pendingDeletions[key as String] = List<String>.from(
            (value as List?) ?? const [],
          );
        });
      }
      meta.tagsFileId = json['tagsFileId'] as String?;
      meta.tagsMd5 = json['tagsMd5'] as String?;
      meta.tagsDirty = (json['tagsDirty'] as bool?) ?? false;
      meta.foldersFileId = json['foldersFileId'] as String?;
      meta.foldersMd5 = json['foldersMd5'] as String?;
      meta.foldersDirty = (json['foldersDirty'] as bool?) ?? false;
    } else {
      // v1: { syncedFiles: ["123.inknote"], pendingDeletions: ["123"] }
      final synced = (json['syncedFiles'] as List?) ?? const [];
      for (final name in synced) {
        final s = name as String;
        meta.legacySynced.add(
          s.endsWith('.inknote') ? s.substring(0, s.length - 8) : s,
        );
      }
      final pending = json['pendingDeletions'];
      if (pending is List) {
        for (final id in pending) {
          meta.pendingDeletions[id as String] = <String>[];
        }
      }
    }
    return meta;
  }
}

/// Aynı anda yalnızca bir senkronizasyon işlemi çalışsın diye kuyruklar.
class _Mutex {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _tail;
    _tail = completer.future.then<void>((_) {}, onError: (_) {});
    previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }
}

/// Google Drive senkronizasyonu.
///
/// Çalışma şekli:
///  * Yerelde değişen notlar "dirty" işaretlenir ve tek tek Drive'a yüklenir.
///  * Diğer cihazlardaki değişiklikler, Drive **Changes API** ile yalnızca
///    "son sorgudan beri ne değişti" bilgisi çekilerek alınır. Bir sorgu
///    tek istektir ve değişiklik yoksa çok küçük bir yanıt döner; bu yüzden
///    birkaç saniyede bir sorgulamak API kotasını zorlamaz.
///  * Not içindeki resim / PDF dosyaları (note_assets) ayrı Drive dosyaları
///    olarak bir kez yüklenir ve diğer cihaz not gelirken indirir.
///  * Çakışma: iki tarafta da değişiklik varsa notun `updatedAt` değeri yeni
///    olan kazanır.
class DriveSyncService {
  static const String _folderName = 'Inkflow Notes';
  static const String _noteExt = '.inknote';
  static const String _assetPrefix = 'asset_';
  /// Etiket tanımlarının (TagsNotifier) tek dosyada tutulduğu Drive dosyası.
  static const String _tagsFileName = 'tags.json';
  /// Klasör tanımlarının (FoldersNotifier) tek dosyada tutulduğu Drive dosyası.
  static const String _foldersFileName = 'folders.json';
  /// Tam Drive kapsamı. Windows (masaüstü) ve Android farklı OAuth istemcileri
  /// kullanıyor; `drive.file` yalnızca OLUŞTURAN istemcinin dosyalarını açar. Bu
  /// yüzden her platform kendi "Inkflow Notes" klasörünü oluşturup diğerinin
  /// notlarını/etiketlerini hiç görmüyordu.
  static const List<String> _scopes = [drive.DriveApi.driveScope];

  http.Client? _httpClient;
  drive.DriveApi? _driveApi;
  String? _appFolderId;
  final gsi.GoogleSignIn _googleSignIn = gsi.GoogleSignIn(scopes: _scopes);
  gsi.GoogleSignInAccount? _androidAccount;
  String? _windowsRefreshToken;

  final _Mutex _mutex = _Mutex();
  final math.Random _rng = math.Random();

  _SyncMeta _meta = _SyncMeta();
  bool _metaLoaded = false;
  Future<void> _saveChain = Future<void>.value();

  /// markDirty çağrıları için sayaç: yükleme sırasında not tekrar değişirse
  /// "dirty" işaretinin yanlışlıkla silinmesini önler.
  final Map<String, int> _dirtyStamp = {};
  int _stampCounter = 0;

  final Set<String> _changedAcc = {};
  final Set<String> _removedAcc = {};

  /// Testlerde gerçek Google girişi olmadan Drive API'sini ve klasörü verir.
  @visibleForTesting
  void useDriveForTesting(drive.DriveApi api, String folderId) {
    _driveApi = api;
    _appFolderId = folderId;
  }

  /// Etiket senkronu köprüsü (TagsNotifier [attachTagSync] ile bağlar).
  Map<String, dynamic> Function()? _readLocalTags;
  Future<Map<String, dynamic>> Function(Map<String, dynamic> remote)?
  _mergeRemoteTags;

  /// Uzaktaki etiket dosyası değişmiş olabilir; sonraki turda okunmalı.
  bool _tagsRemoteMaybeChanged = false;

  /// Uzaktaki etiket dosyasının bildirilen MD5'i (listeleme / değişiklik akışından).
  String? _tagsRemoteMd5;

  /// Etiketlerde her yerel değişiklikte artar; yükleme sırasında yapılan
  /// değişiklikler "dirty" işaretinin yanlışlıkla silinmesini önler.
  int _tagsDirtyStamp = 0;

  /// Klasör senkronu köprüsü (FoldersNotifier [attachFolderSync] ile bağlar).
  Map<String, dynamic> Function()? _readLocalFolders;
  Future<Map<String, dynamic>> Function(Map<String, dynamic> remote)?
  _mergeRemoteFolders;

  /// Uzaktaki klasör dosyası değişmiş olabilir; sonraki turda okunmalı.
  bool _foldersRemoteMaybeChanged = false;

  /// Uzaktaki klasör dosyasının bildirilen MD5'i.
  String? _foldersRemoteMd5;

  /// Klasörlerde her yerel değişiklikte artar; yükleme sırasında yapılan
  /// değişiklikler "dirty" işaretinin yanlışlıkla silinmesini önler.
  int _foldersDirtyStamp = 0;

  bool get isSignedIn => _httpClient != null;

  /// OCR cache repository'nin Drive API'ye erişmesi için read-only getter.
  drive.DriveApi? get driveApi => _driveApi;

  drive.DriveApi get _api => _driveApi!;

  // ------------------------------------------------------------------
  // Yerel yardımcılar
  // ------------------------------------------------------------------

  Future<File> _getMetadataFile() async {
    final appDir = await getApplicationDocumentsDirectory();
    return File(p.join(appDir.path, 'drive_sync_metadata.json'));
  }

  Future<Directory> _notesDir() async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'inknotes'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _assetsDir() async {
    final dir = Directory(await InknoteManager.assetsDirPath());
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void>? _metaLoadFuture;

  /// Durum dosyası bir kez ve tek okumayla yüklenir (eşzamanlı çağrılar aynı
  /// yüklemeyi bekler; aksi halde geç biten okuma yeni değişiklikleri ezerdi).
  Future<void> _loadMeta() => _metaLoadFuture ??= _readMeta();

  Future<void> _readMeta() async {
    if (_metaLoaded) return;
    try {
      final file = await _getMetadataFile();
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString());
        if (data is Map<String, dynamic>) {
          _meta = _SyncMeta.fromJson(data);
        }
      }
    } catch (_) {
      _meta = _SyncMeta();
    }
    _metaLoaded = true;
  }

  Future<void> _saveMeta() {
    final data = jsonEncode(_meta.toJson()); // anlık görüntü
    _saveChain = _saveChain.then((_) async {
      try {
        final file = await _getMetadataFile();
        await file.writeAsString(data, flush: true);
      } catch (_) {}
    });
    return _saveChain;
  }

  Future<String> _md5Of(File file) async {
    final digest = await md5.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<void> _replaceFile(File tmp, File dest) async {
    try {
      await tmp.rename(dest.path);
    } catch (_) {
      await tmp.copy(dest.path);
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Drive sorgu (q) metni için kaçış.
  String _q(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  // ------------------------------------------------------------------
  // Kimlik doğrulama
  // ------------------------------------------------------------------

  Future<bool> get hasStoredToken async {
    if (!Platform.isWindows) {
      return await _googleSignIn.isSignedIn();
    }
    final appDir = await getApplicationDocumentsDirectory();
    final tokenFile = File(p.join(appDir.path, 'google_token.json'));
    return await tokenFile.exists();
  }

  /// Kapsam sürümü işaret dosyasında tutulur. Eski kapsamla (drive.file) alınmış
  /// oturum yeni kapsamı taşımaz; bu yüzden sürüm değiştiğinde oturum bir kez
  /// kapatılır ve kullanıcı Cloud Sync ile yeniden giriş yapar. Yerel notlar ve
  /// etiketler silinmez; meta sıfırlandığı için tam eşitleme yerel veriyi Drive
  /// klasörüne yükler.
  static const String _authScopeVersion = 'drive-full-v1';
  static const String _authScopeMarkerName = 'drive_auth_scope.txt';

  Future<void> _migrateAuthScopeIfNeeded() async {
    final appDir = await getApplicationDocumentsDirectory();
    final marker = File(p.join(appDir.path, _authScopeMarkerName));
    if (await marker.exists() &&
        (await marker.readAsString()) == _authScopeVersion) {
      return;
    }
    await signOut();
    await marker.writeAsString(_authScopeVersion);
  }

  Future<void> signIn({bool silent = false}) async {
    if (isSignedIn) return;

    await _migrateAuthScopeIfNeeded();

    if (silent && !(await hasStoredToken)) {
      // Don't pop up browser if silent and no token is saved
      return;
    }

    // Windows Local Server Flow
    if (Platform.isWindows) {
      final windowsClientId = dotenv.env['WINDOWS_CLIENT_ID'] ?? '';
      final windowsClientSecret = dotenv.env['WINDOWS_CLIENT_SECRET'] ?? '';
      if (windowsClientId.isEmpty) {
        throw Exception('WINDOWS_CLIENT_ID is missing in .env file');
      }
      if (windowsClientSecret.isEmpty) {
        throw Exception('WINDOWS_CLIENT_SECRET is missing in .env file');
      }
      _httpClient = await _doLocalServerAuthFlow(
        windowsClientId,
        windowsClientSecret,
      );
    } else {
      // Android Flow using google_sign_in
      final gsi.GoogleSignInAccount? account = silent
          ? await _googleSignIn.signInSilently()
          : await _googleSignIn.signIn();

      if (account == null) {
        if (silent) return; // Silent abort
        throw Exception('Google Sign In iptal edildi veya başarısız oldu.');
      }

      final auth = await account.authentication;
      if (auth.accessToken == null) {
        throw Exception('Access token alınamadı.');
      }

      final signedInAccount = account;
      _androidAccount = signedInAccount;
      _httpClient = GoogleAuthClient(() => signedInAccount.authHeaders);
    }

    if (_httpClient != null) {
      _driveApi = drive.DriveApi(_httpClient!);
      try {
        await _initializeFolder();
      } catch (e) {
        final errStr = e.toString().toLowerCase();
        if (errStr.contains('invalid_grant') ||
            errStr.contains('client is already closed')) {
          await signOut();
          if (!silent) {
            throw Exception('Oturum süresi dolmuş. Lütfen tekrar Cloud Sync tuşuna basarak giriş yapın.');
          }
          return;
        }
        // Klasör bulunamadıysa oturumu geçersiz say; sonraki denemede yeniden dener.
        final clientToClose = _httpClient;
        _httpClient = null;
        _driveApi = null;
        _appFolderId = null;
        try {
          clientToClose?.close();
        } catch (_) {}
        rethrow;
      }
    }
  }

  Future<void> _saveWindowsToken(AccessCredentials credentials) async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final tokenFile = File(p.join(appDir.path, 'google_token.json'));
      final refresh = credentials.refreshToken ?? _windowsRefreshToken;
      _windowsRefreshToken = refresh;
      await tokenFile.writeAsString(
        jsonEncode({
          'access_token': credentials.accessToken.data,
          'refresh_token': refresh,
          'expiry': credentials.accessToken.expiry.toIso8601String(),
        }),
      );
    } catch (_) {
      // Ignore save error
    }
  }

  Future<http.Client> _doLocalServerAuthFlow(
    String clientId,
    String clientSecret,
  ) async {
    final appDir = await getApplicationDocumentsDirectory();
    final tokenFile = File(p.join(appDir.path, 'google_token.json'));
    final authClientId = ClientId(clientId, clientSecret);

    if (await tokenFile.exists()) {
      try {
        final tokenStr = await tokenFile.readAsString();
        final tokenData = jsonDecode(tokenStr);
        final expiry = DateTime.parse(tokenData['expiry']);
        _windowsRefreshToken = tokenData['refresh_token'] as String?;
        final credentials = AccessCredentials(
          AccessToken('Bearer', tokenData['access_token'], expiry),
          tokenData['refresh_token'],
          _scopes,
        );
        final client = autoRefreshingClient(
          authClientId,
          credentials,
          http.Client(),
        );
        client.credentialUpdates.listen(_saveWindowsToken);
        return client;
      } catch (e) {
        // Token corrupted or invalid, proceed to login
      }
    }

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}';

    final authUrl = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': _scopes.join(' '),
      'access_type': 'offline',
      // Her girişte refresh_token dönmesi için gerekli; aksi halde token
      // 1 saat sonra yenilenemez ve Windows tarafı sessizce senkronu bırakır.
      'prompt': 'consent',
    });

    if (await canLaunchUrl(authUrl)) {
      await launchUrl(authUrl);
    } else {
      server.close(force: true);
      throw Exception('Tarayıcı başlatılamadı.');
    }

    final request = await server.first;
    final code = request.uri.queryParameters['code'];

    request.response
      ..statusCode = 200
      ..headers.contentType = ContentType.html
      ..write(
        '<html><body><h1>Giris basarili!</h1><p>Bu pencereyi kapatip uygulamaya donebilirsiniz.</p></body></html>',
      );
    await request.response.close();
    await server.close(force: true);

    if (code == null) {
      throw Exception('Google Auth code alınamadı.');
    }

    final tokenResponse = await http.post(
      Uri.parse('https://oauth2.googleapis.com/token'),
      body: {
        'code': code,
        'client_id': clientId,
        'client_secret': clientSecret,
        'redirect_uri': redirectUri,
        'grant_type': 'authorization_code',
      },
    );

    if (tokenResponse.statusCode != 200) {
      throw Exception('Token alınamadı: ${tokenResponse.body}');
    }

    final tokenData = jsonDecode(tokenResponse.body);
    final accessToken = tokenData['access_token'];
    _windowsRefreshToken = tokenData['refresh_token'] as String?;

    // expiry is usually 3600 seconds
    final expiry = DateTime.now().toUtc().add(
      Duration(seconds: tokenData['expires_in'] ?? 3600),
    );
    final credentials = AccessCredentials(
      AccessToken('Bearer', accessToken, expiry),
      tokenData['refresh_token'],
      _scopes,
    );

    try {
      final saveMap = {
        'access_token': accessToken,
        'refresh_token': tokenData['refresh_token'],
        'expiry': expiry.toIso8601String(),
      };
      await tokenFile.writeAsString(jsonEncode(saveMap));
    } catch (e) {
      // Ignore save error
    }

    final client = autoRefreshingClient(
      authClientId,
      credentials,
      http.Client(),
    );
    client.credentialUpdates.listen(_saveWindowsToken);
    return client;
  }

  Future<void> signOut() async {
    final clientToClose = _httpClient;
    _httpClient = null;
    _driveApi = null;
    _appFolderId = null;
    _androidAccount = null;
    _windowsRefreshToken = null;
    _meta = _SyncMeta();
    _metaLoaded = false;
    _metaLoadFuture = null;
    _dirtyStamp.clear();
    _changedAcc.clear();
    _removedAcc.clear();

    if (Platform.isWindows) {
      try {
        final appDir = await getApplicationDocumentsDirectory();
        final tokenFile = File(p.join(appDir.path, 'google_token.json'));
        if (await tokenFile.exists()) await tokenFile.delete();
      } catch (_) {}
    } else {
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
    }

    try {
      clientToClose?.close();
    } catch (_) {}

    try {
      final metaFile = await _getMetadataFile();
      if (await metaFile.exists()) await metaFile.delete();
    } catch (_) {}
  }

  Future<void> _initializeFolder() async {
    if (_driveApi == null) return;

    final query =
        "mimeType='application/vnd.google-apps.folder' and name='$_folderName' and trashed=false";
    final fileList = await _withRetry(
      () => _api.files.list(
        q: query,
        spaces: 'drive',
        orderBy: 'createdTime',
        $fields: 'files(id,name)',
      ),
    );

    if (fileList.files != null && fileList.files!.isNotEmpty) {
      // Birden fazla varsa (iki cihaz aynı anda oluşturduysa) en eskisi seçilir;
      // iki cihaz da aynı klasörü seçer.
      _appFolderId = fileList.files!.first.id;
    } else {
      final folder = drive.File()
        ..name = _folderName
        ..mimeType = 'application/vnd.google-apps.folder';

      final createdFolder = await _withRetry(
        () => _api.files.create(folder, $fields: 'id'),
      );
      _appFolderId = createdFolder.id;
    }
  }

  // ------------------------------------------------------------------
  // Hata yönetimi / yeniden deneme
  // ------------------------------------------------------------------

  bool _isTransient(Object e) {
    final str = e.toString().toLowerCase();
    if (str.contains('client is already closed') ||
        str.contains('invalid_grant')) {
      return false;
    }
    if (e is drive.DetailedApiRequestError) {
      final status = e.status ?? 0;
      if (status == 429 || status >= 500) return true;
      if (status == 403) {
        final message = (e.message ?? '').toLowerCase();
        return message.contains('rate limit');
      }
      return false;
    }
    return e is SocketException ||
        e is TimeoutException ||
        e is HandshakeException ||
        e is http.ClientException;
  }

  Future<void> _onUnauthorized() async {
    if (Platform.isWindows) return; // autoRefreshingClient yeniler
    try {
      final account = _googleSignIn.currentUser ?? _androidAccount;
      await account?.clearAuthCache();
    } catch (_) {}
  }

  /// Geçici hatalarda (429, 5xx, ağ, kota sınırı) üstel bekleme ile tekrar
  /// dener. 401'de (süresi dolmuş Android token'ı) önbelleği temizleyip bir
  /// kez daha dener.
  Future<T> _withRetry<T>(
    Future<T> Function() action, {
    int maxAttempts = 4,
  }) async {
    var attempt = 0;
    var reauthenticated = false;
    while (true) {
      try {
        return await action();
      } catch (e) {
        attempt++;
        if (e is drive.DetailedApiRequestError &&
            e.status == 401 &&
            !reauthenticated) {
          reauthenticated = true;
          await _onUnauthorized();
          continue;
        }
        if (attempt >= maxAttempts || !_isTransient(e)) rethrow;
        final waitMs = (500 * (1 << (attempt - 1))) + _rng.nextInt(300);
        await Future<void>.delayed(Duration(milliseconds: waitMs));
      }
    }
  }

  /// [items] üzerinde en fazla [limit] görevi aynı anda çalıştırır. Bir görev
  /// hata verirse diğerleri tamamlanır, ilk hata sonda yeniden fırlatılır.
  Future<void> _forEachLimited<T>(
    List<T> items,
    int limit,
    Future<void> Function(T item) task,
  ) async {
    if (items.isEmpty) return;
    var index = 0;
    Object? firstError;
    StackTrace? firstStack;

    Future<void> worker() async {
      while (index < items.length) {
        final item = items[index++];
        try {
          await task(item);
        } catch (e, st) {
          firstError ??= e;
          firstStack ??= st;
        }
      }
    }

    final workerCount = math.min(limit, items.length);
    await Future.wait(List.generate(workerCount, (_) => worker()));
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStack ?? StackTrace.current);
    }
  }

  drive.UploadOptions _uploadOptions(int length) {
    return length > 4 * 1024 * 1024
        ? drive.ResumableUploadOptions()
        : drive.UploadOptions.defaultOptions;
  }

  // ------------------------------------------------------------------
  // Genel API
  // ------------------------------------------------------------------

  /// Bir notu "Drive'a gönderilmeli" olarak işaretler. Oturum açık olmasa da
  /// çalışır; değişiklik bir sonraki senkronizasyonda gönderilir.
  Future<void> markDirty(String noteId) async {
    await _loadMeta();
    _dirtyStamp[noteId] = ++_stampCounter;
    if (_meta.dirty.add(noteId)) {
      await _saveMeta();
    }
  }

  /// Etiket kayıtları yerelde değişti; bir sonraki senkronizasyonda Drive'a
  /// gönderilir. Oturum açık değilse değişiklik saklanır.
  Future<void> markTagsDirty() async {
    await _loadMeta();
    _tagsDirtyStamp++;
    if (!_meta.tagsDirty) {
      _meta.tagsDirty = true;
      await _saveMeta();
    }
  }

  /// Etiket kayıtlarını yerel durumla eşitlemek için bağlanır. [readLocal]
  /// tüm kayıtların JSON'unu verir; [mergeRemote] uzak JSON'u yerele katıp
  /// birleşimin JSON'unu döndürür. Bağlı değilken etiket senkronu atlanır.
  void attachTagSync({
    required Map<String, dynamic> Function() readLocal,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic> remote)
    mergeRemote,
  }) {
    _readLocalTags = readLocal;
    _mergeRemoteTags = mergeRemote;
    // Bağlanır bağlanmaz uzak etiket dosyası bir kez okunup birleştirilir.
    _tagsRemoteMaybeChanged = true;
  }

  void detachTagSync() {
    _readLocalTags = null;
    _mergeRemoteTags = null;
  }

  /// Klasör kayıtları yerelde değişti; bir sonraki senkronizasyonda Drive'a
  /// gönderilir. Oturum açık değilse değişiklik saklanır.
  Future<void> markFoldersDirty() async {
    await _loadMeta();
    _foldersDirtyStamp++;
    if (!_meta.foldersDirty) {
      _meta.foldersDirty = true;
      await _saveMeta();
    }
  }

  /// Klasör kayıtlarını yerel durumla eşitlemek için bağlanır. [readLocal]
  /// tüm kayıtların JSON'unu verir; [mergeRemote] uzak JSON'u yerele katıp
  /// birleşimin JSON'unu döndürür. Bağlı değilken klasör senkronu atlanır.
  void attachFolderSync({
    required Map<String, dynamic> Function() readLocal,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic> remote)
    mergeRemote,
  }) {
    _readLocalFolders = readLocal;
    _mergeRemoteFolders = mergeRemote;
    // Bağlanır bağlanmaz uzak klasör dosyası bir kez okunup birleştirilir.
    _foldersRemoteMaybeChanged = true;
  }

  void detachFolderSync() {
    _readLocalFolders = null;
    _mergeRemoteFolders = null;
  }

  /// Tek bir senkronizasyon turu: bekleyen silmeleri uygular, uzaktaki
  /// değişiklikleri alır, yerel değişiklikleri gönderir.
  ///
  /// [full] true ise (veya ilk çalıştırmada) tüm klasör listelenip yerelle
  /// karşılaştırılır; sonrasında yalnızca Changes API kullanılır.
  Future<SyncResult> sync({bool full = false}) {
    return _mutex.run(() => _syncLocked(forceFull: full));
  }

  /// Notları Drive'dan kalıcı siler. Silmeler en fazla 3 paralel istekle
  /// yapılır ve [onProgress] ile ilerleme bildirilir. Oturum yoksa / ağ
  /// hatası olursa silme kaydı saklanır ve sonraki senkronizasyonda tamamlanır.
  Future<void> deleteNotes(
    List<NoteDeletion> items, {
    void Function(int done, int total)? onProgress,
  }) {
    return _mutex.run(() async {
      await _loadMeta();
      final total = items.length;
      if (total == 0) return;

      // Drive ile hiç eşitlenmemişse uzakta silinecek bir şey yoktur.
      final neverSynced =
          _meta.changeToken == null &&
          _meta.noteFileIds.isEmpty &&
          _meta.legacySynced.isEmpty;

      for (final item in items) {
        _meta.dirty.remove(item.noteId);
        _meta.noteMd5.remove(item.noteId);
        if (!neverSynced) {
          _meta.pendingDeletions[item.noteId] = item.assetNames;
        }
      }
      await _saveMeta();

      if (neverSynced || _driveApi == null || _appFolderId == null) {
        onProgress?.call(total, total);
        return;
      }

      var done = 0;
      onProgress?.call(0, total);
      await _forEachLimited<NoteDeletion>(items, 3, (item) async {
        try {
          await _deleteRemoteNote(item);
          _meta.pendingDeletions.remove(item.noteId);
        } catch (e) {
          debugPrint('Drive silme hatası (${item.noteId}): $e');
        }
        done++;
        onProgress?.call(done, total);
      });
      await _saveMeta();
    });
  }

  // ------------------------------------------------------------------
  // Senkronizasyon turu
  // ------------------------------------------------------------------

  Future<SyncResult> _syncLocked({required bool forceFull}) async {
    if (_driveApi == null) {
      throw Exception("Lütfen önce Google Drive'a giriş yapın.");
    }
    if (_appFolderId == null) {
      await _initializeFolder();
      if (_appFolderId == null) {
        throw Exception("Drive klasörü bulunamadı. Lütfen internet bağlantınızı kontrol edip tekrar deneyin.");
      }
    }
    await _loadMeta();

    await _flushPendingDeletions();

    if (forceFull || _meta.changeToken == null) {
      await _fullReconcile();
    } else {
      try {
        await _pullChanges();
      } on drive.DetailedApiRequestError catch (e) {
        // Belirteç geçersiz / süresi dolmuşsa tam eşitlemeye dön.
        if (e.status == 400 || e.status == 404 || e.status == 410) {
          _meta.changeToken = null;
          await _fullReconcile();
        } else {
          rethrow;
        }
      }
    }

    await _pullTags();
    await _pullFolders();
    final pushed = await _pushDirty();
    await _pushTags();
    await _pushFolders();
    await _saveMeta();

    final result = SyncResult(
      changed: Set<String>.from(_changedAcc),
      removed: Set<String>.from(_removedAcc),
      pushed: pushed,
    );
    _changedAcc.clear();
    _removedAcc.clear();
    return result;
  }

  // ------------------------------------------------------------------
  // Uzaktaki değişiklikleri alma (Changes API)
  // ------------------------------------------------------------------

  Future<void> _pullChanges() async {
    var token = _meta.changeToken!;
    String? newToken;
    final latest = <String, drive.Change>{};

    while (true) {
      final currentToken = token;
      final res = await _withRetry(
        () => _api.changes.list(
          currentToken,
          pageSize: 200,
          includeRemoved: true,
          spaces: 'drive',
          $fields:
              'nextPageToken,newStartPageToken,changes(fileId,removed,file(id,name,parents,md5Checksum,trashed))',
        ),
      );
      for (final change in res.changes ?? const <drive.Change>[]) {
        final id = change.fileId;
        if (id != null) latest[id] = change;
      }
      if (res.nextPageToken != null) {
        token = res.nextPageToken!;
      } else {
        newToken = res.newStartPageToken;
        break;
      }
    }

    if (latest.isNotEmpty) {
      await _applyChanges(latest.values.toList());
    }
    if (newToken != null) {
      _meta.changeToken = newToken;
    }
    await _saveMeta();
  }

  String? _noteIdForFileId(String fileId) {
    for (final entry in _meta.noteFileIds.entries) {
      if (entry.value == fileId) return entry.key;
    }
    return null;
  }

  String? _assetNameForFileId(String fileId) {
    for (final entry in _meta.assetFileIds.entries) {
      if (entry.value == fileId) return entry.key;
    }
    return null;
  }

  Future<void> _applyChanges(List<drive.Change> changes) async {
    final folderId = _appFolderId!;
    final noteChanges = <drive.Change>[];
    final newAssets = <String>[];

    // Önce asset kayıtları ve silinmeler ayrıştırılır.
    for (final change in changes) {
      final fileId = change.fileId!;
      final file = change.file;
      final gone = change.removed == true || file?.trashed == true;

      if (gone) {
        // Etiket dosyası silindiyse bir sonraki gönderimde yeniden oluşturulur.
        if (fileId == _meta.tagsFileId) {
          _meta.tagsFileId = null;
          _tagsRemoteMd5 = null;
          _tagsRemoteMaybeChanged = true;
          continue;
        }
        // Klasör dosyası silindiyse bir sonraki gönderimde yeniden oluşturulur.
        if (fileId == _meta.foldersFileId) {
          _meta.foldersFileId = null;
          _foldersRemoteMd5 = null;
          _foldersRemoteMaybeChanged = true;
          continue;
        }
        final assetName = _assetNameForFileId(fileId);
        if (assetName != null) {
          _meta.assetFileIds.remove(assetName);
          continue;
        }
        if (_noteIdForFileId(fileId) != null) noteChanges.add(change);
        continue;
      }

      if (file == null) continue;
      if (!(file.parents ?? const <String>[]).contains(folderId)) continue;
      final name = file.name ?? '';
      if (name == _tagsFileName) {
        // Yalnızca kanonik etiket dosyası izlenir (ilk oluşturulan).
        if (_meta.tagsFileId == null || _meta.tagsFileId == fileId) {
          _meta.tagsFileId = fileId;
          _tagsRemoteMd5 = file.md5Checksum;
          _tagsRemoteMaybeChanged = true;
        }
      } else if (name == _foldersFileName) {
        // Yalnızca kanonik klasör dosyası izlenir (ilk oluşturulan).
        if (_meta.foldersFileId == null || _meta.foldersFileId == fileId) {
          _meta.foldersFileId = fileId;
          _foldersRemoteMd5 = file.md5Checksum;
          _foldersRemoteMaybeChanged = true;
        }
      } else if (name.startsWith(_assetPrefix)) {
        final assetName = name.substring(_assetPrefix.length);
        _meta.assetFileIds[assetName] = fileId;
        newAssets.add(assetName);
      } else if (name.endsWith(_noteExt)) {
        noteChanges.add(change);
      }
    }

    // Yeni resim/PDF dosyaları (yerelde yoksa) not olaylarından önce indirilir.
    final assetsDir = await _assetsDir();
    for (final assetName in newAssets) {
      if (await File(p.join(assetsDir.path, assetName)).exists()) continue;
      await _downloadAsset(assetName, _meta.assetFileIds[assetName]!);
    }

    for (final change in noteChanges) {
      await _applyNoteChange(change);
    }
  }

  Future<void> _applyNoteChange(drive.Change change) async {
    final fileId = change.fileId!;
    final file = change.file;
    final gone = change.removed == true || file?.trashed == true;

    if (gone) {
      final noteId = _noteIdForFileId(fileId);
      if (noteId == null) return;
      _meta.noteFileIds.remove(noteId);
      _meta.noteMd5.remove(noteId);
      // Yerelde gönderilmemiş değişiklik varsa not korunur ve yeniden yüklenir.
      if (_meta.dirty.contains(noteId)) return;
      await _removeLocalNote(noteId);
      _removedAcc.add(noteId);
      _changedAcc.remove(noteId);
      return;
    }

    final name = file!.name!;
    final noteId = name.substring(0, name.length - _noteExt.length);

    // Bu cihazda kalıcı silinmiş not: indirme, Drive'dan da kaldır.
    if (_meta.pendingDeletions.containsKey(noteId)) {
      try {
        await _deleteRemoteFile(fileId);
      } catch (_) {}
      return;
    }

    _meta.noteFileIds[noteId] = fileId;
    final remoteMd5 = file.md5Checksum;
    // Kendi yüklememizin yankısı veya zaten eşit içerik.
    if (remoteMd5 != null && _meta.noteMd5[noteId] == remoteMd5) return;

    await _reconcileNote(noteId, fileId, remoteMd5);
  }

  /// Uzak ve yerel kopya farklıysa hangisinin kazanacağına karar verir.
  Future<void> _reconcileNote(
    String noteId,
    String fileId,
    String? remoteMd5,
  ) async {
    final dir = await _notesDir();
    final local = File(p.join(dir.path, '$noteId$_noteExt'));
    final stamp = _dirtyStamp[noteId] ?? 0;

    if (!await local.exists()) {
      await _downloadAndInstall(noteId, fileId);
      return;
    }

    final localMd5 = await _md5Of(local);
    if (remoteMd5 != null && localMd5 == remoteMd5) {
      _meta.noteMd5[noteId] = remoteMd5;
      _meta.dirty.remove(noteId);
      return;
    }

    final synced = _meta.noteMd5[noteId];
    final localChanged =
        _meta.dirty.contains(noteId) || (synced != null && synced != localMd5);

    if (!localChanged && synced != null) {
      // Yalnızca uzak tarafta değişmiş.
      await _downloadAndInstall(noteId, fileId, stamp: stamp);
      return;
    }

    // İki tarafta da değişiklik var (veya geçmiş bilinmiyor): updatedAt yeni
    // olan kazanır.
    final tmp = await _downloadToTemp(noteId, fileId);
    InknoteModel? remoteNote;
    InknoteModel? localNote;
    try {
      remoteNote = await InknoteManager.unpackInknote(tmp);
    } catch (_) {}
    try {
      localNote = await InknoteManager.unpackInknote(local);
    } catch (_) {}

    final takeRemote =
        remoteNote != null &&
        (localNote == null || remoteNote.updatedAt.isAfter(localNote.updatedAt));

    if (takeRemote) {
      await _installDownloaded(noteId, tmp, stamp: stamp);
    } else {
      await _deleteQuietly(tmp);
      if (localNote != null) {
        // Yerel kopya yeni: Drive'a gönderilecek.
        _meta.dirty.add(noteId);
        _dirtyStamp[noteId] = ++_stampCounter;
      }
    }
  }

  Future<File> _downloadToTemp(String noteId, String fileId) async {
    final dir = await _notesDir();
    final tmp = File(p.join(dir.path, '$noteId$_noteExt.tmp'));
    await _withRetry(() => _downloadTo(fileId, tmp));
    return tmp;
  }

  Future<void> _downloadAndInstall(
    String noteId,
    String fileId, {
    int? stamp,
  }) async {
    final startStamp = stamp ?? (_dirtyStamp[noteId] ?? 0);
    final tmp = await _downloadToTemp(noteId, fileId);
    await _installDownloaded(noteId, tmp, stamp: startStamp);
  }

  /// İndirilen geçici dosyayı doğrular, gerekli resim/PDF dosyalarını indirir
  /// ve not dosyasını atomik olarak yerine koyar.
  Future<void> _installDownloaded(
    String noteId,
    File tmp, {
    required int stamp,
  }) async {
    Set<String> assetNames;
    try {
      assetNames = await InknoteManager.readAssetNames(tmp);
    } catch (e) {
      // Bozuk arşiv: bu sürümü atla, yerel kopya bozulmasın.
      debugPrint('Drive notu okunamadı ($noteId): $e');
      await _deleteQuietly(tmp);
      return;
    }

    await _ensureAssets(assetNames);

    // İndirme sırasında not yerelde de değiştiyse (kullanıcı çizdi) yerel
    // değişiklik ezilmesin; not "dirty" kalır ve Drive'a gönderilir.
    if ((_dirtyStamp[noteId] ?? 0) != stamp) {
      await _deleteQuietly(tmp);
      return;
    }

    final md5Value = await _md5Of(tmp);
    final dir = await _notesDir();
    final dest = File(p.join(dir.path, '$noteId$_noteExt'));
    await _replaceFile(tmp, dest);

    _meta.noteMd5[noteId] = md5Value;
    _meta.dirty.remove(noteId);
    _changedAcc.add(noteId);
    _removedAcc.remove(noteId);
  }

  /// [target] üzerinde yarım kalmış bir dosya varsa (önceki deneme ağ
  /// hatası/uygulama arka plana alınması yüzünden tamamlanamadıysa), indirme
  /// baştan değil kaldığı yerden (HTTP Range) devam eder. Büyük PDF gibi
  /// dosyalarda her denemenin sıfırdan başlaması yüzünden indirmenin hiç
  /// tamamlanamamasını önler.
  Future<void> _downloadTo(String fileId, File target) async {
    var existingLength = 0;
    if (await target.exists()) {
      existingLength = await target.length();
    }

    var downloadOptions = drive.DownloadOptions.fullMedia;
    if (existingLength > 0) {
      final meta = await _api.files.get(fileId, $fields: 'size') as drive.File;
      final totalSize = int.tryParse(meta.size ?? '') ?? 0;
      if (totalSize > 0 && existingLength >= totalSize) {
        return; // Önceki denemede zaten tamamen indirilmiş.
      } else if (totalSize > existingLength) {
        downloadOptions = drive.PartialDownloadOptions(
          drive.ByteRange(existingLength, totalSize - 1),
        );
      } else {
        // Boyut alınamadı ya da yerel parça tutarsız: baştan indirilir.
        existingLength = 0;
      }
    }

    final media =
        await _api.files.get(fileId, downloadOptions: downloadOptions)
            as drive.Media;
    final sink = target.openWrite(
      mode: existingLength > 0 ? FileMode.append : FileMode.write,
    );
    try {
      await media.stream.pipe(sink);
    } catch (e) {
      // Zaten yazılmış parça diskte kalsın; bir sonraki deneme kaldığı
      // yerden devam edebilsin.
      await sink.close();
      rethrow;
    }
  }

  Future<void> _removeLocalNote(String noteId) async {
    final dir = await _notesDir();
    await _deleteQuietly(File(p.join(dir.path, '$noteId$_noteExt')));
  }

  // ------------------------------------------------------------------
  // Resim / PDF (asset) dosyaları
  // ------------------------------------------------------------------

  Future<String?> _findFileId(String name) async {
    final query =
        "'$_appFolderId' in parents and name='${_q(name)}' and trashed=false";
    final res = await _withRetry(
      () => _api.files.list(
        q: query,
        spaces: 'drive',
        pageSize: 1,
        $fields: 'files(id)',
      ),
    );
    final files = res.files;
    if (files == null || files.isEmpty) return null;
    return files.first.id;
  }

  /// Yerelde olmayan asset'leri indirir.
  Future<void> _ensureAssets(Set<String> names) async {
    if (names.isEmpty) return;
    final dir = await _assetsDir();
    for (final name in names) {
      final target = File(p.join(dir.path, name));
      if (await target.exists()) continue;

      final String? found =
          _meta.assetFileIds[name] ?? await _findFileId('$_assetPrefix$name');
      if (found == null) continue; // Henüz yüklenmemiş olabilir.
      _meta.assetFileIds[name] = found;
      await _downloadAsset(name, found);
    }
  }

  Future<void> _downloadAsset(String name, String fileId) async {
    final dir = await _assetsDir();
    final target = File(p.join(dir.path, name));
    final tmp = File('${target.path}.tmp');
    // Hata halinde tmp silinmez: asset adları (bkz. file_storage_helper.dart)
    // zaman damgalı ve kalıcıdır, aynı ad hiçbir zaman farklı içerikle
    // yeniden yüklenmez. Böylece büyük bir PDF indirilirken bağlantı
    // kesilse veya uygulama arka plana alınsa bile bir sonraki deneme
    // kaldığı yerden devam eder.
    await _withRetry(() => _downloadTo(fileId, tmp));
    await _replaceFile(tmp, target);
  }

  /// Tam eşitlemede: uzaktaki asset'lerden yerelde olmayanları indirir,
  /// yerel notların kullandığı ama Drive'da olmayanları yükler. (Asset
  /// senkronu olmayan eski sürümde oluşturulmuş notlar için de geçerlidir.)
  Future<void> _syncAssetsFull(Iterable<String> localNoteIds) async {
    final assetsDir = await _assetsDir();

    final toDownload = <String>[];
    for (final name in _meta.assetFileIds.keys) {
      if (!await File(p.join(assetsDir.path, name)).exists()) {
        toDownload.add(name);
      }
    }
    await _forEachLimited<String>(toDownload, 3, (name) async {
      final fileId = _meta.assetFileIds[name];
      if (fileId != null) await _downloadAsset(name, fileId);
    });

    final notesDir = await _notesDir();
    final toUpload = <String>{};
    await _forEachLimited<String>(localNoteIds.toList(), 4, (id) async {
      final file = File(p.join(notesDir.path, '$id$_noteExt'));
      if (!await file.exists()) return;
      try {
        for (final name in await InknoteManager.readAssetNames(file)) {
          if (!_meta.assetFileIds.containsKey(name)) toUpload.add(name);
        }
      } catch (_) {
        // Bozuk not: atla.
      }
    });
    await _forEachLimited<String>(toUpload.toList(), 3, _uploadAsset);
  }

  Future<void> _uploadAsset(String name) async {
    final dir = await _assetsDir();
    final file = File(p.join(dir.path, name));
    if (!await file.exists()) return;
    final length = await file.length();

    final res = await _withRetry(() async {
      final meta = drive.File()
        ..name = '$_assetPrefix$name'
        ..parents = [_appFolderId!];
      return _api.files.create(
        meta,
        uploadMedia: drive.Media(file.openRead(), length),
        uploadOptions: _uploadOptions(length),
        $fields: 'id',
      );
    });
    if (res.id != null) _meta.assetFileIds[name] = res.id!;
  }

  // ------------------------------------------------------------------
  // Yerel değişiklikleri gönderme
  // ------------------------------------------------------------------

  Future<int> _pushDirty() async {
    final ids = _meta.dirty.toList();
    if (ids.isEmpty) return 0;

    final dir = await _notesDir();
    var pushed = 0;

    await _forEachLimited<String>(ids, 3, (id) async {
      final stamp = _dirtyStamp[id] ?? 0;
      final file = File(p.join(dir.path, '$id$_noteExt'));

      if (_meta.pendingDeletions.containsKey(id) || !await file.exists()) {
        _meta.dirty.remove(id);
        return;
      }

      // Notun başvurduğu resim / PDF dosyaları önce yüklenir.
      Set<String> assetNames;
      try {
        assetNames = await InknoteManager.readAssetNames(file);
      } catch (e) {
        // Bozuk yerel dosya gönderilemez; sonsuz döngüye girmesin.
        debugPrint('Yerel not okunamadı, gönderilmedi ($id): $e');
        _meta.dirty.remove(id);
        return;
      }
      for (final name in assetNames) {
        if (!_meta.assetFileIds.containsKey(name)) {
          await _uploadAsset(name);
        }
      }

      final localMd5 = await _md5Of(file);
      final uploaded = await _uploadNoteFile(id, file);
      if (uploaded.id != null) _meta.noteFileIds[id] = uploaded.id!;
      _meta.noteMd5[id] = uploaded.md5Checksum ?? localMd5;

      // Yükleme sırasında not tekrar değiştiyse "dirty" kalır.
      if ((_dirtyStamp[id] ?? 0) == stamp) {
        _meta.dirty.remove(id);
      }
      pushed++;
    });

    return pushed;
  }

  // ------------------------------------------------------------------
  // Etiket kayıtları (tags.json)
  // ------------------------------------------------------------------

  /// Uzaktaki etiket dosyasını okuyup yerelle birleştirir. Dosya içeriği
  /// zaten bilinen içerikse (MD5 eşitse) indirme yapılmaz.
  Future<void> _pullTags() async {
    final merge = _mergeRemoteTags;
    if (!_tagsRemoteMaybeChanged || merge == null) return;

    final fileId = _meta.tagsFileId;
    final remoteMd5 = _tagsRemoteMd5;
    if (fileId == null || (remoteMd5 != null && remoteMd5 == _meta.tagsMd5)) {
      _tagsRemoteMaybeChanged = false;
      return;
    }

    final bytes = await _withRetry(() => _downloadBytes(fileId));
    Map<String, dynamic> remote;
    try {
      remote = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (e) {
      // Bozuk uzak dosya: yerel etiketlere dokunulmaz, sonraki gönderimde
      // yerel durum dosyanın üzerine yazılır.
      debugPrint('Drive etiket dosyası okunamadı: $e');
      _tagsRemoteMaybeChanged = false;
      _meta.tagsDirty = true;
      _tagsDirtyStamp++;
      return;
    }

    final merged = await merge(remote);
    _meta.tagsMd5 = md5.convert(bytes).toString();
    _tagsRemoteMd5 = _meta.tagsMd5;
    // Birleşim uzak dosyadan farklıysa (yerelde daha yeni kayıt varsa) geri gönderilir.
    if (jsonEncode(merged) != jsonEncode(remote)) {
      _meta.tagsDirty = true;
      _tagsDirtyStamp++;
    }
    _tagsRemoteMaybeChanged = false;
  }

  /// Yerel etiket kayıtlarını Drive'a yükler. Yükleme sırasında yeni bir
  /// yerel değişiklik olursa "dirty" kalır ve bir sonraki turda gönderilir.
  Future<void> _pushTags() async {
    final readLocal = _readLocalTags;
    if (readLocal == null) return;

    final stamp = _tagsDirtyStamp;
    final localJson = readLocal();
    final hasTags = ((localJson['tags'] as List?) ?? const []).isNotEmpty;
    // Drive'da etiket dosyası yoksa ve yerelde etiket varsa ilk yükleme yapılır.
    final needsUpload = _meta.tagsDirty || (_meta.tagsFileId == null && hasTags);
    if (!needsUpload) return;

    final bytes = utf8.encode(jsonEncode(localJson));
    final res = await _withRetry(() => _uploadTagsFile(bytes));
    if (res.id != null) _meta.tagsFileId = res.id;
    _meta.tagsMd5 = res.md5Checksum ?? md5.convert(bytes).toString();
    _tagsRemoteMd5 = _meta.tagsMd5;
    if (_tagsDirtyStamp == stamp) _meta.tagsDirty = false;
  }

  Future<drive.File> _uploadTagsFile(List<int> bytes) async {
    final existingId = _meta.tagsFileId;
    if (existingId != null) {
      try {
        return await _api.files.update(
          drive.File(),
          existingId,
          uploadMedia: drive.Media(Stream.value(bytes), bytes.length),
          $fields: 'id,md5Checksum',
        );
      } on drive.DetailedApiRequestError catch (e) {
        if (e.status != 404) rethrow;
        // Uzakta silinmiş: aşağıda yeniden oluşturulur.
        _meta.tagsFileId = null;
      }
    }

    final meta = drive.File()
      ..name = _tagsFileName
      ..parents = [_appFolderId!];
    return _api.files.create(
      meta,
      uploadMedia: drive.Media(Stream.value(bytes), bytes.length),
      $fields: 'id,md5Checksum',
    );
  }

  // ------------------------------------------------------------------
  // Klasör kayıtları (folders.json)
  // ------------------------------------------------------------------

  /// Uzaktaki klasör dosyasını okuyup yerelle birleştirir. Dosya içeriği
  /// zaten bilinen içerikse (MD5 eşitse) indirme yapılmaz.
  Future<void> _pullFolders() async {
    final merge = _mergeRemoteFolders;
    if (!_foldersRemoteMaybeChanged || merge == null) return;

    final fileId = _meta.foldersFileId;
    final remoteMd5 = _foldersRemoteMd5;
    if (fileId == null || (remoteMd5 != null && remoteMd5 == _meta.foldersMd5)) {
      _foldersRemoteMaybeChanged = false;
      return;
    }

    final bytes = await _withRetry(() => _downloadBytes(fileId));
    Map<String, dynamic> remote;
    try {
      remote = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (e) {
      // Bozuk uzak dosya: yerel klasörlere dokunulmaz, sonraki gönderimde
      // yerel durum dosyanın üzerine yazılır.
      debugPrint('Drive klasör dosyası okunamadı: $e');
      _foldersRemoteMaybeChanged = false;
      _meta.foldersDirty = true;
      _foldersDirtyStamp++;
      return;
    }

    final merged = await merge(remote);
    _meta.foldersMd5 = md5.convert(bytes).toString();
    _foldersRemoteMd5 = _meta.foldersMd5;
    // Birleşim uzak dosyadan farklıysa (yerelde daha yeni kayıt varsa) geri gönderilir.
    if (jsonEncode(merged) != jsonEncode(remote)) {
      _meta.foldersDirty = true;
      _foldersDirtyStamp++;
    }
    _foldersRemoteMaybeChanged = false;
  }

  /// Yerel klasör kayıtlarını Drive'a yükler. Yükleme sırasında yeni bir
  /// yerel değişiklik olursa "dirty" kalır ve bir sonraki turda gönderilir.
  Future<void> _pushFolders() async {
    final readLocal = _readLocalFolders;
    if (readLocal == null) return;

    final stamp = _foldersDirtyStamp;
    final localJson = readLocal();
    final hasFolders = ((localJson['folders'] as List?) ?? const []).isNotEmpty;
    // Drive'da klasör dosyası yoksa ve yerelde klasör varsa ilk yükleme yapılır.
    final needsUpload =
        _meta.foldersDirty || (_meta.foldersFileId == null && hasFolders);
    if (!needsUpload) return;

    final bytes = utf8.encode(jsonEncode(localJson));
    final res = await _withRetry(() => _uploadFoldersFile(bytes));
    if (res.id != null) _meta.foldersFileId = res.id;
    _meta.foldersMd5 = res.md5Checksum ?? md5.convert(bytes).toString();
    _foldersRemoteMd5 = _meta.foldersMd5;
    if (_foldersDirtyStamp == stamp) _meta.foldersDirty = false;
  }

  Future<drive.File> _uploadFoldersFile(List<int> bytes) async {
    final existingId = _meta.foldersFileId;
    if (existingId != null) {
      try {
        return await _api.files.update(
          drive.File(),
          existingId,
          uploadMedia: drive.Media(Stream.value(bytes), bytes.length),
          $fields: 'id,md5Checksum',
        );
      } on drive.DetailedApiRequestError catch (e) {
        if (e.status != 404) rethrow;
        // Uzakta silinmiş: aşağıda yeniden oluşturulur.
        _meta.foldersFileId = null;
      }
    }

    final meta = drive.File()
      ..name = _foldersFileName
      ..parents = [_appFolderId!];
    return _api.files.create(
      meta,
      uploadMedia: drive.Media(Stream.value(bytes), bytes.length),
      $fields: 'id,md5Checksum',
    );
  }

  /// Küçük bir dosyayı (etiket kayıtları) bellekte indirir.
  Future<List<int>> _downloadBytes(String fileId) async {
    final media =
        await _api.files.get(
              fileId,
              downloadOptions: drive.DownloadOptions.fullMedia,
            )
            as drive.Media;
    final chunks = await media.stream.toList();
    return [for (final chunk in chunks) ...chunk];
  }

  Future<drive.File> _uploadNoteFile(String noteId, File file) {
    return _withRetry(() async {
      final length = await file.length();
      final existingId = _meta.noteFileIds[noteId];

      if (existingId != null) {
        try {
          return await _api.files.update(
            drive.File(),
            existingId,
            uploadMedia: drive.Media(file.openRead(), length),
            uploadOptions: _uploadOptions(length),
            $fields: 'id,md5Checksum',
          );
        } on drive.DetailedApiRequestError catch (e) {
          if (e.status != 404) rethrow;
          // Uzakta silinmiş: aşağıda yeniden oluşturulur.
          _meta.noteFileIds.remove(noteId);
        }
      }

      final meta = drive.File()
        ..name = '$noteId$_noteExt'
        ..parents = [_appFolderId!];
      return await _api.files.create(
        meta,
        uploadMedia: drive.Media(file.openRead(), length),
        uploadOptions: _uploadOptions(length),
        $fields: 'id,md5Checksum',
      );
    });
  }

  // ------------------------------------------------------------------
  // Silme
  // ------------------------------------------------------------------

  Future<void> _deleteRemoteFile(String fileId) async {
    try {
      await _withRetry(() => _api.files.delete(fileId));
    } on drive.DetailedApiRequestError catch (e) {
      if (e.status == 404) return; // Zaten silinmiş.
      rethrow;
    }
  }

  Future<void> _deleteRemoteNote(NoteDeletion item) async {
    String? fileId = _meta.noteFileIds[item.noteId];
    fileId ??= await _findFileId('${item.noteId}$_noteExt');
    if (fileId != null) await _deleteRemoteFile(fileId);
    _meta.noteFileIds.remove(item.noteId);

    for (final assetName in item.assetNames) {
      final assetId = _meta.assetFileIds[assetName];
      if (assetId != null) {
        await _deleteRemoteFile(assetId);
        _meta.assetFileIds.remove(assetName);
      }
    }
  }

  Future<void> _flushPendingDeletions() async {
    if (_meta.pendingDeletions.isEmpty) return;
    final items = [
      for (final entry in _meta.pendingDeletions.entries)
        NoteDeletion(entry.key, entry.value),
    ];
    await _forEachLimited<NoteDeletion>(items, 3, (item) async {
      try {
        await _deleteRemoteNote(item);
        _meta.pendingDeletions.remove(item.noteId);
      } catch (e) {
        debugPrint('Bekleyen silme tamamlanamadı (${item.noteId}): $e');
      }
    });
  }

  // ------------------------------------------------------------------
  // Tam eşitleme (ilk çalıştırma, elle senkronizasyon, belirteç kaybı)
  // ------------------------------------------------------------------

  Future<void> _fullReconcile() async {
    final folderId = _appFolderId!;

    // 1. Değişiklik belirteci listelemeden ÖNCE alınır; arada olan değişiklikler
    //    sonraki Changes sorgusunda yeniden gelir (işlemler tekrar edilebilir).
    final tokenRes = await _withRetry(() => _api.changes.getStartPageToken());
    final newToken = tokenRes.startPageToken;
    if (newToken == null) {
      // Belirteç olmadan her turda tam eşitleme yapılırdı; hata verip geri çekil.
      throw Exception('Drive değişiklik belirteci alınamadı.');
    }

    // 2. Klasördeki tüm dosyalar (sayfalı).
    final remote = <drive.File>[];
    String? pageToken;
    do {
      final currentPage = pageToken;
      final res = await _withRetry(
        () => _api.files.list(
          q: "'$folderId' in parents and trashed=false",
          spaces: 'drive',
          pageSize: 1000,
          pageToken: currentPage,
          $fields: 'nextPageToken,files(id,name,md5Checksum,createdTime)',
        ),
      );
      remote.addAll(res.files ?? const <drive.File>[]);
      pageToken = res.nextPageToken;
    } while (pageToken != null);

    final previouslySynced = <String>{
      ..._meta.noteFileIds.keys,
      ..._meta.legacySynced,
    };

    final remoteNotes = <String, drive.File>{};
    final assetIds = <String, String>{};
    for (final file in remote) {
      final name = file.name;
      final id = file.id;
      if (name == null || id == null) continue;
      if (name.startsWith(_assetPrefix)) {
        assetIds[name.substring(_assetPrefix.length)] = id;
      } else if (name.endsWith(_noteExt)) {
        remoteNotes[name.substring(0, name.length - _noteExt.length)] = file;
      }
    }
    _meta.assetFileIds = assetIds;
    _meta.noteFileIds = {
      for (final entry in remoteNotes.entries) entry.key: entry.value.id!,
    };

    // Etiket dosyası: birden fazla varsa en eskisi kanonik kabul edilir; tüm
    // cihazlar aynısını seçer. Etiket verisinin birleşimi TagsNotifier'dadır.
    final tagsFiles = remote
        .where((f) => f.name == _tagsFileName && f.id != null)
        .toList()
      ..sort(
        (a, b) => (a.createdTime ?? DateTime(0)).compareTo(
          b.createdTime ?? DateTime(0),
        ),
      );
    _meta.tagsFileId = tagsFiles.isEmpty ? null : tagsFiles.first.id;
    _tagsRemoteMd5 = tagsFiles.isEmpty ? null : tagsFiles.first.md5Checksum;
    _tagsRemoteMaybeChanged = true;

    // Klasör dosyası: etiketlerle aynı kanonik seçim kuralı.
    final foldersFiles = remote
        .where((f) => f.name == _foldersFileName && f.id != null)
        .toList()
      ..sort(
        (a, b) => (a.createdTime ?? DateTime(0)).compareTo(
          b.createdTime ?? DateTime(0),
        ),
      );
    _meta.foldersFileId = foldersFiles.isEmpty ? null : foldersFiles.first.id;
    _foldersRemoteMd5 = foldersFiles.isEmpty
        ? null
        : foldersFiles.first.md5Checksum;
    _foldersRemoteMaybeChanged = true;

    // 3. Yerel not dosyaları.
    final dir = await _notesDir();
    final localIds = <String>{};
    for (final entity in dir.listSync()) {
      if (entity is File && entity.path.endsWith(_noteExt)) {
        localIds.add(p.basenameWithoutExtension(entity.path));
      }
    }

    // 4. Uzakta olmayan ama daha önce eşitlenmiş yerel notlar başka cihazda
    //    silinmiş demektir. Toplu silmeye karşı güvenlik: şüpheli durumda
    //    yerel notlar silinmez, Drive'a geri yüklenir.
    final missingRemotely = localIds
        .where(
          (id) =>
              !remoteNotes.containsKey(id) &&
              previouslySynced.contains(id) &&
              !_meta.dirty.contains(id),
        )
        .toList();
    final suspicious =
        remoteNotes.isEmpty ||
        (missingRemotely.length > 3 &&
            missingRemotely.length * 2 > previouslySynced.length);

    final missingSet = missingRemotely.toSet();
    for (final id in localIds) {
      if (remoteNotes.containsKey(id)) continue;
      if (missingSet.contains(id) && !suspicious) {
        await _removeLocalNote(id);
        _meta.noteMd5.remove(id);
        _removedAcc.add(id);
      } else {
        _meta.dirty.add(id);
        _dirtyStamp[id] = ++_stampCounter;
      }
    }

    // 5. Uzakta olan notlar: eşitle / indir.
    final remoteEntries = remoteNotes.entries
        .where((e) => !_meta.pendingDeletions.containsKey(e.key))
        .toList();
    _meta.noteFileIds.removeWhere(
      (id, _) => _meta.pendingDeletions.containsKey(id),
    );

    await _forEachLimited<MapEntry<String, drive.File>>(
      remoteEntries,
      3,
      (entry) async {
        final noteId = entry.key;
        final file = entry.value;
        if (!localIds.contains(noteId)) {
          await _downloadAndInstall(noteId, file.id!);
        } else {
          await _reconcileNote(noteId, file.id!, file.md5Checksum);
        }
      },
    );

    // 6. Resim / PDF dosyaları.
    await _syncAssetsFull(
      localIds.where((id) => !_removedAcc.contains(id)),
    );

    _meta.noteMd5.removeWhere(
      (id, _) => !remoteNotes.containsKey(id) && !localIds.contains(id),
    );
    _meta.changeToken = newToken;
    _meta.legacySynced = {};
    await _saveMeta();
  }
}
