import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ctrlcv/core/files.dart';
import 'package:ctrlcv/core/hub.dart';
import 'package:ctrlcv/core/identity.dart';
import 'package:ctrlcv/core/phone_link.dart';
import 'package:ctrlcv/core/protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Recorder implements HubListener {
  final texts = <String>[];
  final files = <File>[];
  final delivered = <String>[];
  final failed = <String>[];
  int progress = 0;
  PairedPhone? paired;

  @override
  void onPaired(PairedPhone phone) => paired = phone;
  @override
  void onPresenceChanged() {}
  @override
  void onTextReceived(PairedPhone from, String id, String text) =>
      texts.add(text);
  @override
  void onFileStarted(PairedPhone from, String id, String name, int size) {}
  @override
  void onFileProgress(String id, int received) => progress = received;
  @override
  void onFileReceived(String id, File file) => files.add(file);
  @override
  void onFileFailed(String id, Object error) => failed.add(id);
  @override
  void onDelivered(String itemId) => delivered.add(itemId);
}

void main() {
  final identity = Identity.generate();
  late Directory tmp;
  late _Recorder recorder;
  late Hub hub;

  final udpPort = 40000 + Random().nextInt(9000);

  Future<Hub> startHub({List<PairedPhone> phones = const []}) async {
    final h = Hub(
      identity: identity,
      name: 'Test PC',
      receiveDir: Directory(p.join(tmp.path, 'in')),
      phones: phones,
      listener: recorder,
    );
    await h.start(
      address: InternetAddress.loopbackIPv4,
      port: 0,
      udpPort: udpPort,
    );
    return h;
  }

  Future<PairingInvite> invite({String? fingerprint, String? token}) async {
    final i = await hub.createInvite();
    return PairingInvite(
      pcId: i.pcId,
      name: i.name,
      fingerprint: fingerprint ?? i.fingerprint,
      port: i.port,
      hosts: ['127.0.0.1'],
      token: token ?? i.token,
    );
  }

  Future<PhoneLink> pairedLink() async {
    final pc = await PhoneLink.pair(
      await invite(),
      phoneId: 'phone',
      phoneName: 'Pixel',
    );
    final link = PhoneLink(pc, udpPort: udpPort);
    addTearDown(link.close);
    return link;
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ctrlcv_test');
    recorder = _Recorder();
    hub = await startHub();
  });

  tearDown(() async {
    await hub.stop();
    await tmp.delete(recursive: true);
  });

  test('identity survives saving and loading', () {
    final copy = Identity.fromJson(
      jsonDecode(jsonEncode(identity)) as Map<String, dynamic>,
    );
    expect(copy.fingerprint, identity.fingerprint);
  });

  test('pairing code round-trips and rejects other codes', () async {
    final a = await hub.createInvite();
    final b = PairingInvite.tryParse(a.encode())!;
    expect(b.hosts, a.hosts);
    expect(b.token, a.token);
    expect(b.fingerprint, a.fingerprint);
    expect(PairingInvite.tryParse('https://example.com'), isNull);
    expect(PairingInvite.tryParse('ctrlcv://pair?p=1'), isNull);
  });

  test('sends text to the computer', () async {
    final link = await pairedLink();
    await link.sendText('a', 'Hyvää päivää 👋\nline two');
    expect(recorder.texts, ['Hyvää päivää 👋\nline two']);
    expect(recorder.paired!.name, 'Pixel');
  });

  test('a resent item is not delivered twice', () async {
    final link = await pairedLink();
    await link.sendText('same', 'x');
    await link.sendText('same', 'x');
    expect(recorder.texts, hasLength(1));
  });

  test('sends files, keeping both when names collide', () async {
    final link = await pairedLink();
    final bytes = List.generate(3000000, (i) => i * 7 % 256);
    final src = await File(p.join(tmp.path, 'src')).writeAsBytes(bytes);
    await link.sendFile('1', src, 'kesä kuva.jpg');
    await link.sendFile('2', src, 'kesä kuva.jpg');
    expect(recorder.files.map((f) => p.basename(f.path)), [
      'kesä kuva.jpg',
      'kesä kuva (1).jpg',
    ]);
    expect(await recorder.files.last.readAsBytes(), bytes);
    expect(recorder.progress, bytes.length);
  });

  test('a file name cannot escape the receive folder', () async {
    final link = await pairedLink();
    final src = await File(p.join(tmp.path, 'src')).writeAsString('x');
    await link.sendFile('1', src, r'..\..\../evil.txt');
    expect(p.dirname(recorder.files.single.path), hub.receiveDir.path);
  });

  test(
    'items for an offline phone wait, and leave once acknowledged',
    () async {
      final link = await pairedLink();
      final src = await File(p.join(tmp.path, 'doc.pdf')).writeAsString('PDF');
      hub.send('phone', OutboxItem.text('t', 'hello'));
      hub.send(
        'phone',
        OutboxItem.file('f', path: src.path, name: 'doc.pdf', size: 3),
      );

      var items = await (await link.connect()).take(2).toList();
      expect(items.map((i) => i.id), ['t', 'f']);
      final file = await link.download(
        items[1],
        Directory(p.join(tmp.path, 'ph')),
      );
      expect(await file.readAsString(), 'PDF');
      await link.acknowledge('t');
      expect(recorder.delivered, ['t']);

      // The unacknowledged file is offered again on the next connection.
      items = await (await link.connect()).take(1).toList();
      expect(items.single.id, 'f');
    },
  );

  test('items reach a connected phone immediately', () async {
    final link = await pairedLink();
    final first = (await link.connect()).first;
    hub.send('phone', OutboxItem.text('t', 'now'));
    expect((await first).text, 'now');
  });

  test('refuses a computer with another certificate', () async {
    final other = Identity.generate().fingerprint;
    await expectLater(
      PhoneLink.pair(
        await invite(fingerprint: other),
        phoneId: 'x',
        phoneName: 'x',
      ),
      throwsA(isA<LinkException>()),
    );
    expect(recorder.paired, isNull);
  });

  test('pairing codes are checked and work only once', () async {
    Future<void> attempt(PairingInvite i) =>
        PhoneLink.pair(i, phoneId: 'x', phoneName: 'x');
    await expectLater(
      attempt(await invite(token: 'wrong')),
      throwsA(isA<LinkException>()),
    );
    final good = await invite();
    await attempt(good);
    await expectLater(attempt(good), throwsA(isA<LinkException>()));
  });

  test('a removed phone is locked out', () async {
    final link = await pairedLink();
    await hub.unpair('phone');
    await expectLater(
      link.sendText('a', 'x'),
      throwsA(isA<UnpairedException>()),
    );
    await expectLater(link.connect(), throwsA(isA<UnpairedException>()));
    expect(recorder.texts, isEmpty);
  });

  test('finds the computer again after its address changes', () async {
    final link = await pairedLink();
    await link.sendText('a', 'before');
    final phones = hub.phones;
    final oldPort = hub.port;
    await hub.stop();
    // Hold the old port so the restarted hub must get a new one.
    final blocker = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      oldPort,
    );
    addTearDown(blocker.close);
    hub = await startHub(phones: phones);
    expect(hub.port, isNot(oldPort));
    await link.sendText('b', 'after');
    expect(recorder.texts, ['before', 'after']);
  });

  test('an interrupted transfer leaves nothing behind', () async {
    final dir = Directory(p.join(tmp.path, 'cut'));
    await expectLater(
      receiveFile(dir, 'a.bin', Stream.value([1, 2]), expectedSize: 5),
      throwsA(isA<HttpException>()),
    );
    expect(await dir.list().toList(), isEmpty);
  });

  test('cleans up file names', () {
    expect(safeFileName('/etc/passwd'), 'passwd');
    expect(safeFileName('..'), 'file');
    expect(safeFileName('CON.txt'), '_CON.txt');
    expect(safeFileName('a:b?.txt. '), 'a_b_.txt');
    expect(safeFileName('${'x' * 300}.jpeg'), endsWith('.jpeg'));
  });
}
