import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/screens/home_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fullscreen: hide the system status and navigation bars so the web
  // views use the whole screen. Swiping from an edge temporarily reveals
  // them (sticky immersive), then they hide again.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(CodeviewApp(store: ServerStore()));
}

class CodeviewApp extends StatelessWidget {
  const CodeviewApp({super.key, required this.store});

  final ServerStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'codeview',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      // Follows the system: ThemeMode.system is the default, so the dark
      // theme applies when the device is in dark mode.
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: HomeScreen(store: store),
    );
  }
}
