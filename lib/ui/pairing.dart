import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/phone_link.dart';
import '../core/protocol.dart';
import '../models/desktop_model.dart';
import '../models/phone_model.dart';
import 'scanner.dart';

/// The computer's pairing code. It is only valid while on screen.
class InviteCode extends StatefulWidget {
  const InviteCode({super.key, required this.model});

  final DesktopModel model;

  @override
  State<InviteCode> createState() => _InviteCodeState();
}

class _InviteCodeState extends State<InviteCode> {
  late final Future<PairingInvite> _invite = widget.model.hub.createInvite();

  @override
  void dispose() {
    widget.model.hub.cancelInvite();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 280,
    child: FutureBuilder(
      future: _invite,
      builder: (_, snapshot) => snapshot.hasData
          ? QrImageView(
              data: snapshot.data!.encode(),
              backgroundColor: Colors.white,
              padding: const EdgeInsets.all(16),
              semanticsLabel: 'Pairing code',
            )
          : const SizedBox.shrink(),
    ),
  );
}

Future<void> showInviteDialog(BuildContext context, DesktopModel model) {
  final before = {...model.phones};
  void closeWhenPaired() {
    if (model.phones.any((p) => !before.contains(p)) && context.mounted) {
      model.removeListener(closeWhenPaired);
      Navigator.of(context).pop();
    }
  }

  model.addListener(closeWhenPaired);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Scan with ctrlcv on the phone'),
      content: InviteCode(model: model),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    ),
  ).whenComplete(() => model.removeListener(closeWhenPaired));
}

/// Camera view on the phone. Pops with the invite once a ctrlcv code is seen.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _found = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan the code on your computer')),
    body: Scanner((code) {
      if (_found) return;
      final invite = PairingInvite.tryParse(code);
      if (invite == null) return;
      _found = true;
      Navigator.pop(context, invite);
    }),
  );
}

Future<void> runPairing(
  BuildContext context,
  PhoneModel model,
  PairingInvite invite,
) async {
  final navigator = Navigator.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(child: Text('Connecting to ${invite.name}…')),
          ],
        ),
      ),
    ),
  );
  String? error;
  try {
    await model.pair(invite);
  } on LinkException catch (e) {
    error = e.message;
  } catch (_) {
    error = 'Pairing failed. Show a new code on the computer and try again.';
  }
  navigator.pop();
  if (error != null && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Could not pair'),
        content: Text(error!),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
