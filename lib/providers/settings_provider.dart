import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  final ThemeMode themeMode;
  final Color backgroundColor;
  final bool isTouchDrawingEnabled;
  final bool autoLaunchOnSPenRemove;

  AppSettings({
    this.themeMode = ThemeMode.system,
    this.backgroundColor = const Color(0xFFFFF9C4), // Saman Sarısı as default
    this.isTouchDrawingEnabled = false,
    this.autoLaunchOnSPenRemove = true,
  });

  AppSettings copyWith({
    ThemeMode? themeMode,
    Color? backgroundColor,
    bool? isTouchDrawingEnabled,
    bool? autoLaunchOnSPenRemove,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      isTouchDrawingEnabled: isTouchDrawingEnabled ?? this.isTouchDrawingEnabled,
      autoLaunchOnSPenRemove: autoLaunchOnSPenRemove ?? this.autoLaunchOnSPenRemove,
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
    final colorValue = prefs.getInt('backgroundColor') ?? const Color(0xFFFFF9C4).toARGB32();
    final touchDrawing = prefs.getBool('isTouchDrawingEnabled') ?? false;
    final autoLaunch = prefs.getBool('autoLaunchOnSPenRemove') ?? true;

    state = AppSettings(
      themeMode: ThemeMode.values[themeIndex],
      backgroundColor: Color(colorValue),
      isTouchDrawingEnabled: touchDrawing,
      autoLaunchOnSPenRemove: autoLaunch,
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
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(() {
  return SettingsNotifier();
});
