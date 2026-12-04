import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core_bridge/models.dart';
import '../../state/app_controller.dart';

/// Dedicated ".vc & Subscriptions" studio accessed from the Shield icon on the left rail.
class ProfilesVCView extends StatefulWidget {
  final AppController controller;

  const ProfilesVCView({super.key, required this.controller});

  @override
  State<ProfilesVCView> createState() => _ProfilesVCViewState();
}

class _ProfilesVCViewState extends State<ProfilesVCView> {
  int _subTab = 0; // 0 = .vc Export, 1 = Subscriptions

  // Subscriptions
  final _subNameCtrl = TextEditingController();
  final _subUrlCtrl = TextEditingController();
  bool _subLoading = false;
  String? _subFeedback;

  // .vc Export & Lock
  final _authorCtrl = TextEditingController(text: 'V2connect Provider');
  final _bannerCtrl = TextEditingController(text: 'Welcome! Fast V2connect Tunnel.');
  final _passCtrl = TextEditingController();
  final _hwidCtrl = TextEditingController();
  final _expiryHoursCtrl = TextEditingController(text: '24');
  bool _isLocked = true;
  bool _allowEditAuth = false;
  bool _allowEditSNI = true;
  String _exportedUri = '';
  String _exportedBase64 = '';
  String? _vcFeedback;

  @override
  void dispose() {
    _subNameCtrl.dispose();
    _subUrlCtrl.dispose();
    _authorCtrl.dispose();
    _bannerCtrl.dispose();
    _passCtrl.dispose();
    _hwidCtrl.dispose();
    _expiryHoursCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final divider = Theme.of(context).dividerColor;
    return Column(
      children: [
        Container(
          height: 50,
          padding: const EdgeInsets.only(left: 16, right: 12),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: divider))),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  '.vc & Subscriptions',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              SegmentedButton<int>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 8)),
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
                segments: const [
                  ButtonSegment(value: 0, label: Text('.vc')),
                  ButtonSegment(value: 1, label: Text('Subs')),
                ],
                selected: {_subTab},
                onSelectionChanged: (s) => setState(() => _subTab = s.first),
              ),
            ],
          ),
        ),
        Expanded(
          child: _subTab == 0 ? _buildVCExportTab() : _buildSubscriptionsTab(),
        ),
      ],
    );
  }

  Widget _buildVCExportTab() {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final active = c.activeProfile;

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 84),
      children: [
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                active != null
                    ? 'SEAL ACTIVE CONFIG: ${active.name}'
                    : 'NO ACTIVE CONFIG SELECTED',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _authorCtrl,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(
                  labelText: 'Creator / Provider Alias',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _bannerCtrl,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(
                  labelText: 'Banner / Welcome Note',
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
                        labelText: 'Password',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 96,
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
                style: const TextStyle(fontSize: 12, fontFamily: 'Consolas'),
                decoration: InputDecoration(
                  labelText: 'Lock to HWID (optional)',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: 'Insert this device HWID',
                    icon: const Icon(Icons.fingerprint, size: 17),
                    onPressed: () => _hwidCtrl.text = c.hwid,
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
                    label: const Text('Lock Secrets', style: TextStyle(fontSize: 11)),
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
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                  ),
                  onPressed: c.isCoreReady && active != null && !active.isLockedVC
                      ? _handleExport
                      : null,
                  icon: const Icon(Icons.enhanced_encryption, size: 16),
                  label: const Text('Seal Encrypted .vc Config'),
                ),
              ),
              if (_exportedUri.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: _handleSaveVCFile,
                      icon: const Icon(Icons.save_alt, size: 14),
                      label: const Text('Save .vc', style: TextStyle(fontSize: 11.5)),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () => _showQRDialog(_exportedUri),
                      icon: const Icon(Icons.qr_code_2, size: 14),
                      label: const Text('QR Code', style: TextStyle(fontSize: 11.5)),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _exportedUri));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(duration: Duration(seconds: 1), content: Text('vc:// copied')),
                        );
                      },
                      icon: const Icon(Icons.copy, size: 14),
                      label: const Text('Copy URI', style: TextStyle(fontSize: 11.5)),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () {
                        final added = c.importFromText(_exportedUri);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(seconds: 2),
                            content: Text('Added locked card "${added.name}" to Home!'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.add_card, size: 14),
                      label: const Text('Test on Home', style: TextStyle(fontSize: 11.5)),
                    ),
                  ],
                ),
              ],
              if (_vcFeedback != null) ...[
                const SizedBox(height: 8),
                Text(_vcFeedback!, style: TextStyle(color: cs.secondary, fontSize: 11.5)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSubscriptionsTab() {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 84),
      children: [
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ADD SUBSCRIPTION URL',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _subNameCtrl,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(
                  labelText: 'Subscription Name',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _subUrlCtrl,
                style: const TextStyle(fontSize: 12, fontFamily: 'Consolas'),
                decoration: const InputDecoration(
                  labelText: 'https://example.com/sub',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                  ),
                  onPressed: c.isCoreReady && !_subLoading ? _handleAddSub : null,
                  icon: Icon(_subLoading ? Icons.sync : Icons.cloud_download_outlined, size: 16),
                  label: Text(_subLoading ? 'Fetching...' : 'Fetch & Import Nodes'),
                ),
              ),
              if (_subFeedback != null) ...[
                const SizedBox(height: 8),
                Text(_subFeedback!, style: TextStyle(color: cs.secondary, fontSize: 12)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        for (int i = 0; i < c.subscriptions.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _Card(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.subscriptions[i].name,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${c.subscriptions[i].nodeCount} nodes • ${c.subscriptions[i].lastUpdated}',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF8B949E)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _subLoading ? null : () => _handleRefreshSub(c.subscriptions[i]),
                    icon: const Icon(Icons.refresh, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: () => c.deleteSubscription(i),
                    icon: const Icon(Icons.delete_outline, size: 18),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  void _handleExport() {
    try {
      final hrs = int.tryParse(_expiryHoursCtrl.text.trim()) ?? 0;
      final res = widget.controller.exportActiveToVC(
        author: _authorCtrl.text.trim(),
        bannerNote: _bannerCtrl.text.trim(),
        password: _passCtrl.text,
        isLocked: _isLocked,
        allowEditAuth: _allowEditAuth,
        allowEditSNI: _allowEditSNI,
        allowedHWID: _hwidCtrl.text.trim(),
        expiresInHours: hrs,
      );
      setState(() {
        _exportedUri = res['vc_uri'] ?? '';
        _exportedBase64 = res['vc_base64'] ?? '';
        _vcFeedback = 'Sealed encrypted .vc config.';
      });
    } catch (e) {
      setState(() => _vcFeedback = 'Export failed: $e');
    }
  }

  Future<void> _handleSaveVCFile() async {
    if (_exportedBase64.isEmpty) return;
    final path = await widget.controller.saveVCBytesToDisk(_exportedBase64);
    if (!mounted || path == null) return;
    setState(() => _vcFeedback = 'Saved -> $path');
  }

  Future<void> _handleAddSub() async {
    setState(() {
      _subLoading = true;
      _subFeedback = null;
    });
    try {
      final count = await widget.controller.addAndRefreshSubscription(
        _subNameCtrl.text,
        _subUrlCtrl.text,
      );
      setState(() {
        _subFeedback = 'Imported $count profiles to Home!';
        _subNameCtrl.clear();
        _subUrlCtrl.clear();
      });
    } catch (e) {
      setState(() => _subFeedback = 'Fetch failed: ${e.toString().replaceFirst("Exception: ", "")}');
    } finally {
      if (mounted) setState(() => _subLoading = false);
    }
  }

  Future<void> _handleRefreshSub(SubscriptionItem sub) async {
    setState(() => _subLoading = true);
    try {
      final count = await widget.controller.refreshSubscription(sub);
      setState(() => _subFeedback = 'Updated "${sub.name}" ($count nodes)');
    } catch (e) {
      setState(() => _subFeedback = 'Refresh failed: $e');
    } finally {
      if (mounted) setState(() => _subLoading = false);
    }
  }

  void _showQRDialog(String data) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Share .vc QR Code', style: TextStyle(fontSize: 15)),
        content: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SizedBox(
            width: 210,
            height: 210,
            child: QrImageView(
              data: data,
              version: QrVersions.auto,
              backgroundColor: Colors.white,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Theme.of(context).dividerColor),
      ),
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    );
  }
}
