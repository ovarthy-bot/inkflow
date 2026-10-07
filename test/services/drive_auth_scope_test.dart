import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/services/drive_sync_service.dart';
import 'package:path/path.dart' as p;

// Kapsam değişimi: eski (drive.file) oturumun token'ı, yeni sürüm işareti yokken
// bir kez silinmeli; böylece kullanıcı tam Drive kapsamıyla yeniden giriş yapar.

String _docsDir = '';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _docsDir = Directory.systemTemp.createTempSync('inkflow_auth').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => _docsDir,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  test(
    'sürüm işareti yokken eski token silinir ve işaret yazılır',
    () async {
      final token = File(p.join(_docsDir, 'google_token.json'))
        ..writeAsStringSync('{"access_token":"eski-kapsam"}');

      // Sessiz giriş: migrasyon token'ı siler, token kalmadığı için hemen döner.
      await DriveSyncService().signIn(silent: true);

      expect(token.existsSync(), isFalse);
      expect(
        File(p.join(_docsDir, 'drive_auth_scope.txt')).readAsStringSync(),
        'drive-full-v1',
      );
    },
    skip: Platform.isWindows ? false : 'Token dosyası yalnızca Windows\'ta kullanılır',
  );
}
