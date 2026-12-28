import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/platform.dart';
import '../models/app_model.dart';

String formatSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = ['kB', 'MB', 'GB', 'TB'];
  var value = bytes / 1000;
  var unit = 0;
  while (value >= 999.5 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return '${value.toStringAsFixed(value < 10 ? 1 : 0)} ${units[unit]}';
}

class EntryTile extends StatelessWidget {
  const EntryTile({super.key, required this.entry, required this.model});

  final Entry entry;
  final AppModel model;

  void _copyText() {
    Clipboard.setData(ClipboardData(text: entry.text!));
    model.onNotice?.call('Copied');
  }

  Future<void> _open() async {
    try {
      Platform.isAndroid
          ? await AndroidNative.open(entry.path!)
          : await WindowsShell.open(entry.path!);
    } on PlatformException catch (e) {
      model.onNotice?.call(e.message ?? 'Could not open the file');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final openable =
        entry.isFile &&
        entry.path != null &&
        entry.status == EntryStatus.done &&
        // The phone deletes its temporary copy after sending.
        !(Platform.isAndroid && entry.outgoing);
    final failed = entry.status == EntryStatus.failed;

    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: entry.isFile ? (openable ? _open : null) : _copyText,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.text?.trim() ?? entry.name!,
                      maxLines: entry.isFile ? 2 : 5,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: entry.isFile ? FontWeight.w600 : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _caption(context),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: failed ? scheme.error : muted,
                      ),
                    ),
                    if (entry.isFile &&
                        entry.status == EntryStatus.transferring) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: entry.progress,
                        color: scheme.tertiary,
                        backgroundColor: scheme.outlineVariant,
                      ),
                    ],
                  ],
                ),
              ),
              if (failed && entry.outgoing && model.isPaired)
                IconButton(
                  tooltip: 'Try again',
                  icon: const Icon(Icons.refresh),
                  onPressed: () {
                    entry.status = EntryStatus.waiting;
                    model.transmit(entry);
                    model.changed();
                  },
                )
              else if (!entry.isFile)
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: _copyText,
                )
              else if (openable && Platform.isWindows) ...[
                IconButton(
                  tooltip: 'Copy file',
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: () async {
                    if (await WindowsShell.copyFiles([entry.path!])) {
                      model.onNotice?.call('File copied');
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Show in folder',
                  icon: const Icon(Icons.folder_open_outlined),
                  onPressed: () => WindowsShell.reveal(entry.path!),
                ),
              ] else if (openable)
                IconButton(
                  tooltip: 'Open',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: _open,
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _caption(BuildContext context) {
    final peer = entry.peer ?? '';
    final status = switch (entry.status) {
      EntryStatus.waiting => 'Waiting for $peer. Open ctrlcv there to receive.',
      EntryStatus.transferring =>
        entry.outgoing ? 'Sending to $peer' : 'Receiving from $peer',
      EntryStatus.failed => entry.error ?? 'Failed',
      EntryStatus.done => entry.outgoing ? 'Sent to $peer' : 'From $peer',
    };
    return [
      status,
      if (entry.isFile && entry.size >= 0) formatSize(entry.size),
      if (entry.status == EntryStatus.done)
        TimeOfDay.fromDateTime(entry.time).format(context),
    ].join(' · ');
  }
}
