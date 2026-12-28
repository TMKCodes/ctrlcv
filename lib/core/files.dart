import 'dart:io';

import 'package:path/path.dart' as p;

final _illegal = RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
  caseSensitive: false,
);

/// Turns a name received from the other device into a plain file name that
/// cannot escape the target folder and is valid on Windows and Android.
String safeFileName(String raw) {
  var name = raw.split(RegExp(r'[/\\]')).last.replaceAll(_illegal, '_').trim();
  name = name.replaceAll(RegExp(r'[. ]+$'), '');
  if (name.isEmpty) return 'file';
  if (_reserved.hasMatch(name)) name = '_$name';
  if (name.length > 150) {
    var ext = p.extension(name);
    if (ext.length > 20) ext = '';
    name = String.fromCharCodes(name.runes.take(120)) + ext;
  }
  return name;
}

/// Writes [data] into [dir] under a safe, unused name based on [rawName].
/// The file only appears under its final name once it is complete.
Future<File> receiveFile(
  Directory dir,
  String rawName,
  Stream<List<int>> data, {
  int? expectedSize,
  void Function(int received)? onProgress,
}) async {
  await dir.create(recursive: true);
  final name = safeFileName(rawName);
  final part = File(
    p.join(dir.path, '.${DateTime.now().microsecondsSinceEpoch}.part'),
  );
  try {
    var received = 0;
    final sink = part.openWrite();
    try {
      await sink.addStream(
        data.map((chunk) {
          received += chunk.length;
          onProgress?.call(received);
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
    if (expectedSize != null && received != expectedSize) {
      throw const HttpException('The transfer was cut off');
    }
    // Reserve the name first so parallel transfers cannot overwrite each other.
    var target = File(p.join(dir.path, name));
    for (var i = 1; ; i++) {
      try {
        await target.create(exclusive: true);
        break;
      } on PathExistsException {
        target = File(
          p.join(
            dir.path,
            '${p.basenameWithoutExtension(name)} ($i)${p.extension(name)}',
          ),
        );
      }
    }
    return await part.rename(target.path);
  } catch (_) {
    try {
      await part.delete();
    } on FileSystemException {
      // Nothing was written.
    }
    rethrow;
  }
}
