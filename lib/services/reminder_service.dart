import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Notlara bağlı hatırlatmaların (madde 2) OS düzeyinde zamanlanmasını
/// yönetir. Android'de AlarmManager (exact alarm) ile, Windows'ta toast
/// bildirimi olarak teslim edilir; her ikisinde de zamanlama OS tarafında
/// saklandığı için uygulama kapatılıp yeniden başlatılsa bile hatırlatma
/// kaybolmaz.
///
/// Not: `zonedSchedule` bir [tz.TZDateTime] ister ama `TZDateTime.from`
/// mutlak zaman anını KORUYARAK dönüştürür (bkz. paket kaynağı) — yani
/// tekrarlamayan (bu özellikte olduğu gibi) tek seferlik hatırlatmalar için
/// hangi [tz.Location] kullanıldığı önemsizdir; cihazın gerçek IANA saat
/// dilimini çözmeye çalışmak (ki Windows'ta güvenilir yerel bir karşılığı
/// yoktur) gereksizdir. `initializeTimeZones()` `tz.local`'ı otomatik olarak
/// UTC'ye ayarlar, bu yeterlidir.
class ReminderService {
  ReminderService._();
  static final ReminderService instance = ReminderService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const String _channelId = 'inkflow_reminders';
  static const String _channelName = 'Hatırlatmalar';
  static const String _windowsAppUserModelId = 'com.inkflow.app';
  // Bildirim aktivasyon geri çağrısını tanımlayan sabit GUID (bkz.
  // WindowsInitializationSettings.guid dokümantasyonu) — bir kez üretilip
  // sabitlenir, değiştirilmemelidir.
  static const String _windowsGuid = '3f6d7a1e-8b2c-4a5f-9d3e-1c7b6a2f4e0d';

  bool _initialized = false;
  void Function(String noteId)? _onTapNote;

  /// Eklentiyi başlatır ve bir bildirime dokunulduğunda [onTapNote]'u not
  /// id'siyle çağırır (uygulama açıkken VEYA bildirimle soğuk başlatıldığında).
  Future<void> init({required void Function(String noteId) onTapNote}) async {
    if (_initialized) return;
    _onTapNote = onTapNote;

    tz_data.initializeTimeZones();

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const windowsInit = WindowsInitializationSettings(
      appName: 'InkFlow',
      appUserModelId: _windowsAppUserModelId,
      guid: _windowsGuid,
    );
    const settings = InitializationSettings(
      android: androidInit,
      windows: windowsInit,
    );

    try {
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: _handleResponse,
      );
    } catch (e) {
      debugPrint('ReminderService: initialize başarısız: $e');
      return;
    }

    try {
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      final response = launchDetails?.notificationResponse;
      if (launchDetails?.didNotificationLaunchApp == true && response != null) {
        _handleResponse(response);
      }
    } catch (_) {
      // Platform desteklemiyorsa (ör. bazı Windows sürümleri) sessizce geç.
    }

    _initialized = true;
  }

  void _handleResponse(NotificationResponse response) {
    final noteId = response.payload;
    if (noteId != null && noteId.isNotEmpty) {
      _onTapNote?.call(noteId);
    }
  }

  /// Android 13+ bildirim gösterme izni. Diğer platformlarda no-op (true).
  Future<bool> requestNotificationPermission() async {
    if (!Platform.isAndroid) return true;
    final androidImpl = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final granted = await androidImpl?.requestNotificationsPermission();
    return granted ?? false;
  }

  /// Android 12+ "tam zamanlı alarm" izni (Ayarlar > Alarmlar ve
  /// hatırlatıcılar). Zaten verilmişse veya platform Android değilse true.
  Future<bool> ensureExactAlarmPermission() async {
    if (!Platform.isAndroid) return true;
    final androidImpl = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (androidImpl == null) return true;
    final canSchedule = await androidImpl.canScheduleExactNotifications();
    if (canSchedule == true) return true;
    final granted = await androidImpl.requestExactAlarmsPermission();
    return granted ?? false;
  }

  tz.TZDateTime _asTZDateTime(DateTime dt) => tz.TZDateTime.from(dt, tz.local);

  /// [triggerAt] için gerçek bir OS bildirimi zamanlar. [notificationId]
  /// çağıran tarafından üretilir (bkz. [nextNotificationId]) ve iptal etmek
  /// için saklanmalıdır (bkz. [ReminderData.notificationId]).
  Future<void> schedule({
    required int notificationId,
    required DateTime triggerAt,
    required String noteId,
    required String title,
    String? body,
  }) async {
    await _plugin.zonedSchedule(
      id: notificationId,
      scheduledDate: _asTZDateTime(triggerAt),
      title: title,
      body: body ?? 'Hatırlatma zamanı geldi',
      payload: noteId,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: 'Inkflow not hatırlatmaları',
          importance: Importance.high,
          priority: Priority.high,
        ),
        windows: WindowsNotificationDetails(),
      ),
    );
  }

  Future<void> cancel(int notificationId) =>
      _plugin.cancel(id: notificationId);

  /// Bir hatırlatma oluşturulduğu anda çağrılıp [ReminderData.notificationId]
  /// olarak saklanacak, OS'un beklediği (32-bit imzalı) tam sayı aralığında
  /// yeterince benzersiz bir id üretir.
  static int nextNotificationId() =>
      DateTime.now().millisecondsSinceEpoch.remainder(1 << 31);
}
