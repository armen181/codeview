import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/platform/app_theme.dart';
import 'package:codeview/screens/home_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fullscreen: hide the system status and navigation bars so the web
  // views use the whole screen. Swiping from an edge temporarily reveals
  // them (sticky immersive), then they hide again.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  await loadAppTheme(const SettingsStore());
  runApp(const CodeviewApp());
}

class CodeviewApp extends StatelessWidget {
  const CodeviewApp({super.key, this.store = const ServerStore(), this.home});

  final ServerStore store;

  /// Test seam: another first screen (else [HomeScreen]).
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: appTheme,
      builder: (context, themeMode, _) => MaterialApp(
        title: 'codeview',
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
          useMaterial3: true,
        ),
        themeMode: themeMode,
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.indigo,
            brightness: Brightness.dark,
          ),
          useMaterial3: true,
        ),
        home: home ?? HomeScreen(store: store),
      ),
    );
  }
}
