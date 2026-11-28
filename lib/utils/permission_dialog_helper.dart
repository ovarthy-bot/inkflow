import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

/// Mikrofon izni reddedildiğinde kullanıcıyı bilgilendirir. Android'de
/// uygulama ayarlarına yönlendirme sunar; Windows'ta permission_handler
/// gerçek bir izin durumu bildirmediği için (her zaman "granted" döner),
/// burada gösterilen mesaj yalnızca Windows'un kendi mikrofon gizlilik
/// ayarına işaret eder.
Future<void> showMicPermissionDeniedDialog(BuildContext context) async {
  final bool isAndroid = Platform.isAndroid;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Mikrofon izni gerekli'),
      content: Text(
        isAndroid
            ? 'Ses kaydı yapabilmek için mikrofon iznine ihtiyaç var. '
                  'Lütfen uygulama ayarlarından mikrofon iznini etkinleştirin.'
            : 'Ses kaydı yapabilmek için mikrofona erişim gerekiyor. '
                  'Lütfen Windows Ayarları > Gizlilik ve Güvenlik > Mikrofon '
                  'bölümünden bu uygulamaya izin verin.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Vazgeç'),
        ),
        if (isAndroid)
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              openAppSettings();
            },
            child: const Text('Ayarları Aç'),
          ),
      ],
    ),
  );
}
