import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_controller.dart';

/// NetMod-style centered "Host to IP" quick popup dialog.
Future<void> showHostToIPDialog(BuildContext context, AppController controller) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _HostToIPDialog(controller: controller),
  );
}

class _HostToIPDialog extends StatefulWidget {
  final AppController controller;
  const _HostToIPDialog({required this.controller});

  @override
  State<_HostToIPDialog> createState() => _HostToIPDialogState();
}

class _HostToIPDialogState extends State<_HostToIPDialog> {
  final _hostCtrl = TextEditingController();
  final _ipCtrl = TextEditingController();
  bool _resolving = false;
  String? _error;

  @override
  void dispose() {
    _hostCtrl.dispose();
    _ipCtrl.dispose();
    super.dispose();
  }

  Future<void> _resolve() async {
    final host = _hostCtrl.text.trim();
    if (host.isEmpty) return;
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final res = await widget.controller.resolveHost(host);
      if (!mounted) return;
      setState(() {
        _ipCtrl.text = res.ipv4.isNotEmpty ? res.ipv4.join(', ') : res.primary;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text(
        'Host to IP',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _hostCtrl,
              autofocus: true,
              onSubmitted: (_) => _resolve(),
              decoration: InputDecoration(
                hintText: 'Hostname',
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ipCtrl,
              readOnly: true,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
              decoration: InputDecoration(
                hintText: 'IP Address',
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
                suffixIcon: _ipCtrl.text.isNotEmpty
                    ? IconButton(
                        tooltip: 'Copy IP',
                        icon: const Icon(Icons.copy, size: 16),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _ipCtrl.text));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              duration: Duration(seconds: 1),
                              content: Text('IP copied'),
                            ),
                          );
                        },
                      )
                    : null,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: cs.error, fontSize: 11.5),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('CANCEL', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
        ),
        TextButton(
          onPressed: _resolving ? null : _resolve,
          child: Text(
            _resolving ? 'RESOLVING...' : 'RESOLVE',
            style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
