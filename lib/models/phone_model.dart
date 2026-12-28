import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/identity.dart';
import '../core/phone_link.dart';
import '../core/platform.dart';
import '../core/protocol.dart';
import '../core/store.dart';
import 'app_model.dart';

class PhoneModel extends AppModel with WidgetsBindingObserver {
  PhoneModel._(this._store, this._cache);

  static Future<PhoneModel> start(Store store) async {
    final model = PhoneModel._(store, await getTemporaryDirectory());
    final saved = store['pc'] as Map<String, dynamic>?;
    if (saved != null) model._link = PhoneLink(PairedPc.fromJson(saved));
    WidgetsBinding.instance.addObserver(model);
    AndroidNative.onShared((shared, unreadable) {
      if (!model.isPaired) {
        model.onNotice?.call('Pair with your computer first, then share again');
        return;
      }
      if (unreadable > 0) {
        model.onNotice?.call(
          unreadable == 1
              ? 'Could not read the shared file'
              : 'Could not read $unreadable of the shared files',
        );
      }
      if (shared.files.isNotEmpty) {
        model.sendFiles(shared.files);
      } else if (shared.text != null) {
        model.sendText(shared.text!);
      }
    });
    unawaited(model._listen());
    return model;
  }

  final Store _store;
  final Directory _cache;
  PhoneLink? _link;
  bool _connected = false;
  bool _foreground = true;
  int _session = 0;
  int _transfers = 0;
  final _handled = <String>{};

  @override
  bool get isPaired => _link != null;
  @override
  bool get isConnected => _connected;
  @override
  String get peerName => _link?.pc.name ?? 'Computer';

  // --- Pairing ---

  Future<void> pair(PairingInvite invite) async {
    var id = _store['phoneId'] as String?;
    if (id == null) _store['phoneId'] = id = randomToken(9);
    final pc = await PhoneLink.pair(
      invite,
      phoneId: id,
      phoneName: await AndroidNative.deviceName(),
    );
    _store['pc'] = pc.toJson();
    _link?.close();
    _link = PhoneLink(pc);
    changed();
    unawaited(_listen());
  }

  Future<void> forget() async {
    final link = _link;
    if (link == null) return;
    _drop();
    try {
      await link.unpair();
    } on LinkException {
      // Not reachable: the phone can still be removed on the computer.
    } finally {
      link.close();
    }
  }

  void _drop() {
    _session++;
    _link = null;
    _connected = false;
    _store['pc'] = null;
    changed();
  }

  // --- Receiving ---

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android freezes apps in the background. Hang up cleanly so the computer
    // keeps new items queued instead of sending them into the void.
    if (state == AppLifecycleState.paused) {
      _foreground = false;
      _session++;
      _connected = false;
      _link?.disconnect();
      changed();
    } else if (state == AppLifecycleState.resumed && !_foreground) {
      _foreground = true;
      unawaited(_listen());
    }
  }

  /// Stays connected while the app is on screen.
  Future<void> _listen() async {
    final session = ++_session;
    var delay = 1;
    while (_link != null && session == _session) {
      final link = _link!;
      try {
        final items = await link.connect();
        if (session != _session) return;
        _connected = true;
        delay = 1;
        changed();
        await for (final item in items) {
          unawaited(_receive(link, item));
        }
      } on UnpairedException catch (e) {
        if (session != _session) return;
        _drop();
        link.close();
        onNotice?.call(e.message);
        return;
      } catch (_) {
        // Computer asleep or out of range: try again shortly.
      }
      if (session != _session) return;
      _connected = false;
      changed();
      await Future<void>.delayed(Duration(seconds: delay));
      if (delay < 8) delay *= 2;
    }
  }

  Future<void> _receive(PhoneLink link, OutboxItem item) async {
    // Offered again after a reconnect, before our acknowledgement got through.
    if (!_handled.add(item.id)) {
      if (entryById(item.id)?.status != EntryStatus.transferring) {
        await link.acknowledge(item.id).catchError((_) {});
      }
      return;
    }
    entries.removeWhere((e) => e.id == item.id);
    final entry = item.isFile
        ? Entry.file(
            item.name!,
            outgoing: false,
            size: item.size,
            id: item.id,
            peer: link.pc.name,
          )
        : Entry.text(
            item.text!,
            outgoing: false,
            id: item.id,
            peer: link.pc.name,
          );
    entries.add(entry..status = EntryStatus.transferring);
    changed();
    try {
      if (item.isFile) {
        final file = await _busy(
          () => link.download(
            item,
            Directory(p.join(_cache.path, 'incoming')),
            onProgress: (n) => setProgress(entry, n),
          ),
        );
        entry.path = await AndroidNative.saveToDownloads(
          file,
          p.basename(file.path),
        );
      } else {
        await Clipboard.setData(ClipboardData(text: item.text!));
        onNotice?.call('Copied from ${link.pc.name}');
      }
      entry.status = EntryStatus.done;
      changed();
    } catch (e) {
      // Still in the computer's outbox, so it is offered again on reconnect.
      _handled.remove(item.id);
      entry
        ..status = EntryStatus.failed
        ..error = e is LinkException ? e.message : 'Could not save the file';
      changed();
      return;
    }
    await link.acknowledge(item.id).catchError((_) {});
  }

  // --- Sending ---

  @override
  Future<void> transmit(Entry e) async {
    final link = _link;
    if (link == null) return;
    e
      ..status = EntryStatus.transferring
      ..progress = 0
      ..error = null;
    changed();
    try {
      if (e.isFile) {
        final file = File(e.path!);
        await _busy(
          () => link.sendFile(
            e.id,
            file,
            e.name!,
            onProgress: (n) => setProgress(e, n),
          ),
        );
        // Shared and picked files are temporary copies.
        if (p.isWithin(_cache.path, file.path)) await file.delete();
      } else {
        await link.sendText(e.id, e.text!);
      }
      e.status = EntryStatus.done;
    } catch (err) {
      e
        ..status = EntryStatus.failed
        ..error = err is LinkException ? err.message : 'Could not send this';
    }
    changed();
  }

  /// Keeps the screen on during [transfer] so Android does not suspend it.
  Future<T> _busy<T>(Future<T> Function() transfer) async {
    if (_transfers++ == 0) unawaited(AndroidNative.keepScreenOn(true));
    try {
      return await transfer();
    } finally {
      if (--_transfers == 0) unawaited(AndroidNative.keepScreenOn(false));
    }
  }
}
