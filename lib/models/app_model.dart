import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/identity.dart';
import '../core/platform.dart';

enum EntryStatus { waiting, transferring, done, failed }

/// One snippet or file in the list. Kept in memory only, so copied passwords
/// and the like are gone once the app closes.
class Entry {
  Entry.text(this.text, {required this.outgoing, String? id, this.peer})
    : id = id ?? randomToken(9),
      name = null,
      size = 0;

  Entry.file(
    String this.name, {
    required this.outgoing,
    required this.size,
    this.path,
    String? id,
    this.peer,
  }) : id = id ?? randomToken(9),
       text = null;

  final String id;
  final bool outgoing;
  final String? text;
  final String? name;
  final int size;
  final String? peer;
  final time = DateTime.now();

  /// Local file path, or a content URI for files saved on Android.
  String? path;
  EntryStatus status = EntryStatus.waiting;
  double progress = 0;
  String? error;

  bool get isFile => name != null;
}

/// What the main screen needs, whichever side it runs on.
abstract class AppModel extends ChangeNotifier {
  /// Oldest first.
  final entries = <Entry>[];

  /// Short feedback for a snackbar, e.g. "Copied".
  void Function(String message)? onNotice;

  bool get isPaired;
  bool get isConnected;
  String get peerName;

  void transmit(Entry entry);

  void sendText(String text) {
    if (text.trim().isEmpty) return;
    _add(Entry.text(text, outgoing: true, peer: peerName));
  }

  Future<void> sendFiles(Iterable<LocalFile> files) async {
    for (final f in files) {
      if (await FileSystemEntity.isDirectory(f.path)) {
        onNotice?.call('Folders cannot be sent. Zip "${f.name}" first.');
        continue;
      }
      try {
        final size = await File(f.path).length();
        _add(
          Entry.file(
            f.name,
            outgoing: true,
            size: size,
            path: f.path,
            peer: peerName,
          ),
        );
      } on FileSystemException {
        onNotice?.call('Could not read "${f.name}"');
      }
    }
  }

  Future<void> sendPaths(Iterable<String> paths) =>
      sendFiles([for (final x in paths) (path: x, name: p.basename(x))]);

  void _add(Entry entry) {
    entries.add(entry);
    notifyListeners();
    transmit(entry);
  }

  void clear() {
    entries.removeWhere(
      (e) => e.status == EntryStatus.done || e.status == EntryStatus.failed,
    );
    notifyListeners();
  }

  Entry? entryById(String id) => entries.where((e) => e.id == id).firstOrNull;

  void setProgress(Entry entry, int bytes) {
    final next = entry.size <= 0 ? 0.0 : bytes / entry.size;
    // Repaint at most a hundred times per file.
    if (next - entry.progress < 0.01 && next < 1) return;
    entry.progress = next;
    notifyListeners();
  }

  void changed() => notifyListeners();
}
