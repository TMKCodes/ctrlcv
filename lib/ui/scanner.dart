import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../core/scan.dart';

/// Shows the camera and reports the QR codes it sees. Pictures are read in
/// memory on this phone and never stored.
class Scanner extends StatefulWidget {
  const Scanner(this.onCode, {super.key});

  final ValueChanged<String> onCode;

  @override
  State<Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<Scanner> with WidgetsBindingObserver {
  CameraController? _camera;
  String? _error;
  bool _reading = false;

  /// Whether the app is in the background, where it must let go of the camera.
  bool _away = false;

  /// Goes up on every start and stop, so a slow start can tell it is outdated.
  int _run = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Not on "inactive": the question for camera access causes that too.
    final away = switch (state) {
      AppLifecycleState.hidden || AppLifecycleState.paused => true,
      AppLifecycleState.resumed => false,
      _ => _away,
    };
    if (away == _away) return;
    _away = away;
    away ? setState(_stop) : unawaited(_start());
  }

  void _stop() {
    _run++;
    final old = _camera;
    _camera = null;
    old?.dispose().ignore();
  }

  Future<void> _start() async {
    final mine = ++_run;
    CameraController? c;
    try {
      final all = await availableCameras();
      if (!mounted || mine != _run) return;
      c = CameraController(
        all.firstWhere(
          (d) => d.lensDirection == CameraLensDirection.back,
          orElse: () => all.first,
        ),
        // Pairing codes are dense, so small details count.
        ResolutionPreset.veryHigh,
        enableAudio: false,
        // Its first plane is the greyscale picture.
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await c.initialize();
      if (mounted && mine == _run) await c.startImageStream(_look);
      if (!mounted || mine != _run) return c.dispose().ignore();
      setState(() {
        _camera = c;
        _error = null;
      });
    } catch (e) {
      c?.dispose().ignore();
      if (!mounted || mine != _run) return;
      final denied =
          e is CameraException && e.code.startsWith('CameraAccessDenied');
      setState(
        () => _error = denied
            ? 'ctrlcv needs the camera to scan the code. Allow it in '
                  'Settings > Apps > ctrlcv > Permissions.'
            : 'The camera could not be started.',
      );
    }
  }

  Future<void> _look(CameraImage image) async {
    if (_reading || !mounted || _away) return;
    _reading = true;
    try {
      final grey = image.planes.first;
      final text = await _read(
        grey.bytes,
        image.width,
        image.height,
        grey.bytesPerRow,
      );
      if (text != null && mounted && !_away) widget.onCode(text);
      // Several tries a second are plenty, and the phone stays cool.
      await Future<void>.delayed(const Duration(milliseconds: 150));
    } finally {
      _reading = false;
    }
  }

  // Static, so that only the picture is copied to the other isolate.
  static Future<String?> _read(Uint8List grey, int w, int h, int stride) =>
      Isolate.run(() => readQr(grey, w, h, stride));

  @override
  Widget build(BuildContext context) {
    if (_error case final error?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(error, textAlign: TextAlign.center),
        ),
      );
    }
    final c = _camera;
    if (c == null) return const SizedBox.expand();
    // The size is given as the sensor lies, which is on its side.
    final size = c.value.previewSize!;
    final upright = MediaQuery.orientationOf(context) == Orientation.portrait;
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: upright ? size.shortestSide : size.longestSide,
          height: upright ? size.longestSide : size.shortestSide,
          child: CameraPreview(c),
        ),
      ),
    );
  }
}
