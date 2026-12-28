import 'dart:math';
import 'dart:typed_data';

import 'package:zxing2/qrcode.dart';

/// Reads a QR code from the middle square of a greyscale picture, which is the
/// part the person sees on screen. Null if there is none.
///
/// [stride] is the number of bytes from one row to the next.
///
/// A code seen at an angle is missed in up to a third of pictures, so this is
/// meant for a camera that keeps trying.
String? readQr(Uint8List grey, int width, int height, int stride) {
  final side = min(width, height);
  final left = (width - side) ~/ 2, top = (height - side) ~/ 2;
  final full = RGBLuminanceSource.crop(
    Int8List.sublistView(grey),
    stride,
    height,
    left,
    top,
    side,
    side,
  );
  // Different ways of telling dark from light, as each misses some codes the
  // others read. The usual one comes first.
  return _try(HybridBinarizer(full)) ??
      _try(HybridBinarizer(_half(grey, stride, left, top, side ~/ 2))) ??
      _try(GlobalHistogramBinarizer(full));
}

String? _try(Binarizer picture) {
  try {
    final hints = DecodeHints()..put(DecodeHintType.tryHarder);
    return QRCodeReader().decode(BinaryBitmap(picture), hints: hints).text;
  } catch (_) {
    // Nothing found, or something that only looked like a code. What the
    // camera sees is arbitrary, so no picture may be able to crash the app.
    return null;
  }
}

/// Half the size, which evens out noise and slightly crooked edges.
LuminanceSource _half(Uint8List grey, int stride, int left, int top, int n) {
  final out = Uint8List(n * n);
  for (var y = 0; y < n; y++) {
    var a = (top + 2 * y) * stride + left;
    for (var x = 0; x < n; x++, a += 2) {
      out[y * n + x] =
          (grey[a] + grey[a + 1] + grey[a + stride] + grey[a + stride + 1]) ~/
          4;
    }
  }
  return RGBLuminanceSource.crop(Int8List.sublistView(out), n, n, 0, 0, n, n);
}
