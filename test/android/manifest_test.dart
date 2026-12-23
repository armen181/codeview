import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a changed setting or a new keyboard does not restart the app', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final activity = manifest.substring(
      manifest.indexOf('android:name=".MainActivity"'),
      manifest.indexOf('</activity>'),
    );
    final handled = RegExp(
      'android:configChanges="([^"]*)"',
    ).firstMatch(activity)!.group(1)!.split('|');
    // Anything missing here makes Android start the activity anew: the open
    // pages reload, and a running dictation or terminal is lost.
    expect(
      handled,
      containsAll([
        'orientation', 'screenSize', 'smallestScreenSize', 'screenLayout', //
        'density', 'uiMode', 'locale', 'layoutDirection', 'fontScale',
        // A Bluetooth or USB keyboard, mouse or game controller.
        'keyboard', 'keyboardHidden', 'navigation',
        // Android's "Bold text".
        'fontWeightAdjustment',
      ]),
    );
  });
}
