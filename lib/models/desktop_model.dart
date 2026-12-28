import 'dart:io';

import 'package:flutter/services.dart';

import '../core/hub.dart';
import '../core/identity.dart';
import '../core/platform.dart';
import '../core/protocol.dart';
import '../core/store.dart';
import 'app_model.dart';

class DesktopModel extends AppModel implements HubListener {
  DesktopModel._(this._store, Identity identity, Directory receiveDir) {
    hub = Hub(
      identity: identity,
      name: Platform.localHostname,
      receiveDir: receiveDir,
      phones: [
        for (final j in (_store['phones'] as List?) ?? const [])
          PairedPhone.fromJson(j as Map<String, dynamic>),
      ],
      listener: this,
    );
    _targetId = hub.phones.firstOrNull?.id;
  }

  static Future<DesktopModel> start(Store store, Directory receiveDir) async {
    final saved = store['identity'] as Map<String, dynamic>?;
    final identity = saved == null
        ? Identity.generate()
        : Identity.fromJson(saved);
    if (saved == null) store['identity'] = identity.toJson();
    final model = DesktopModel._(store, identity, receiveDir);
    await model.hub.start();
    return model;
  }

  final Store _store;
  late final Hub hub;
  String? _targetId;

  /// Files received in quick succession, put on the clipboard together.
  final _fileBatch = <String>[];
  DateTime _lastFile = DateTime(0);

  List<PairedPhone> get phones => hub.phones;
  PairedPhone? get target => phones.where((p) => p.id == _targetId).firstOrNull;

  set target(PairedPhone? phone) {
    _targetId = phone?.id;
    changed();
  }

  @override
  bool get isPaired => phones.isNotEmpty;
  @override
  bool get isConnected => target != null && hub.isOnline(target!.id);
  @override
  String get peerName => target?.name ?? 'Phone';

  @override
  void transmit(Entry e) {
    final to = target;
    if (to == null) {
      e
        ..status = EntryStatus.failed
        ..error = 'No phone is paired';
      return changed();
    }
    hub.send(
      to.id,
      e.isFile
          ? OutboxItem.file(e.id, path: e.path!, name: e.name!, size: e.size)
          : OutboxItem.text(e.id, e.text!),
    );
  }

  Future<void> unpair(PairedPhone phone) async {
    await hub.unpair(phone.id);
    for (final e in entries) {
      if (e.outgoing &&
          e.status == EntryStatus.waiting &&
          e.peer == phone.name) {
        e
          ..status = EntryStatus.failed
          ..error = 'Phone removed';
      }
    }
    _savePhones();
  }

  void _savePhones() {
    _store['phones'] = [for (final p in phones) p.toJson()];
    if (target == null) _targetId = phones.firstOrNull?.id;
    changed();
  }

  // --- HubListener ---

  @override
  void onPaired(PairedPhone phone) {
    _targetId = phone.id;
    _savePhones();
  }

  @override
  void onPresenceChanged() {
    // A phone can also remove itself.
    if (((_store['phones'] as List?)?.length ?? 0) != phones.length) {
      _savePhones();
    }
    changed();
  }

  @override
  void onTextReceived(PairedPhone from, String id, String text) {
    Clipboard.setData(ClipboardData(text: text));
    entries.add(
      Entry.text(text, outgoing: false, id: id, peer: from.name)
        ..status = EntryStatus.done,
    );
    changed();
  }

  @override
  void onFileStarted(PairedPhone from, String id, String name, int size) {
    // A retry reuses the id of the failed attempt.
    entries.removeWhere((e) => e.id == id);
    entries.add(
      Entry.file(name, outgoing: false, size: size, id: id, peer: from.name)
        ..status = EntryStatus.transferring,
    );
    changed();
  }

  @override
  void onFileProgress(String id, int received) {
    final e = entryById(id);
    if (e != null) setProgress(e, received);
  }

  @override
  void onFileReceived(String id, File file) {
    entryById(id)
      ?..status = EntryStatus.done
      ..path = file.path;
    final now = DateTime.now();
    if (now.difference(_lastFile).inSeconds > 5) _fileBatch.clear();
    _lastFile = now;
    _fileBatch.add(file.path);
    WindowsShell.copyFiles([..._fileBatch]);
    changed();
  }

  @override
  void onFileFailed(String id, Object error) {
    entryById(id)
      ?..status = EntryStatus.failed
      ..error = error is FileSystemException
          ? 'Could not save the file. Is the disk full?'
          : 'The transfer was cut off';
    changed();
  }

  @override
  void onDelivered(String itemId) {
    entryById(itemId)?.status = EntryStatus.done;
    changed();
  }
}
