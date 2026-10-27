// Builds Nova's opaque app icon assets from a transparent source PNG.
//
// Usage (from the repo root):
//   dart run tool/nova_make_icons.dart <transparent-source.png>
//
// The source is scaled to [_contentScale] of the canvas and centred.
// - White background: assets/app_icon.png / app_icon_2.png, the inputs of
//   `dart run flutter_launcher_icons` for iOS, web and the in-app About logo
//   (iOS does not allow transparent app icons).
// - Transparent: the Android launcher icons and the Windows .ico files, which
//   this tool writes directly. flutter_launcher_icons would overwrite them
//   with the white version, so run it first and this tool afterwards.
import 'dart:io';

import 'package:image/image.dart' as img;

const int _size = 1024;
const double _contentScale = 0.88;

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/nova_make_icons.dart <source.png>');
    exit(64);
  }
  final src = img.decodePng(File(args.single).readAsBytesSync());
  if (src == null) {
    stderr.writeln('not a PNG: ${args.single}');
    exit(65);
  }

  final side = (_size * _contentScale).round();
  final scaled = img.copyResize(
    src.convert(numChannels: 4),
    width: side,
    height: side,
    interpolation: img.Interpolation.cubic,
  );
  final canvas = img.Image(width: _size, height: _size, numChannels: 4)
    ..clear(img.ColorRgba8(255, 255, 255, 255));
  final offset = (_size - side) ~/ 2;
  img.compositeImage(canvas, scaled, dstX: offset, dstY: offset);

  final png = img.encodePng(canvas);
  File('assets/app_icon.png').writeAsBytesSync(png);
  File('assets/app_icon_2.png').writeAsBytesSync(png);

  final clear = img.Image(width: _size, height: _size, numChannels: 4);
  img.compositeImage(clear, scaled, dstX: offset, dstY: offset);

  img.Image sized(img.Image from, int s) => img.copyResize(
    from,
    width: s,
    height: s,
    interpolation: img.Interpolation.average,
  );

  // Windows exe / taskbar / window icon and tray icon: multi-size, so
  // Windows picks a sharp frame.
  final ico = img.IcoEncoder().encodeImages([
    for (final s in const [16, 24, 32, 48, 64, 256]) sized(clear, s),
  ]);
  File('windows/runner/resources/app_icon.ico').writeAsBytesSync(ico);
  File('assets/app_icon.ico').writeAsBytesSync(ico);

  // Android: legacy launcher icons, and the adaptive icon's foreground layer
  // (108dp per density; ic_launcher.xml insets it by 16%). The adaptive
  // background colour ic_launcher_background is white in colors.xml:
  // launchers fill a transparent adaptive background with black.
  const res = 'android/app/src/main/res';
  const densities = {
    'mdpi': 1.0,
    'hdpi': 1.5,
    'xhdpi': 2.0,
    'xxhdpi': 3.0,
    'xxxhdpi': 4.0,
  };
  densities.forEach((name, scale) {
    File(
      '$res/mipmap-$name/ic_launcher.png',
    ).writeAsBytesSync(img.encodePng(sized(clear, (48 * scale).round())));
    File(
      '$res/drawable-$name/ic_launcher_foreground.png',
    ).writeAsBytesSync(img.encodePng(sized(clear, (108 * scale).round())));
  });

  // In-app mark (desktop title bar, Linux tray): transparent so it sits on
  // both light and dark title bars. assets/icons/kelivo.png stays untouched
  // because it is also the icon of upstream's Kelivo search/provider brand.
  final mark = img.copyResize(
    src.convert(numChannels: 4),
    width: 256,
    height: 256,
    interpolation: img.Interpolation.cubic,
  );
  File('assets/icons/nova.png').writeAsBytesSync(img.encodePng(mark));

  stdout.writeln(
    'wrote assets/app_icon.png, app_icon_2.png (white), app_icon.ico, '
    'windows/runner/resources/app_icon.ico, Android launcher icons '
    '(transparent), icons/nova.png',
  );
}
