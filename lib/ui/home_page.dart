import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/platform.dart';
import '../core/protocol.dart';
import '../models/app_model.dart';
import '../models/desktop_model.dart';
import '../models/phone_model.dart';
import 'clipboard_reader.dart';
import 'entry_tile.dart';
import 'pairing.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.model});

  final AppModel model;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _dragging = false;

  AppModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    model.onNotice = _notice;
  }

  @override
  void dispose() {
    model.onNotice = null;
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _send() {
    if (_text.text.trim().isEmpty) return;
    model.sendText(_text.text);
    _text.clear();
    if (Platform.isWindows) _focus.requestFocus();
  }

  Future<void> _sendClipboard() async {
    final c = await readClipboard();
    if (c.files.isNotEmpty) {
      await model.sendFiles(c.files);
    } else if (c.text != null) {
      model.sendText(c.text!);
    } else {
      _notice('The clipboard is empty');
    }
  }

  /// Ctrl+V in the text box: text goes into the box, files are sent.
  Future<void> _paste() async {
    final c = await readClipboard();
    if (c.files.isNotEmpty) return model.sendFiles(c.files);
    if (c.text == null) return;
    final value = _text.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _text.value = value.replaced(
      TextRange(start: at.start, end: at.end),
      c.text!,
    );
  }

  Future<void> _pickFiles() async {
    try {
      final picked = await FilePicker.pickFiles();
      await model.sendFiles([
        for (final f in picked)
          if (f.path case final path?)
            (path: path, name: f.name)
          else
            await AndroidNative.importUri(f.uri.toString()),
      ]);
    } on PlatformException {
      _notice('Could not read the selected file');
    }
  }

  Future<void> _confirm(
    String title,
    String body,
    String action,
    Future<void> Function() run,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (ok ?? false) await run();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final body = Scaffold(
        appBar: AppBar(
          title: _title(context),
          actions: [_menu(), const SizedBox(width: 4)],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: model.isPaired ? _main(context) : _unpaired(context),
            ),
          ),
        ),
      );
      if (!Platform.isWindows) return body;
      return DropTarget(
        enable: model.isPaired,
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (d) {
          setState(() => _dragging = false);
          model.sendPaths(d.files.map((f) => f.path));
        },
        child: body,
      );
    },
  );

  Widget _title(BuildContext context) {
    final theme = Theme.of(context);
    if (!model.isPaired) return const Text('ctrlcv');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(model.peerName, style: theme.textTheme.titleMedium),
        Text(
          model.isConnected
              ? 'Connected'
              : Platform.isAndroid
              ? 'Looking for the computer…'
              : 'Phone not open. Items will wait for it.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _menu() {
    final m = model;
    return PopupMenuButton<void Function()>(
      tooltip: 'Menu',
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        if (m is DesktopModel) ...[
          if (m.phones.length > 1)
            for (final phone in m.phones)
              CheckedPopupMenuItem(
                checked: phone == m.target,
                value: () => m.target = phone,
                child: Text('Send to ${phone.name}'),
              ),
          PopupMenuItem(
            value: () => showInviteDialog(context, m),
            child: Text(m.isPaired ? 'Pair another phone' : 'Pair a phone'),
          ),
          PopupMenuItem(
            value: () async {
              await m.hub.receiveDir.create(recursive: true);
              await WindowsShell.open(m.hub.receiveDir.path);
            },
            child: const Text('Open received files'),
          ),
          PopupMenuItem(
            value: _toggleAutostart,
            child: const Text('Start with Windows…'),
          ),
          for (final phone in m.phones)
            PopupMenuItem(
              value: () => _confirm(
                'Remove ${phone.name}?',
                'It can no longer send to or receive from this computer until '
                    'you pair it again.',
                'Remove',
                () => m.unpair(phone),
              ),
              child: Text('Remove ${phone.name}'),
            ),
        ],
        if (m is PhoneModel && m.isPaired)
          PopupMenuItem(
            value: () => _confirm(
              'Unpair from ${m.peerName}?',
              'You need to scan a new code to connect again.',
              'Unpair',
              m.forget,
            ),
            child: const Text('Unpair'),
          ),
        PopupMenuItem(value: m.clear, child: const Text('Clear list')),
      ],
    );
  }

  Future<void> _toggleAutostart() async {
    final on = await WindowsShell.startsWithWindows();
    if (!mounted) return;
    await _confirm(
      on ? 'Stop starting with Windows?' : 'Start with Windows?',
      on
          ? 'You will need to open ctrlcv yourself before your phone can '
                'send to this computer.'
          : 'ctrlcv will start in the notification area when you sign in, '
                'ready to receive.',
      on ? 'Turn off' : 'Turn on',
      () async {
        try {
          await WindowsShell.setStartsWithWindows(!on);
          _notice(on ? 'Turned off' : 'ctrlcv will start with Windows');
        } on ProcessException {
          _notice('Windows did not allow the change');
        }
      },
    );
  }

  Widget _unpaired(BuildContext context) {
    final m = model;
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            m is DesktopModel ? 'Pair your phone' : 'Pair with your computer',
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            m is DesktopModel
                ? 'Open ctrlcv on your phone and scan this code. Both devices '
                      'need to be on the same network.'
                : 'Open ctrlcv on your computer and scan the code it shows. '
                      'Both devices need to be on the same network.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          if (m is DesktopModel)
            InviteCode(model: m)
          else
            FilledButton.icon(
              onPressed: _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan code'),
            ),
        ],
      ),
    );
  }

  Future<void> _scan() async {
    final invite = await Navigator.push<PairingInvite>(
      context,
      MaterialPageRoute(builder: (_) => const ScanPage()),
    );
    if (invite == null || !mounted) return;
    await runPairing(context, model as PhoneModel, invite);
  }

  Widget _main(BuildContext context) => Column(
    children: [
      Expanded(
        child: model.entries.isEmpty
            ? _empty(context)
            : ListView.separated(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                itemCount: model.entries.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final e = model.entries[model.entries.length - 1 - i];
                  return EntryTile(key: ValueKey(e.id), entry: e, model: model);
                },
              ),
      ),
      _composer(context),
    ],
  );

  Widget _empty(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        _dragging
            ? 'Drop to send'
            : Platform.isAndroid
            ? 'Send your clipboard below, or share from any app to ctrlcv. '
                  'Text lands on the computer\'s clipboard, ready to paste.'
            : 'Paste or drop something here to send it to your phone. What '
                  'your phone sends is copied for you, ready to paste.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );

  Widget _composer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final field = TextField(
      controller: _text,
      focusNode: _focus,
      autofocus: Platform.isWindows,
      minLines: 1,
      maxLines: 6,
      decoration: InputDecoration(
        hintText: _dragging ? 'Drop to send' : 'Type or paste',
        filled: true,
        fillColor: scheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(
            color: _dragging ? scheme.tertiary : scheme.outlineVariant,
          ),
        ),
        prefixIcon: IconButton(
          tooltip: 'Choose files',
          icon: const Icon(Icons.attach_file),
          onPressed: _pickFiles,
        ),
        suffixIcon: ValueListenableBuilder(
          valueListenable: _text,
          builder: (_, value, _) => IconButton(
            tooltip: 'Send',
            icon: const Icon(Icons.send),
            color: scheme.primary,
            onPressed: value.text.trim().isEmpty ? null : _send,
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (Platform.isWindows)
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): _send,
              },
              child: Actions(
                actions: {
                  PasteTextIntent: CallbackAction<PasteTextIntent>(
                    onInvoke: (_) => _paste(),
                  ),
                },
                child: field,
              ),
            )
          else
            field,
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _sendClipboard,
            icon: const Icon(Icons.content_paste_go),
            label: const Text('Send clipboard'),
          ),
        ],
      ),
    );
  }
}
