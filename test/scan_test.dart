import 'dart:math';
import 'dart:typed_data';

import 'package:ctrlcv/core/protocol.dart';
import 'package:ctrlcv/core/scan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// What a camera would see: [text] as a code, turned by [angle], seen at a
/// slant, blurred, in uneven light and with noise.
(Uint8List, int, int, int) photo(
  String text, {
  double angle = 0,
  double slant = 0,
  double size = 520,
  int blur = 0,
  double shade = 0,
  int noise = 0,
}) {
  const w = 1280, h = 720, stride = 1344;
  final code = QrImage(
    QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.L),
  );
  final n = code.moduleCount;
  final random = Random(1);
  final plain = Float64List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final dx = x - w / 2, dy = y - h / 2;
      final depth = 1 / (1 + slant * dx / size);
      final u = (dx * cos(angle) + dy * sin(angle)) * depth / size + .5;
      final v = (dy * cos(angle) - dx * sin(angle)) * depth / size + .5;
      final col = (u * n).floor(), row = (v * n).floor();
      final dark =
          col >= 0 && row >= 0 && col < n && row < n && code.isDark(row, col);
      plain[y * w + x] = (dark ? 45 : 225) * (1 - shade * x / w);
    }
  }
  final out = Uint8List(stride * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0.0;
      var count = 0;
      for (var j = max(0, y - blur); j <= min(h - 1, y + blur); j++) {
        for (var i = max(0, x - blur); i <= min(w - 1, x + blur); i++) {
          sum += plain[j * w + i];
          count++;
        }
      }
      final grain = noise == 0 ? 0 : random.nextInt(2 * noise + 1) - noise;
      out[y * stride + x] = (sum / count + grain).round().clamp(0, 255);
    }
  }
  return (out, w, h, stride);
}

String? read((Uint8List, int, int, int) p) => readQr(p.$1, p.$2, p.$3, p.$4);

/// Whether [text] is read within a second of holding the phone, which is
/// never quite still.
bool scans(
  String text, {
  double angle = 0,
  double slant = 0,
  double size = 520,
  int blur = 0,
  double shade = 0,
  int noise = 0,
}) {
  final hand = Random(3);
  double shake(double by) => (hand.nextDouble() * 2 - 1) * by;
  for (var i = 0; i < 6; i++) {
    final p = photo(
      text,
      angle: angle + shake(.04),
      slant: slant + shake(.02),
      size: size * (1 + shake(.03)),
      blur: blur,
      shade: shade,
      noise: noise,
    );
    if (read(p) == text) return true;
  }
  return false;
}

void main() {
  // As long as a real code from a computer with several networks.
  final invite = PairingInvite(
    pcId: 'q7Zk3vR1sT9uW2xY',
    name: 'A name that is rather long',
    fingerprint: '0123456789abcdef' * 4,
    port: 47820,
    hosts: ['192.168.100.101', '172.16.100.102', '10.100.100.103'],
    token: 'Zm9vYmFyYmF6cXV4Zm9vYmFyYmF6cXV4',
  ).encode();

  test('reads an invite as a camera sees it', () {
    final seen = {
      'straight': scans(invite),
      'small': scans(invite, size: 380),
      'upside down': scans(invite, angle: pi),
      'on its side': scans(invite, angle: pi / 2),
      'crooked': scans(invite, angle: .3),
      'slanted': scans(invite, slant: .15),
      'blurred': scans(invite, blur: 2),
      'in shadow': scans(invite, shade: .7),
      'grainy': scans(invite, noise: 35),
      'all of it': scans(
        invite,
        angle: .12,
        slant: .08,
        blur: 1,
        shade: .4,
        noise: 15,
      ),
    };
    expect([
      for (final MapEntry(:key, :value) in seen.entries)
        if (!value) key,
    ], isEmpty);
  });

  test('finds nothing where there is no code, without failing', () {
    final random = Random(2);
    final static = Uint8List.fromList(
      List.generate(640 * 480, (_) => random.nextInt(256)),
    );
    expect(readQr(static, 640, 480, 640), isNull);
    expect(readQr(Uint8List(640 * 480), 640, 480, 640), isNull);
    // A code cut off by the edge.
    expect(read(photo(invite, size: 1100)), isNull);
  });

  test('copes with a last row that is not padded', () {
    final (grey, w, h, stride) = photo(invite);
    final short = Uint8List.sublistView(grey, 0, stride * (h - 1) + w);
    expect(readQr(short, w, h, stride), invite);
    expect(readQr(Uint8List(3 * 5), 5, 3, 5), isNull);
  });
}
