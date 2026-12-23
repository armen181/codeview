import 'package:flutter/material.dart';

import 'package:codeview/data/settings_store.dart';

/// Light, dark, or as the phone (Settings > Display): the theme of
/// codeview's own screens. The servers' pages follow the phone.
final ValueNotifier<ThemeMode> appTheme = ValueNotifier(ThemeMode.system);

/// Reads the choice; before the first frame, so nothing flashes.
Future<void> loadAppTheme(SettingsStore store) async {
  final name = await store.loadThemeMode();
  appTheme.value = ThemeMode.values.firstWhere(
    (m) => m.name == name,
    orElse: () => ThemeMode.system,
  );
}

Future<void> setAppTheme(SettingsStore store, ThemeMode mode) {
  appTheme.value = mode;
  return store.setThemeMode(mode.name);
}
