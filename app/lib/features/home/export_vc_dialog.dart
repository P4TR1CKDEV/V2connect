import 'package:material_ui/material_ui.dart';

import '../../core_bridge/models.dart';
import '../../state/app_controller.dart';

/// Dedicated modal to export any profile (VLESS, VMess, Trojan, SSH, DNSTT, etc.)
/// into a standalone encrypted `.vc` config file on disk.
Future<void> showExportVCFileDialog(
  BuildContext context,
  AppController controller,
  V2Profile profile,
) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _ExportVCFileDialog(
      controller: controller,
      profile: profile,
    ),
  );
}

class _ExportVCFileDialog extends StatefulWidget {
  final AppController controller;
  final V2Profile profile;

  const _ExportVCFileDialog({
    required this.controller,
    required this.profile,
  });

  @override
  State<_ExportVCFileDialog> createState() => _ExportVCFileDialogState();
}

class _ExportVCFileDialogState extends State<_ExportVCFileDialog> {
  final _authorCtrl = TextEditingController(text: 'V2connect');
  final _bannerCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _hwidCtrl = TextEditingController();
  final _expiryHoursCtrl = TextEditingController(text: '0');

  bool _isLocked = true;
  bool _allowEditSNI = true;
  bool _allowEditAuth = false;
  String? _status;

  @override
  void dispose() {
    _authorCtrl.dispose();
    _bannerCtrl.dispose();
    _passCtrl.dispose();
    _hwidCtrl.dispose();
    _expiryHoursCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveFile() async {
    final c = widget.controller;
    final idx = c.profiles.indexWhere((p) => p.id == widget.profile.id);
    if (idx >= 0 && idx != c.selectedProfileIndex) {
      c.selectProfile(idx);
    }

    try {
      final hrs = int.tryParse(_expiryHoursCtrl.text.trim()) ?? 0;
      final res = c.exportActiveToVC(
        author: _authorCtrl.text.trim(),
        bannerNote: _bannerCtrl.text.trim(),
        password: _passCtrl.text,
        isLocked: _isLocked,
        allowEditAuth: _allowEditAuth,
        allowEditSNI: _allowEditSNI,
        allowedHWID: _hwidCtrl.text.trim(),
        expiresInHours: hrs,
      );
      final saved = await c.saveVCBytesToDisk(
        res['vc_base64']!,
        suggestedName: widget.profile.name,
      );
      if (!mounted) return;
      if (saved != null) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text('Exported .vc config -> $saved'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Export failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Export .vc File (${widget.profile.protocol.toUpperCase()})',
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 300,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Config: ${widget.profile.name}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _authorCtrl,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(
                  labelText: 'Author / Creator',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _bannerCtrl,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(
                  labelText: 'Notes / Startup Message',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _passCtrl,
                      obscureText: true,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Password (opt)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: _expiryHoursCtrl,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Exp (h)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _hwidCtrl,
                style: const TextStyle(fontSize: 11.5, fontFamily: 'Consolas'),
                decoration: InputDecoration(
                  labelText: 'HWID Lock (optional)',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: 'Insert this device HWID',
                    icon: const Icon(Icons.fingerprint, size: 17),
                    onPressed: () => _hwidCtrl.text = widget.controller.hwid,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    selected: _isLocked,
                    label: const Text('Lock Config', style: TextStyle(fontSize: 11)),
                    onSelected: (v) => setState(() => _isLocked = v),
                  ),
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    selected: _allowEditSNI,
                    label: const Text('Open SNI', style: TextStyle(fontSize: 11)),
                    onSelected: (v) => setState(() => _allowEditSNI = v),
                  ),
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    selected: _allowEditAuth,
                    label: const Text('Open Auth', style: TextStyle(fontSize: 11)),
                    onSelected: (v) => setState(() => _allowEditAuth = v),
                  ),
                ],
              ),
              if (_status != null) ...[
                const SizedBox(height: 8),
                Text(_status!, style: TextStyle(color: cs.error, fontSize: 11.5)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('CANCEL'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: cs.primary,
            foregroundColor: cs.onPrimary,
          ),
          onPressed: _saveFile,
          icon: const Icon(Icons.save_alt, size: 16),
          label: const Text('Save .vc File'),
        ),
      ],
    );
  }
}
