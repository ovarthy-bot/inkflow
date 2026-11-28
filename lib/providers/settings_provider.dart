import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  final ThemeMode themeMode;
  final Color backgroundColor;
  final bool isTouchDrawingEnabled;
  final bool autoLaunchOnSPenRemove;

  /// VARDİYA RAPORU modu (Ayarlar ve mobilde notun köşesindeki düğme):
  /// açıkken uygulama içi kelime öneri çubuğu (hem yarım kelime tamamlama hem
  /// de geçmiş raporlardan "sonraki kelime" önerisi, bkz.
  /// shift_successor_provider.dart) kapatılır ve yerine klavyenin kendi kelime
  /// tahmin önizlemesi gösterilir; yazılan harfler anında büyük harfe çevrilir.
  /// Mod kapalıyken önerileri uygulama çubuğu verir ve klavye tahminleri
  /// kapalıdır. "Sonraki kelime" önerisi ayrı bir Ayarlar anahtarıyla değil,
  /// doğrudan bu bayrakla kontrol edilir — sözlük verisi notlardan otomatik
  /// üretildiğinden arka planda her zaman güncel tutulur.
  final bool isVardiyaRaporuEnabled;

  AppSettings({
    this.themeMode = ThemeMode.system,
    this.backgroundColor = Colors.black, // AMOLED Siyah varsayılan
    this.isTouchDrawingEnabled = false,
    this.autoLaunchOnSPenRemove = true,
    this.isVardiyaRaporuEnabled = false,
  });

  AppSettings copyWith({
    ThemeMode? themeMode,
    Color? backgroundColor,
    bool? isTouchDrawingEnabled,
    bool? autoLaunchOnSPenRemove,
    bool? isVardiyaRaporuEnabled,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      isTouchDrawingEnabled:
          isTouchDrawingEnabled ?? this.isTouchDrawingEnabled,
      autoLaunchOnSPenRemove:
          autoLaunchOnSPenRemove ?? this.autoLaunchOnSPenRemove,
      isVardiyaRaporuEnabled:
          isVardiyaRaporuEnabled ?? this.isVardiyaRaporuEnabled,
    );
  }
}

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() {
    _loadSettings();
    return AppSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();

    final themeIndex = prefs.getInt('themeMode') ?? ThemeMode.system.index;
    final colorValue =
        prefs.getInt('backgroundColor') ?? Colors.black.toARGB32();
    final touchDrawing = prefs.getBool('isTouchDrawingEnabled') ?? false;
    final autoLaunch = prefs.getBool('autoLaunchOnSPenRemove') ?? true;
    final vardiyaRaporu = prefs.getBool('isVardiyaRaporuEnabled') ?? false;

    state = AppSettings(
      themeMode: ThemeMode.values[themeIndex],
      backgroundColor: Color(colorValue),
      isTouchDrawingEnabled: touchDrawing,
      autoLaunchOnSPenRemove: autoLaunch,
      isVardiyaRaporuEnabled: vardiyaRaporu,
    );
  }

  Future<void> updateThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('themeMode', mode.index);
  }

  Future<void> updateBackgroundColor(Color color) async {
    state = state.copyWith(backgroundColor: color);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('backgroundColor', color.toARGB32());
  }

  Future<void> updateTouchDrawing(bool enabled) async {
    state = state.copyWith(isTouchDrawingEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isTouchDrawingEnabled', enabled);
  }

  Future<void> updateAutoLaunchOnSPenRemove(bool enabled) async {
    state = state.copyWith(autoLaunchOnSPenRemove: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('autoLaunchOnSPenRemove', enabled);
  }

  Future<void> updateVardiyaRaporuEnabled(bool enabled) async {
    state = state.copyWith(isVardiyaRaporuEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isVardiyaRaporuEnabled', enabled);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(() {
  return SettingsNotifier();
});
