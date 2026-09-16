import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart';
import 'package:google_sign_in/google_sign_in.dart' as gsi;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/models/inknote_model.dart';

class GoogleAuthClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _client = http.Client();

  GoogleAuthClient(this._headers);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return _client.send(request..headers.addAll(_headers));
  }
}

class DriveSyncService {
  http.Client? _httpClient;
  drive.DriveApi? _driveApi;
  String? _appFolderId;
  final gsi.GoogleSignIn _googleSignIn = gsi.GoogleSignIn(
    scopes: [drive.DriveApi.driveAppdataScope, drive.DriveApi.driveFileScope],
  );

  bool get isSignedIn => _httpClient != null;

  Future<bool> get hasStoredToken async {
    if (!Platform.isWindows) {
      return await _googleSignIn.isSignedIn();
    }
    final appDir = await getApplicationDocumentsDirectory();
    final tokenFile = File(p.join(appDir.path, 'google_token.json'));
    return await tokenFile.exists();
  }

  Future<void> signIn({bool silent = false}) async {
    if (isSignedIn) return;

    if (silent && !(await hasStoredToken)) {
      // Don't pop up browser if silent and no token is saved
      return;
    }

    // Windows Local Server Flow
    if (Platform.isWindows) {
      final windowsClientId = dotenv.env['WINDOWS_CLIENT_ID'] ?? '';
      final windowsClientSecret = dotenv.env['WINDOWS_CLIENT_SECRET'] ?? ''; 
      if (windowsClientId.isEmpty) throw Exception('WINDOWS_CLIENT_ID is missing in .env file');
      if (windowsClientSecret.isEmpty) throw Exception('WINDOWS_CLIENT_SECRET is missing in .env file');
      _httpClient = await _doLocalServerAuthFlow(windowsClientId, windowsClientSecret);
    } else {
      // Android Flow using google_sign_in
      gsi.GoogleSignInAccount? account;
      if (silent) {
        account = await _googleSignIn.signInSilently();
      } else {
        account = await _googleSignIn.signIn();
      }

      if (account == null) {
        if (silent) return; // Silent abort
        throw Exception('Google Sign In iptal edildi veya başarısız oldu.');
      }

      final auth = await account.authentication;
      if (auth.accessToken == null) {
        throw Exception('Access token alınamadı.');
      }

      final headers = {'Authorization': 'Bearer ${auth.accessToken}'};
      _httpClient = GoogleAuthClient(headers);
    }

    if (_httpClient != null) {
      _driveApi = drive.DriveApi(_httpClient!);
      await _initializeFolder();
    }
  }

  Future<http.Client> _doLocalServerAuthFlow(String clientId, String clientSecret) async {
    final appDir = await getApplicationDocumentsDirectory();
    final tokenFile = File(p.join(appDir.path, 'google_token.json'));

    if (await tokenFile.exists()) {
      try {
        final tokenStr = await tokenFile.readAsString();
        final tokenData = jsonDecode(tokenStr);
        final expiry = DateTime.parse(tokenData['expiry']);
        final credentials = AccessCredentials(
          AccessToken('Bearer', tokenData['access_token'], expiry),
          tokenData['refresh_token'],
          [drive.DriveApi.driveAppdataScope, drive.DriveApi.driveFileScope],
        );
        final authClientId = ClientId(clientId, clientSecret);
        return autoRefreshingClient(authClientId, credentials, http.Client());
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
      'scope': 'https://www.googleapis.com/auth/drive.appdata https://www.googleapis.com/auth/drive.file',
      'access_type': 'offline',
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
      ..write('<html><body><h1>Giris basarili!</h1><p>Bu pencereyi kapatip uygulamaya donebilirsiniz.</p></body></html>');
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
    
    // expiry is usually 3600 seconds
    final expiry = DateTime.now().toUtc().add(Duration(seconds: tokenData['expires_in'] ?? 3600));
    final credentials = AccessCredentials(
      AccessToken('Bearer', accessToken, expiry),
      tokenData['refresh_token'],
      [drive.DriveApi.driveAppdataScope, drive.DriveApi.driveFileScope],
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

    final authClientId = ClientId(clientId, clientSecret);
    return autoRefreshingClient(authClientId, credentials, http.Client());
  }

  Future<void> signOut() async {
    if (Platform.isWindows) {
      final appDir = await getApplicationDocumentsDirectory();
      final tokenFile = File(p.join(appDir.path, 'google_token.json'));
      if (await tokenFile.exists()) await tokenFile.delete();
      if (_httpClient is AutoRefreshingAuthClient) {
        (_httpClient as AutoRefreshingAuthClient).close();
      }
    } else {
      await _googleSignIn.signOut();
    }
    _httpClient = null;
    _driveApi = null;
    _appFolderId = null;
  }

  Future<void> _initializeFolder() async {
    if (_driveApi == null) return;
    
    final query = "mimeType='application/vnd.google-apps.folder' and name='Inkflow Notes' and trashed=false";
    final fileList = await _driveApi!.files.list(q: query, spaces: 'drive');
    
    if (fileList.files != null && fileList.files!.isNotEmpty) {
      _appFolderId = fileList.files!.first.id;
    } else {
      final folder = drive.File()
        ..name = 'Inkflow Notes'
        ..mimeType = 'application/vnd.google-apps.folder';
      
      final createdFolder = await _driveApi!.files.create(folder);
      _appFolderId = createdFolder.id;
    }
  }

  /// Senkronizasyon Döngüsü
  Future<void> syncNotes(List<InknoteModel> localNotes) async {
    if (_driveApi == null || _appFolderId == null) {
      throw Exception("Lütfen önce Google Drive'a giriş yapın.");
    }

    final appDir = await getApplicationDocumentsDirectory();
    final inknoteDir = Directory(p.join(appDir.path, 'inknotes'));
    if (!await inknoteDir.exists()) {
      await inknoteDir.create(recursive: true);
    }

    // 1. Get remote files
    final query = "'$_appFolderId' in parents and trashed=false";
    final fileList = await _driveApi!.files.list(q: query, spaces: 'drive', $fields: 'files(id, name, modifiedTime)');
    final remoteFiles = fileList.files ?? [];

    // Create a map of local files for quick lookup
    final localFilesMap = <String, File>{};
    for (final entity in inknoteDir.listSync()) {
      if (entity is File && entity.path.endsWith('.inknote')) {
        localFilesMap[p.basename(entity.path)] = entity;
      }
    }

    // 2. Compare and Download
    for (final remoteFile in remoteFiles) {
      final fileName = remoteFile.name!;
      final remoteModTime = remoteFile.modifiedTime;

      final localFile = localFilesMap[fileName];
      bool shouldDownload = false;

      if (localFile == null) {
        shouldDownload = true; 
      } else {
        final localModTime = localFile.lastModifiedSync();
        if (remoteModTime != null && remoteModTime.difference(localModTime.toUtc()).inSeconds > 5) {
          shouldDownload = true;
        }
      }

      if (shouldDownload) {
        await _downloadFile(remoteFile.id!, fileName, inknoteDir.path);
      }
    }

    // 3. Compare and Upload
    for (final localEntry in localFilesMap.entries) {
      final fileName = localEntry.key;
      final localFile = localEntry.value;
      
      final remoteMatch = remoteFiles.where((f) => f.name == fileName).toList();
      bool shouldUpload = false;
      String? existingRemoteId;

      if (remoteMatch.isEmpty) {
        shouldUpload = true;
      } else {
        final remoteFile = remoteMatch.first;
        existingRemoteId = remoteFile.id;
        final remoteModTime = remoteFile.modifiedTime;
        final localModTime = localFile.lastModifiedSync().toUtc();
        
        if (remoteModTime != null && localModTime.difference(remoteModTime).inSeconds > 5) {
          shouldUpload = true;
        }
      }

      if (shouldUpload) {
        await _uploadFile(localFile, existingRemoteId);
      }
    }
  }

  Future<T> _withRetry<T>(Future<T> Function() action, {int maxRetries = 3}) async {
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
  }
}
