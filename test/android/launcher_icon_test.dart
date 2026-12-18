import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Guards the launcher icon wiring: an adaptive icon (colour tile + vector
/// foreground + monochrome layer for Android 13 themed icons) on API 26+,
/// and exact-size legacy PNGs for Android 7.x (minSdk 24). Without the
/// adaptive icon, One UI shrinks the PNG into a white tile.
void main() {
  const res = 'android/app/src/main/res';

  test('adaptive icon wires background, foreground and monochrome', () {
    final xml = File('$res/mipmap-anydpi-v26/ic_launcher.xml');
    expect(xml.existsSync(), isTrue, reason: 'adaptive icon is missing');
    final content = xml.readAsStringSync();
    expect(content, contains('<adaptive-icon'));
    expect(content, contains('@color/ic_launcher_background'));
    expect(content, contains('@drawable/ic_launcher_foreground'));
    expect(content, contains('@drawable/ic_launcher_monochrome'));
  });

  test('foreground and monochrome are 108dp vectors', () {
    for (final name in ['ic_launcher_foreground', 'ic_launcher_monochrome']) {
      final file = File('$res/drawable/$name.xml');
      expect(file.existsSync(), isTrue, reason: '$name is missing');
      expect(
        file.readAsStringSync(),
        contains('android:viewportWidth="108"'),
        reason: '$name must use the 108dp adaptive-icon canvas',
      );
    }
  });

  test('legacy PNGs have exact density sizes', () {
    const sizes = {
      'mdpi': 48,
      'hdpi': 72,
      'xhdpi': 96,
      'xxhdpi': 144,
      'xxxhdpi': 192,
    };
    sizes.forEach((density, size) {
      final bytes = File(
        '$res/mipmap-$density/ic_launcher.png',
      ).readAsBytesSync();
      // PNG IHDR: width and height are big-endian u32 at bytes 16 and 20.
      final header = ByteData.sublistView(bytes, 16, 24);
      expect(
        [header.getUint32(0), header.getUint32(4)],
        [size, size],
        reason: '$density icon must be ${size}x$size',
      );
    });
  });

  test('legacy PNGs are the new mark, not the stock Flutter logo', () {
    // The stock Flutter icon is an 8-bit palette PNG (colour type 3); the
    // rendered mark is full RGBA (colour type 6) with an opaque tile.
    final bytes = File('$res/mipmap-xxxhdpi/ic_launcher.png').readAsBytesSync();
    expect(bytes[25], 6, reason: 'expected an RGBA render of the new mark');
  });

  test('manifest still points at the mipmap icon', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));
  });
}
