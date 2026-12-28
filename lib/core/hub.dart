import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'files.dart';
import 'identity.dart';
import 'protocol.dart';

/// Callbacks from [Hub]. Transfers are identified by the sender's item id.
abstract interface class HubListener {
  void onPaired(PairedPhone phone);
  void onPresenceChanged();
  void onTextReceived(PairedPhone from, String id, String text);
  void onFileStarted(PairedPhone from, String id, String name, int size);
  void onFileProgress(String id, int received);
  void onFileReceived(String id, File file);
  void onFileFailed(String id, Object error);
  void onDelivered(String itemId);
}

/// The computer's side: an HTTPS server that phones connect to.
///
/// Phones hold a WebSocket open while ctrlcv is on screen. Anything sent to a
/// phone that is not connected waits in its outbox until it is.
class Hub {
  Hub({
    required this.identity,
    required this.name,
    required this.receiveDir,
    required List<PairedPhone> phones,
    required this.listener,
  }) : _phones = [...phones];

  final Identity identity;
  final String name;
  final Directory receiveDir;
  final HubListener listener;

  final List<PairedPhone> _phones;
  final _sockets = <String, WebSocket>{};
  final _outbox = <String, List<OutboxItem>>{};
  final _seen = <String>[];

  HttpServer? _server;
  RawDatagramSocket? _udp;
  String? _pairingToken;

  List<PairedPhone> get phones => List.unmodifiable(_phones);
  int get port => _server!.port;
  bool isOnline(String phoneId) => _sockets.containsKey(phoneId);

  Future<void> start({
    InternetAddress? address,
    int port = defaultPort,
    int udpPort = discoveryPort,
  }) async {
    final bind = address ?? InternetAddress.anyIPv4;
    final context = identity.securityContext;
    try {
      _server = await HttpServer.bindSecure(bind, port, context);
    } on SocketException {
      // Port taken: use any free one. Phones find it through discovery.
      _server = await HttpServer.bindSecure(bind, 0, context);
    }
    _server!.listen(_handle, onError: (_) {});
    try {
      _udp = await RawDatagramSocket.bind(bind, udpPort);
      _udp!.listen(_answerDiscovery, onError: (_) {});
    } on SocketException {
      // Discovery only matters after the computer's address changes.
    }
  }

  Future<void> stop() async {
    _udp?.close();
    for (final s in _sockets.values.toList()) {
      unawaited(s.close());
    }
    await _server?.close(force: true);
  }

  // --- Pairing ---

  /// Creates a single-use invite. It replaces any earlier one.
  Future<PairingInvite> createInvite() async {
    final token = _pairingToken = randomToken(16);
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    return PairingInvite(
      pcId: identity.id,
      name: name,
      fingerprint: identity.fingerprint,
      port: port,
      hosts: [
        for (final i in interfaces)
          for (final a in i.addresses)
            if (!a.isLoopback && !a.isLinkLocal) a.address,
        '${Platform.localHostname}.local',
      ],
      token: token,
    );
  }

  void cancelInvite() => _pairingToken = null;

  Future<void> unpair(String phoneId) async {
    _phones.removeWhere((p) => p.id == phoneId);
    _outbox.remove(phoneId);
    await _sockets.remove(phoneId)?.close(WebSocketStatus.policyViolation);
    listener.onPresenceChanged();
  }

  // --- Sending to phones ---

  void send(String phoneId, OutboxItem item) {
    _outbox.putIfAbsent(phoneId, () => []).add(item);
    _sockets[phoneId]?.add(jsonEncode(item));
  }

  // --- Requests ---

  void _answerDiscovery(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final d = _udp?.receive();
    if (d == null) return;
    if (utf8.decode(d.data, allowMalformed: true) == 'ctrlcv1 ${identity.id}') {
      _udp!.send(
        utf8.encode('ctrlcv1 ${identity.id} $port'),
        d.address,
        d.port,
      );
    }
  }

  PairedPhone? _authenticate(HttpRequest r) {
    final header = r.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!header.startsWith('Bearer ')) return null;
    final hash = hashToken(header.substring(7));
    for (final p in _phones) {
      if (constantTimeEquals(p.tokenHash, hash)) return p;
    }
    return null;
  }

  Future<void> _handle(HttpRequest r) async {
    try {
      final path = r.uri.pathSegments;
      final route = '${r.method} ${path.isEmpty ? '' : path.first}';
      if (route == 'POST pair') return await _pair(r);

      final phone = _authenticate(r);
      if (phone == null) return await _reply(r, HttpStatus.unauthorized);

      switch (route) {
        case 'GET events':
          await _events(r, phone);
        case 'POST text':
          await _receiveText(r, phone);
        case 'POST file':
          await _receiveFile(r, phone);
        case 'GET outbox' when path.length == 2:
          await _serveFile(r, phone, path[1]);
        case 'DELETE outbox' when path.length == 2:
          final items = _outbox[phone.id];
          final before = items?.length ?? 0;
          items?.removeWhere((i) => i.id == path[1]);
          if ((items?.length ?? 0) < before) listener.onDelivered(path[1]);
          await _reply(r, HttpStatus.noContent);
        case 'DELETE pairing':
          await _reply(r, HttpStatus.noContent);
          await unpair(phone.id);
        default:
          await _reply(r, HttpStatus.notFound);
      }
    } catch (_) {
      try {
        await _reply(r, HttpStatus.internalServerError);
      } catch (_) {
        // The phone is already gone.
      }
    }
  }

  Future<void> _reply(HttpRequest r, int status, [Object? json]) async {
    r.response.statusCode = status;
    if (json != null) {
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(json));
    }
    await r.response.close();
  }

  /// Reads a request body as text, or returns null if it exceeds [limit].
  Future<String?> _body(HttpRequest r, int limit) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in r) {
      bytes.add(chunk);
      if (bytes.length > limit) return null;
    }
    return utf8.decode(bytes.takeBytes());
  }

  Future<void> _pair(HttpRequest r) async {
    final body = await _body(r, 4096);
    if (body == null) return _reply(r, HttpStatus.requestEntityTooLarge);
    final json = jsonDecode(body) as Map<String, dynamic>;
    final expected = _pairingToken;
    if (expected == null ||
        !constantTimeEquals(expected, json['token'] as String)) {
      return _reply(r, HttpStatus.forbidden);
    }
    _pairingToken = null;

    final secret = randomToken();
    final phone = PairedPhone(
      id: json['id'] as String,
      name: json['name'] as String,
      tokenHash: hashToken(secret),
    );
    _phones
      ..removeWhere((p) => p.id == phone.id)
      ..add(phone);
    await _reply(r, HttpStatus.ok, {'token': secret});
    listener.onPaired(phone);
  }

  Future<void> _events(HttpRequest r, PairedPhone phone) async {
    final socket = await WebSocketTransformer.upgrade(r);
    socket.pingInterval = const Duration(seconds: 10);
    final previous = _sockets[phone.id];
    _sockets[phone.id] = socket;
    unawaited(previous?.close());
    socket.listen(
      (_) {},
      onError: (_) {},
      onDone: () {
        if (_sockets[phone.id] == socket) {
          _sockets.remove(phone.id);
          listener.onPresenceChanged();
        }
      },
    );
    for (final item in _outbox[phone.id] ?? const <OutboxItem>[]) {
      socket.add(jsonEncode(item));
    }
    listener.onPresenceChanged();
  }

  /// True if this item already arrived. Phones resend when a reply gets lost.
  bool _alreadyReceived(String id) => _seen.contains(id);

  void _markReceived(String id) {
    _seen.add(id);
    if (_seen.length > 500) _seen.removeAt(0);
  }

  Future<void> _receiveText(HttpRequest r, PairedPhone phone) async {
    final id = r.headers.value('x-item-id') ?? randomToken(9);
    final text = await _body(r, maxTextBytes);
    if (text == null) return _reply(r, HttpStatus.requestEntityTooLarge);
    if (!_alreadyReceived(id)) {
      _markReceived(id);
      listener.onTextReceived(phone, id, text);
    }
    await _reply(r, HttpStatus.noContent);
  }

  Future<void> _receiveFile(HttpRequest r, PairedPhone phone) async {
    final id = r.headers.value('x-item-id') ?? randomToken(9);
    if (_alreadyReceived(id)) {
      await r.drain<void>();
      return _reply(r, HttpStatus.noContent);
    }
    final name = safeFileName(
      Uri.decodeComponent(r.headers.value('x-file-name') ?? 'file'),
    );
    final size = r.contentLength;
    listener.onFileStarted(phone, id, name, size);
    try {
      final file = await receiveFile(
        receiveDir,
        name,
        r,
        expectedSize: size < 0 ? null : size,
        onProgress: (n) => listener.onFileProgress(id, n),
      );
      _markReceived(id);
      listener.onFileReceived(id, file);
    } catch (e) {
      listener.onFileFailed(id, e);
      rethrow;
    }
    await _reply(r, HttpStatus.noContent);
  }

  Future<void> _serveFile(HttpRequest r, PairedPhone phone, String id) async {
    final item = _outbox[phone.id]?.where((i) => i.id == id).firstOrNull;
    final file = item?.path == null ? null : File(item!.path!);
    if (file == null || !await file.exists()) {
      return _reply(r, HttpStatus.notFound);
    }
    r.response.headers.contentType = ContentType.binary;
    r.response.contentLength = await file.length();
    await r.response.addStream(file.openRead());
    await r.response.close();
  }
}
