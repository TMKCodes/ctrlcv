/// Constants and small value types shared by the computer and the phone.
library;

const defaultPort = 47820;
const discoveryPort = 47821;
const maxTextBytes = 8 * 1024 * 1024;

/// Contents of the QR code shown on the computer.
class PairingInvite {
  PairingInvite({
    required this.pcId,
    required this.name,
    required this.fingerprint,
    required this.port,
    required this.hosts,
    required this.token,
  });

  final String pcId;
  final String name;
  final String fingerprint;
  final int port;
  final List<String> hosts;
  final String token;

  String encode() => Uri(
    scheme: 'ctrlcv',
    host: 'pair',
    queryParameters: {
      'i': pcId,
      'n': name,
      'f': fingerprint,
      'p': '$port',
      'h': hosts.join(','),
      't': token,
    },
  ).toString();

  /// Returns null if [text] is not a ctrlcv pairing code.
  static PairingInvite? tryParse(String text) {
    final uri = Uri.tryParse(text);
    if (uri == null || uri.scheme != 'ctrlcv' || uri.host != 'pair') {
      return null;
    }
    final q = uri.queryParameters;
    final port = int.tryParse(q['p'] ?? '');
    final hosts = (q['h'] ?? '').split(',').where((h) => h.isNotEmpty).toList();
    if (port == null ||
        hosts.isEmpty ||
        [q['i'], q['f'], q['t']].any((v) => v == null || v.isEmpty)) {
      return null;
    }
    return PairingInvite(
      pcId: q['i']!,
      name: q['n'] ?? 'Computer',
      fingerprint: q['f']!,
      port: port,
      hosts: hosts,
      token: q['t']!,
    );
  }
}

/// A computer the phone is paired with.
class PairedPc {
  PairedPc({
    required this.id,
    required this.name,
    required this.fingerprint,
    required this.port,
    required this.hosts,
    required this.token,
  });

  factory PairedPc.fromJson(Map<String, dynamic> j) => PairedPc(
    id: j['id'] as String,
    name: j['name'] as String,
    fingerprint: j['fingerprint'] as String,
    port: j['port'] as int,
    hosts: (j['hosts'] as List).cast<String>(),
    token: j['token'] as String,
  );

  final String id;
  final String name;
  final String fingerprint;
  final int port;
  final List<String> hosts;
  final String token;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'fingerprint': fingerprint,
    'port': port,
    'hosts': hosts,
    'token': token,
  };
}

/// A phone the computer is paired with. Only a hash of its token is stored.
class PairedPhone {
  PairedPhone({required this.id, required this.name, required this.tokenHash});

  factory PairedPhone.fromJson(Map<String, dynamic> j) => PairedPhone(
    id: j['id'] as String,
    name: j['name'] as String,
    tokenHash: j['tokenHash'] as String,
  );

  final String id;
  final String name;
  final String tokenHash;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'tokenHash': tokenHash,
  };
}

/// Something the computer has queued for a phone.
class OutboxItem {
  OutboxItem.text(this.id, String this.text)
    : path = null,
      name = null,
      size = 0;
  OutboxItem.file(
    this.id, {
    required String this.path,
    required String this.name,
    required this.size,
  }) : text = null;

  OutboxItem.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      text = j['text'] as String?,
      name = j['name'] as String?,
      size = j['size'] as int? ?? 0,
      path = null;

  final String id;
  final String? text;
  final String? name;
  final int size;

  /// Local path on the computer; never sent to the phone.
  final String? path;

  bool get isFile => name != null;

  Map<String, dynamic> toJson() => {
    'id': id,
    if (text != null) 'text': text,
    if (name != null) 'name': name,
    'size': size,
  };
}
