import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/settings_provider.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> with WidgetsBindingObserver {
  static const MethodChannel _spenChannel = MethodChannel('inkflow/spen_events');
  bool? _overlayGranted;
  bool? _notificationGranted;
  bool? _fullScreenIntentGranted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshAllPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Kullanıcı sistem ayarlarından dönünce izinleri tekrar kontrol et
    if (state == AppLifecycleState.resumed) {
      _refreshAllPermissions();
    }
  }

  Future<void> _refreshAllPermissions() async {
    _refreshOverlayStatus();
    _refreshNotificationStatus();
    _refreshFullScreenIntentStatus();
  }

  Future<void> _refreshOverlayStatus() async {
    try {
      final granted = await _spenChannel.invokeMethod<bool>('checkOverlayPermission');
      if (mounted) setState(() => _overlayGranted = granted ?? false);
    } catch (_) {
      if (mounted) setState(() => _overlayGranted = false);
    }
  }

  Future<void> _refreshNotificationStatus() async {
    try {
      final granted = await _spenChannel.invokeMethod<bool>('checkNotificationPermission');
      if (mounted) setState(() => _notificationGranted = granted ?? false);
    } catch (_) {
      if (mounted) setState(() => _notificationGranted = false);
    }
  }

  Future<void> _refreshFullScreenIntentStatus() async {
    try {
      final granted = await _spenChannel.invokeMethod<bool>('checkFullScreenIntentPermission');
      if (mounted) setState(() => _fullScreenIntentGranted = granted ?? false);
    } catch (_) {
      if (mounted) setState(() => _fullScreenIntentGranted = false);
    }
  }

  Future<void> _requestOverlayPermission() async {
    try {
      await _spenChannel.invokeMethod('requestOverlayPermission');
    } catch (_) {}
  }

  Future<void> _requestNotificationPermission() async {
    try {
      await _spenChannel.invokeMethod('requestNotificationPermission');
    } catch (_) {}
  }

  Future<void> _requestFullScreenIntentPermission() async {
    try {
      await _spenChannel.invokeMethod('requestFullScreenIntentPermission');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ayarlar'),
      ),
      body: ListView(
        children: [
          ListTile(
            title: const Text('Tema Görünümü'),
            subtitle: const Text('Aydınlık, Karanlık veya Sistem Varsayılanı'),
            trailing: DropdownButton<ThemeMode>(
              value: settings.themeMode,
              onChanged: (ThemeMode? newValue) {
                if (newValue != null) {
                  notifier.updateThemeMode(newValue);
                }
              },
              items: const [
                DropdownMenuItem(value: ThemeMode.system, child: Text('Sistem')),
                DropdownMenuItem(value: ThemeMode.light, child: Text('Aydınlık')),
                DropdownMenuItem(value: ThemeMode.dark, child: Text('Karanlık')),
              ],
            ),
          ),
          const Divider(),
          ListTile(
            title: const Text('Varsayılan Arka Plan Rengi'),
            subtitle: const Text('Yeni notlar için tuval arka plan rengi'),
            trailing: DropdownButton<int>(
              value: settings.backgroundColor.value,
              onChanged: (int? newValue) {
                if (newValue != null) {
                  notifier.updateBackgroundColor(Color(newValue));
                }
              },
              items: const [
                DropdownMenuItem(value: 0xFF000000, child: Text('AMOLED Siyah')),
                DropdownMenuItem(value: 0xFFFFF9C4, child: Text('Saman Sarısı')),
                DropdownMenuItem(value: 0xFFFFFFFF, child: Text('Beyaz')),
              ],
            ),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Elle Çizim İzni'),
            subtitle: const Text('Kalem olmadan parmakla çizim yapmaya izin ver'),
            value: settings.isTouchDrawingEnabled,
            onChanged: (bool value) {
              notifier.updateTouchDrawing(value);
            },
            activeColor: theme.colorScheme.primary,
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('S Pen Otomatik Başlatma'),
            subtitle: const Text('S Pen çıkarıldığında InkFlow\'u otomatik aç (Screen Off Memo)'),
            value: settings.autoLaunchOnSPenRemove,
            onChanged: (bool value) {
              notifier.updateAutoLaunchOnSPenRemove(value);
              if (value) {
                // Açıldığında gerekli izinleri iste
                _requestNotificationPermission();
                Future.delayed(const Duration(milliseconds: 500), () {
                  _refreshAllPermissions();
                });
              }
            },
            activeColor: theme.colorScheme.primary,
          ),
          if (settings.autoLaunchOnSPenRemove) ...[
            const Divider(),
            // Bildirim izni
            ListTile(
              title: const Text('Bildirim İzni'),
              subtitle: Text(
                _notificationGranted == null
                    ? 'Kontrol ediliyor...'
                    : _notificationGranted!
                        ? 'Verildi ✓'
                        : 'Gerekli — S Pen ile arka planda açma için bildirim izni gereklidir. Vermek için dokunun.',
              ),
              leading: Icon(
                _notificationGranted == true ? Icons.check_circle : Icons.warning_amber_rounded,
                color: _notificationGranted == true ? Colors.green : Colors.red,
              ),
              onTap: _notificationGranted == true ? null : _requestNotificationPermission,
            ),
            const Divider(),
            // Tam ekran bildirimi izni
            ListTile(
              title: const Text('Tam Ekran Bildirimi İzni'),
              subtitle: Text(
                _fullScreenIntentGranted == null
                    ? 'Kontrol ediliyor...'
                    : _fullScreenIntentGranted!
                        ? 'Verildi ✓'
                        : 'Gerekli — ekran kapalıyken S Pen ile memo açmak için gereklidir. Vermek için dokunun.',
              ),
              leading: Icon(
                _fullScreenIntentGranted == true ? Icons.check_circle : Icons.warning_amber_rounded,
                color: _fullScreenIntentGranted == true ? Colors.green : Colors.red,
              ),
              onTap: _fullScreenIntentGranted == true ? null : _requestFullScreenIntentPermission,
            ),
            const Divider(),
            // Overlay izni
            ListTile(
              title: const Text('Diğer Uygulamaların Üzerinde Görüntüleme İzni'),
              subtitle: Text(
                _overlayGranted == null
                    ? 'Kontrol ediliyor...'
                    : _overlayGranted!
                        ? 'Verildi ✓'
                        : 'Önerilir — ek güvenilirlik sağlar. Vermek için dokunun.',
              ),
              leading: Icon(
                _overlayGranted == true ? Icons.check_circle : Icons.warning_amber_rounded,
                color: _overlayGranted == true ? Colors.green : Colors.orange,
              ),
              onTap: _overlayGranted == true ? null : _requestOverlayPermission,
            ),
          ],
        ],
      ),
    );
  }
}
