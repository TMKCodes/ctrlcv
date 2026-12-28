import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:basic_utils/basic_utils.dart' hide Digest;
import 'package:crypto/crypto.dart';

/// Random URL-safe string with [bytes] bytes of entropy.
String randomToken([int bytes = 32]) {
  final r = Random.secure();
  return base64Url
      .encode(List.generate(bytes, (_) => r.nextInt(256)))
      .replaceAll('=', '');
}

String hashToken(String token) => sha256.convert(utf8.encode(token)).toString();

/// Compares two strings without revealing through timing where they differ.
bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

String fingerprintOf(List<int> der) =>
    base64Url.encode(sha256.convert(der).bytes).replaceAll('=', '');

/// The computer's long-lived TLS identity. The phone learns [fingerprint] from
/// the QR code and refuses to talk to any other certificate afterwards.
class Identity {
  Identity({required this.id, required this.certPem, required this.keyPem});

  factory Identity.generate() {
    final pair = CryptoUtils.generateEcKeyPair();
    final private = pair.privateKey as ECPrivateKey;
    final csr = X509Utils.generateEccCsrPem(
      {'CN': 'ctrlcv'},
      private,
      pair.publicKey as ECPublicKey,
    );
    return Identity(
      id: randomToken(9),
      certPem: X509Utils.generateSelfSignedCertificate(
        private,
        csr,
        36500,
        serialNumber: '${DateTime.now().millisecondsSinceEpoch}',
      ),
      keyPem: CryptoUtils.encodeEcPrivateKeyToPem(private),
    );
  }

  factory Identity.fromJson(Map<String, dynamic> j) => Identity(
    id: j['id'] as String,
    certPem: j['cert'] as String,
    keyPem: j['key'] as String,
  );

  final String id;
  final String certPem;
  final String keyPem;

  late final String fingerprint = fingerprintOf(
    base64.decode(
      certPem
          .split('\n')
          .where((l) => !l.startsWith('-----'))
          .map((l) => l.trim())
          .join(),
    ),
  );

  SecurityContext get securityContext => SecurityContext()
    ..useCertificateChainBytes(utf8.encode(certPem))
    ..usePrivateKeyBytes(utf8.encode(keyPem));

  Map<String, dynamic> toJson() => {'id': id, 'cert': certPem, 'key': keyPem};
}
