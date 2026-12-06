import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../core/updater.dart';
import '../theme.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.info, required this.updater});
  final UpdateInfo info;
  final FoxUpdater updater;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  double _progress = 0;
  bool _downloading = false;
  bool _cancelled = false;
  String _error = '';

  Future<void> _start() async {
    setState(() {
      _downloading = true;
      _error = '';
    });
    final File? file = await widget.updater.download(
      widget.info,
      onProgress: (double p) {
        if (mounted) setState(() => _progress = p);
      },
      isCancelled: () => _cancelled,
    );
    if (!mounted) return;
    setState(() => _downloading = false);
    if (file == null) {
      if (!_cancelled) setState(() => _error = 'دانلود کامل نشد. دوباره امتحان کن.');
      return;
    }
    await OpenFilex.open(file.path);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final String size = widget.info.sizeBytes > 0
        ? '${(widget.info.sizeBytes / 1048576).toStringAsFixed(1)} مگابایت'
        : '';
    return AlertDialog(
      backgroundColor: Fox.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: <Widget>[
          const Text('🦊', style: TextStyle(fontSize: 22)),
          const SizedBox(width: 8),
          Expanded(child: Text('نسخهٔ ${widget.info.tag} آمد')),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (size.isNotEmpty)
              Text(size, style: const TextStyle(color: Fox.muted, fontSize: 12)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                child: Text(
                  widget.info.notes.isEmpty ? 'بهبودها و رفع اشکال.' : widget.info.notes,
                  style: const TextStyle(fontSize: 13, height: 1.6),
                ),
              ),
            ),
            if (_downloading) ...<Widget>[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: _progress == 0 ? null : _progress,
                backgroundColor: Fox.surface2,
                color: Fox.primary,
              ),
              const SizedBox(height: 6),
              Text('${(_progress * 100).toStringAsFixed(0)}٪',
                  style: const TextStyle(color: Fox.muted, fontSize: 12)),
            ],
            if (_error.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Text(_error, style: const TextStyle(color: Fox.danger, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () {
            _cancelled = true;
            Navigator.of(context).pop();
          },
          child: const Text('بعداً', style: TextStyle(color: Fox.muted)),
        ),
        FilledButton(
          onPressed: _downloading ? null : _start,
          child: Text(Platform.isWindows ? 'دانلود و باز کردن' : 'دانلود و نصب'),
        ),
      ],
    );
  }
}