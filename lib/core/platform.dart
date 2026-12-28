import 'dart:io';

import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';

typedef LocalFile = ({String path, String name});

/// Content another Android app shared with ctrlcv.
typedef Shared = ({String? text, List<LocalFile> files});

/// Android features implemented in MainActivity.kt.
class AndroidNative {
  static const _channel = MethodChannel('ctrlcv/native');

  /// [callback] also gets the number of shared files that could not be read.
  static void onShared(void Function(Shared, int unreadable) callback) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'shared') return;
      final args = call.arguments as Map;
      callback(_shared(args), args['unreadable'] as int);
    });
    // Collect whatever launched the app before Dart was listening.
    _channel.invokeMethod<void>('ready');
  }

  static Shared _shared(Map<Object?, Object?> m) => (
    text: m['text'] as String?,
    files: [for (final f in m['files']! as List) _file(f as Map)],
  );

  static LocalFile _file(Map<Object?, Object?> m) =>
      (path: m['path']! as String, name: m['name']! as String);

  static Future<String> deviceName() async =>
      await _channel.invokeMethod<String>('deviceName') ?? 'Phone';

  /// Copies a content:// file into the cache so it can be read as a file.
  static Future<LocalFile> importUri(String uri) async => _file(
    (await _channel.invokeMethod<Map<Object?, Object?>>('importUri', uri))!,
  );

  /// Moves a file into the public Downloads/ctrlcv folder, returning its URI.
  static Future<String> saveToDownloads(File file, String name) async =>
      (await _channel.invokeMethod<String>('saveToDownloads', {
        'path': file.path,
        'name': name,
      }))!;

  static Future<void> open(String uri) => _channel.invokeMethod('open', uri);

  static Future<void> keepScreenOn(bool on) =>
      _channel.invokeMethod('keepScreenOn', on);
}

/// Windows shell features that need no plugin.
class WindowsShell {
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

  /// Puts files on the clipboard, ready to paste in Explorer.
  static Future<bool> copyFiles(List<String> paths) async {
    // The plugin adds to the clipboard without emptying it, which would leave
    // older text there for text fields to paste.
    await Clipboard.setData(const ClipboardData(text: ''));
    return Pasteboard.writeFiles(paths);
  }

  static Future<void> open(String path) =>
      Process.start('explorer.exe', [path]);

  static Future<void> reveal(String path) =>
      Process.start('explorer.exe', ['/select,', path]);

  static Future<bool> startsWithWindows() async {
    final r = await Process.run('reg', ['query', _runKey, '/v', 'ctrlcv']);
    return r.exitCode == 0;
  }

  static Future<void> setStartsWithWindows(bool on) async {
    final r = await Process.run(
      'reg',
      on
          ? [
              'add', _runKey, '/v', 'ctrlcv', '/t', 'REG_SZ', '/f', //
              '/d', '"${Platform.resolvedExecutable}" --hidden',
            ]
          : ['delete', _runKey, '/v', 'ctrlcv', '/f'],
    );
    if (r.exitCode != 0) throw ProcessException('reg', [], '${r.stderr}');
  }
}
