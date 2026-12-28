import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;

import '../core/platform.dart';

/// Whatever is on the clipboard: files, else text, else a picture as a file.
Future<Shared> readClipboard() async {
  if (Platform.isWindows) {
    final paths = await Pasteboard.files();
    if (paths.isNotEmpty) {
      return (
        text: null,
        files: [for (final x in paths) (path: x, name: p.basename(x))],
      );
    }
  }
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  if (text != null && text.isNotEmpty) {
    return (text: text, files: const <LocalFile>[]);
  }
  final Uint8List? image;
  try {
    image = await Pasteboard.image;
  } on Exception {
    return (text: null, files: const <LocalFile>[]);
  }
  if (image == null) return (text: null, files: const <LocalFile>[]);
  return (text: null, files: [await _saveAsPng(image)]);
}

Future<LocalFile> _saveAsPng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  codec.dispose();
  final now = DateTime.now();
  String two(int n) => '$n'.padLeft(2, '0');
  final name =
      'Pasted ${now.year}-${two(now.month)}-${two(now.day)} '
      '${two(now.hour)}.${two(now.minute)}.${two(now.second)}.png';
  final dir = await Directory.systemTemp.createTemp('ctrlcv');
  final file = File(p.join(dir.path, name));
  await file.writeAsBytes(png!.buffer.asUint8List());
  return (path: file.path, name: name);
}
