import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'files.dart';
import 'identity.dart';
import 'protocol.dart';

/// A failure with a message that can be shown to the user as is.
class LinkException implements Exception {
  const LinkException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The computer no longer accepts this phone's token.
class UnpairedException extends LinkException {
  const UnpairedException()
    : super('This phone was removed on the computer. Pair it again.');
}

typedef Endpoint = ({String host, int port});

/// The phone's side: finds the paired computer and exchanges items with it.
class PhoneLink {
  PhoneLink(this.pc, {this.udpPort = discoveryPort})
    : _http = _pinnedClient(pc.fingerprint);

  final PairedPc pc;
  final int udpPort;
  final HttpClient _http;

  Endpoint? _endpoint;
  Future<Endpoint>? _resolving;
  WebSocket? _socket;

  static const _connectTimeout = Duration(seconds: 4);

  // --- Pairing ---

  static Future<PairedPc> pair(
    PairingInvite invite, {
    required String phoneId,
    required String phoneName,
  }) async {
    final http = _pinnedClient(invite.fingerprint);
    try {
      final at = await _firstReachable([
        for (final h in invite.hosts) (host: h, port: invite.port),
      ], invite.fingerprint);
      if (at == null) {
        throw const LinkException(
          'Could not reach the computer. Check that both devices are on the '
          'same Wi-Fi and that Windows Firewall allows ctrlcv.',
        );
      }
      final request = await http.postUrl(_uri(at, '/pair'));
      request.write(
        jsonEncode({'token': invite.token, 'id': phoneId, 'name': phoneName}),
      );
      final response = await request.close();
      final body = await utf8.decodeStream(response);
      if (response.statusCode != HttpStatus.ok) {
        throw const LinkException(
          'This code has expired. Show a new one on the computer.',
        );
      }
      return PairedPc(
        id: invite.pcId,
        name: invite.name,
        fingerprint: invite.fingerprint,
        port: at.port,
        hosts: [at.host, ...invite.hosts.where((h) => h != at.host)],
        token: (jsonDecode(body) as Map<String, dynamic>)['token'] as String,
      );
    } finally {
      http.close(force: true);
    }
  }

  // --- Receiving ---

  /// Connects and yields everything the computer sends. The stream ends when
  /// the connection drops.
  Future<Stream<OutboxItem>> connect() async {
    final socket = await _withEndpoint((at) async {
      try {
        return await WebSocket.connect(
          _uri(at, '/events').replace(scheme: 'wss').toString(),
          headers: _auth,
          customClient: _http,
        );
      } on WebSocketException {
        // The upgrade was refused. Ask again plainly to learn why.
        await _check(await _send(at, 'GET', '/events'));
        rethrow;
      }
    });
    socket.pingInterval = const Duration(seconds: 10);
    _socket = socket;
    return socket.map(
      (m) =>
          OutboxItem.fromJson(jsonDecode(m as String) as Map<String, dynamic>),
    );
  }

  Future<void> disconnect() async => _socket?.close();

  Future<File> download(
    OutboxItem item,
    Directory dir, {
    void Function(int received)? onProgress,
  }) => _withEndpoint((at) async {
    final response = await _send(at, 'GET', '/outbox/${item.id}');
    if (response.statusCode == HttpStatus.notFound) {
      await response.drain<void>();
      throw const LinkException('The file no longer exists on the computer');
    }
    await _check(response, drain: false);
    return receiveFile(
      dir,
      item.name!,
      response,
      expectedSize: response.contentLength < 0 ? null : response.contentLength,
      onProgress: onProgress,
    );
  });

  /// Tells the computer that [itemId] arrived and can leave the outbox.
  Future<void> acknowledge(String itemId) => _withEndpoint(
    (at) async => _check(await _send(at, 'DELETE', '/outbox/$itemId')),
  );

  // --- Sending ---

  Future<void> sendText(String id, String text) {
    final bytes = utf8.encode(text);
    if (bytes.length > maxTextBytes) {
      throw const LinkException('That text is too long. Send it as a file.');
    }
    return _withEndpoint(
      (at) async => _check(
        await _send(
          at,
          'POST',
          '/text',
          headers: {'x-item-id': id},
          length: bytes.length,
          body: Stream.value(bytes),
        ),
      ),
    );
  }

  Future<void> sendFile(
    String id,
    File file,
    String name, {
    void Function(int sent)? onProgress,
  }) => _withEndpoint((at) async {
    var sent = 0;
    await _check(
      await _send(
        at,
        'POST',
        '/file',
        headers: {'x-item-id': id, 'x-file-name': Uri.encodeComponent(name)},
        length: await file.length(),
        body: file.openRead().map((chunk) {
          sent += chunk.length;
          onProgress?.call(sent);
          return chunk;
        }),
      ),
    );
  });

  Future<void> unpair() => _withEndpoint(
    (at) async => _check(await _send(at, 'DELETE', '/pairing')),
  );

  void close() {
    unawaited(_socket?.close());
    _http.close(force: true);
  }

  // --- Plumbing ---

  Map<String, String> get _auth => {
    HttpHeaders.authorizationHeader: 'Bearer ${pc.token}',
  };

  Future<HttpClientResponse> _send(
    Endpoint at,
    String method,
    String path, {
    Map<String, String> headers = const {},
    int length = 0,
    Stream<List<int>>? body,
  }) async {
    final request = await _http.openUrl(method, _uri(at, path));
    _auth.forEach(request.headers.set);
    headers.forEach(request.headers.set);
    request.contentLength = length;
    if (body != null) await request.addStream(body);
    return request.close();
  }

  Future<void> _check(HttpClientResponse r, {bool drain = true}) async {
    final ok = r.statusCode >= 200 && r.statusCode < 300;
    if (drain || !ok) await r.drain<void>();
    if (r.statusCode == HttpStatus.unauthorized) {
      throw const UnpairedException();
    }
    if (!ok) throw const LinkException('The computer could not save this');
  }

  /// Runs [action] against the computer's last known address, and once more
  /// after looking it up again if the connection fails.
  Future<T> _withEndpoint<T>(Future<T> Function(Endpoint) action) async {
    final known = _endpoint;
    if (known != null) {
      try {
        return await action(known);
      } on IOException {
        if (_endpoint == known) _endpoint = null;
      }
    }
    final at = await (_resolving ??= _resolve().whenComplete(
      () => _resolving = null,
    ));
    try {
      return await action(at);
    } on IOException {
      throw LinkException('Lost the connection to ${pc.name}');
    }
  }

  Future<Endpoint> _resolve() async {
    final found =
        await _firstReachable([
          for (final h in pc.hosts) (host: h, port: pc.port),
        ], pc.fingerprint) ??
        await _discover();
    if (found == null) throw LinkException('Cannot reach ${pc.name}');
    return _endpoint = found;
  }

  /// Asks the local network where the computer is now. The answer is not
  /// trusted: the certificate check still decides who we talk to.
  Future<Endpoint?> _discover() async {
    final udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final candidates = <Endpoint>{};
    final prefix = 'ctrlcv1 ${pc.id}';
    try {
      udp.broadcastEnabled = true;
      udp.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = udp.receive();
        if (d == null) return;
        final reply = utf8.decode(d.data, allowMalformed: true);
        if (!reply.startsWith('$prefix ')) return;
        final port = int.tryParse(reply.substring(prefix.length + 1));
        if (port != null) candidates.add((host: d.address.address, port: port));
      }, onError: (_) {});
      final targets = {'255.255.255.255', '127.0.0.1'};
      for (final i in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      )) {
        for (final a in i.addresses) {
          targets.add(
            '${a.address.substring(0, a.address.lastIndexOf('.'))}.255',
          );
        }
      }
      for (var attempt = 0; attempt < 3 && candidates.isEmpty; attempt++) {
        for (final t in targets) {
          try {
            udp.send(utf8.encode(prefix), InternetAddress(t), udpPort);
          } on SocketException {
            // No route on this interface.
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } finally {
      udp.close();
    }
    return _firstReachable(candidates.toList(), pc.fingerprint);
  }

  static Uri _uri(Endpoint at, String path) =>
      Uri(scheme: 'https', host: at.host, port: at.port, path: path);

  /// Tries every address at once and returns the first that proves to be the
  /// computer with [fingerprint].
  static Future<Endpoint?> _firstReachable(
    List<Endpoint> candidates,
    String fingerprint,
  ) {
    final result = Completer<Endpoint?>();
    var left = candidates.length;
    if (left == 0) return Future.value();
    for (final c in candidates) {
      _connectPinned(c.host, c.port, fingerprint)
          .then((socket) {
            socket.destroy();
            if (!result.isCompleted) result.complete(c);
          })
          .catchError((_) {})
          .whenComplete(() {
            if (--left == 0 && !result.isCompleted) result.complete(null);
          });
    }
    return result.future;
  }

  /// Opens a TLS connection and checks the certificate against [fingerprint]
  /// before anything, including our token, is written to it.
  static Future<SecureSocket> _connectPinned(
    String host,
    int port,
    String fingerprint,
  ) async {
    final socket = await SecureSocket.connect(
      host,
      port,
      timeout: _connectTimeout,
      context: SecurityContext(withTrustedRoots: false),
      onBadCertificate: (c) => fingerprintOf(c.der) == fingerprint,
    ).timeout(_connectTimeout + const Duration(seconds: 2));
    final cert = socket.peerCertificate;
    if (cert == null || fingerprintOf(cert.der) != fingerprint) {
      socket.destroy();
      throw const HandshakeException('Unexpected certificate');
    }
    return socket;
  }

  static HttpClient _pinnedClient(String fingerprint) => HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, _, _) async => ConnectionTask.fromSocket(
      _connectPinned(uri.host, uri.port, fingerprint),
      () {},
    );
}
