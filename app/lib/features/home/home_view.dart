import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../state/app_controller.dart';
import '../editor/config_editor_screen.dart';
import 'export_vc_dialog.dart';

/// NetMod-inspired Home screen: Profile Cards list with left selection bar,
/// Live Speed Sparkline + Session Timer, Search/Filter, Duplicate/Reorder,
/// Full delete (including last config), Backup/Restore, and .vc Export/Import.
class HomeView extends StatefulWidget {
  final AppController controller;
  final VoidCallback onOpenExportVC;
  final VoidCallback? onOpenIPGeo;

  const HomeView({
    super.key,
    required this.controller,
    required this.onOpenExportVC,
    this.onOpenIPGeo,
  });

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  bool _showSearch = false;
  final _searchCtrl = TextEditingController();
  String _query = '';

  static const _protocolMenuItems = [
    ('vmess', 'VMess', 'CORE'),
    ('vless', 'VLess', 'CORE'),
    ('socks', 'Socks', 'CORE'),
    ('trojan', 'Trojan', 'CORE'),
    ('shadowsocks', 'Shadowsocks', 'CORE'),
    ('hysteria2', 'Hysteria2', 'CORE'),
    ('wireguard', 'WireGuard', 'CORE'),
    ('raw_json', 'JSON Config', 'CORE'),
    ('ssh', 'SSH', 'NATIVE'),
    ('dnstt', 'DNSTT + SSH', 'NATIVE'),
    ('udpcustom', 'UDP Custom', 'NATIVE'),
  ];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final status = controller.status;
    final stats = controller.stats;
    final isConnected = status.isConnected;

    final q = _query.trim().toLowerCase();
    final visibleIndices = <int>[];
    for (int i = 0; i < controller.profiles.length; i++) {
      final p = controller.profiles[i];
      if (q.isEmpty ||
          p.name.toLowerCase().contains(q) ||
          p.address.toLowerCase().contains(q) ||
          p.protocol.toLowerCase().contains(q) ||
          p.protocolBadge.toLowerCase().contains(q)) {
        visibleIndices.add(i);
      }
    }

    return Column(
      children: [
        // NetMod Home App Bar (Title + Search + Add Protocol + QR + Overflow Menu)
        Container(
          height: 50,
          padding: const EdgeInsets.only(left: 16, right: 2),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Theme.of(context).dividerColor),
            ),
          ),
          child: Row(
            children: [
              const Text(
                'Home',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              IconButton(
                tooltip: _showSearch ? 'Close Search' : 'Search Configs',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _showSearch ? Icons.search_off_rounded : Icons.search_rounded,
                  size: 20,
                ),
                onPressed: () {
                  setState(() {
                    _showSearch = !_showSearch;
                    if (!_showSearch) {
                      _searchCtrl.clear();
                      _query = '';
                    }
                  });
                },
              ),
              // Add Config Protocol Picker
              PopupMenuButton<String>(
                tooltip: 'Add Config',
                icon: const Icon(Icons.note_add_outlined, size: 20),
                onSelected: (proto) {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ConfigEditorScreen(
                        controller: controller,
                        protocol: proto,
                      ),
                    ),
                  );
                },
                itemBuilder: (_) => [
                  for (final item in _protocolMenuItems)
                    PopupMenuItem<String>(
                      value: item.$1,
                      height: 40,
                      child: Row(
                        children: [
                          Text(item.$2, style: const TextStyle(fontSize: 13.5)),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: item.$3 == 'CORE'
                                  ? const Color(0xFF00E5A0).withValues(alpha: 0.2)
                                  : const Color(0xFF38BDF8).withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              item.$3,
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: item.$3 == 'CORE'
                                    ? const Color(0xFF00E5A0)
                                    : const Color(0xFF38BDF8),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              // Quick QR Share Button
              IconButton(
                tooltip: 'Share Active Config QR',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.qr_code_2_rounded, size: 20),
                onPressed: controller.isCoreReady && controller.activeProfile != null
                    ? () => _showQuickQR(context)
                    : null,
              ),
              // NetMod Overflow Menu
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                onSelected: (action) => _handleMenuAction(context, action),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'clipboard',
                    child: Text('Import From Clipboard'),
                  ),
                  PopupMenuItem(
                    value: 'file',
                    child: Text('Import From File (.vc)'),
                  ),
                  PopupMenuItem(
                    value: 'export_vc',
                    child: Text('Export Active as .vc'),
                  ),
                  PopupMenuItem(
                    value: 'ping_all',
                    child: Text('Ping to all servers'),
                  ),
                  PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'backup_export',
                    child: Text('Backup All Configs (.json)'),
                  ),
                  PopupMenuItem(
                    value: 'backup_import',
                    child: Text('Restore Backup (.json)'),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Optional collapsible search bar
        if (_showSearch)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            color: cs.surfaceContainerHighest.withValues(alpha: 0.22),
            child: TextField(
              controller: _searchCtrl,
              autofocus: true,
              style: const TextStyle(fontSize: 12.5),
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Filter by name, host, or protocol...',
                prefixIcon: const Icon(Icons.search, size: 17),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ),

        // Live Speed Sparkline + Session Timer Card when connected, or Ready Strip when idle
        if (isConnected)
          _LiveTelemetryCard(
            controller: controller,
            onTapExitIP: widget.onOpenIPGeo,
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: status.state == 'error' ? cs.error : cs.outline,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Ready • ${_modeShort(controller.settings.mode)} • ${controller.profiles.length} config${controller.profiles.length == 1 ? "" : "s"}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'Consolas',
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                if (stats.downloadBytes > 0 || stats.uploadBytes > 0)
                  Text(
                    'Last ↓${_fmt(stats.downloadBytes)}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'Consolas',
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),

        if (controller.lastActionError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: cs.error.withValues(alpha: 0.14),
            child: Text(
              controller.lastActionError!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: cs.error),
            ),
          ),

        if (controller.lastBanner != null && controller.lastBanner!.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: cs.secondary.withValues(alpha: 0.14),
            child: Text(
              controller.lastBanner!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: cs.secondary),
            ),
          ),

        // Profile Cards List or Empty State
        Expanded(
          child: visibleIndices.isEmpty
              ? _buildEmptyState(context, isFiltered: q.isNotEmpty)
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 112),
                  itemCount: visibleIndices.length,
                  itemBuilder: (context, idx) =>
                      _buildProfileCard(context, visibleIndices[idx]),
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context, {required bool isFiltered}) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isFiltered ? Icons.search_off_rounded : Icons.folder_open_rounded,
              size: 40,
              color: cs.onSurfaceVariant.withValues(alpha: 0.55),
            ),
            const SizedBox(height: 10),
            Text(
              isFiltered ? 'No matching configs' : 'No configs yet',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              isFiltered
                  ? 'Try another search term or clear the filter.'
                  : 'Tap 📄+ above to create a config, or import from clipboard / .vc file.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            if (!isFiltered) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _handleMenuAction(context, 'clipboard'),
                    icon: const Icon(Icons.content_paste_go_rounded, size: 16),
                    label: const Text('Clipboard', style: TextStyle(fontSize: 12)),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                    ),
                    onPressed: () => _handleMenuAction(context, 'file'),
                    icon: const Icon(Icons.file_open_outlined, size: 16),
                    label: const Text('Open .vc', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProfileCard(BuildContext context, int index) {
    final controller = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final p = controller.profiles[index];
    final selected = index == controller.selectedProfileIndex;
    final pingMs = controller.profileLatencies[p.id];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: cs.surface,
        elevation: selected ? 3 : 1,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected
                ? cs.primary.withValues(alpha: 0.55)
                : Theme.of(context).dividerColor,
          ),
        ),
        child: InkWell(
          onTap: () => controller.selectProfile(index),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // NetMod-style vertical left accent indicator bar
                Container(
                  width: 5,
                  color: selected ? cs.primary : cs.outline.withValues(alpha: 0.45),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                    child: Row(
                      children: [
                        // Left: Remarks + Host:Port (or "Locked")
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Row(
                                children: [
                                  if (p.isLockedVC)
                                    const Padding(
                                      padding: EdgeInsets.only(right: 4),
                                      child: Icon(Icons.lock_outline, size: 13),
                                    ),
                                  Expanded(
                                    child: Text(
                                      p.displayEndpoint,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        // Right: Edit (unlocked) + Delete (ALWAYS available!) + Card Actions + Badge
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!p.isLockedVC)
                                  InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => ConfigEditorScreen(
                                            controller: controller,
                                            protocol: p.protocol,
                                            existing: p,
                                            editIndex: index,
                                          ),
                                        ),
                                      );
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.edit_rounded,
                                        size: 17,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () => controller.deleteProfile(index),
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(
                                      Icons.delete_rounded,
                                      size: 17,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  tooltip: 'Config options',
                                  padding: EdgeInsets.zero,
                                  icon: Icon(
                                    Icons.more_horiz_rounded,
                                    size: 17,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  onSelected: (act) {
                                    switch (act) {
                                      case 'copy_uri':
                                        try {
                                          final link = controller.formatShareURI(p);
                                          Clipboard.setData(ClipboardData(text: link));
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                              duration: Duration(seconds: 1),
                                              content: Text('Share link copied to clipboard'),
                                            ),
                                          );
                                        } catch (e) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                e.toString().replaceFirst('Exception: ', ''),
                                              ),
                                            ),
                                          );
                                        }
                                        break;
                                      case 'export_vc':
                                        showExportVCFileDialog(context, controller, p);
                                        break;
                                      case 'duplicate':
                                        controller.duplicateProfile(index);
                                        break;
                                      case 'up':
                                        controller.moveProfile(index, -1);
                                        break;
                                      case 'down':
                                        controller.moveProfile(index, 1);
                                        break;
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    if (!p.isLockedVC)
                                      const PopupMenuItem(
                                        value: 'copy_uri',
                                        height: 36,
                                        child: Text('Copy Share Link', style: TextStyle(fontSize: 13)),
                                      ),
                                    if (!p.isLockedVC)
                                      const PopupMenuItem(
                                        value: 'export_vc',
                                        height: 36,
                                        child: Text('Export as .vc', style: TextStyle(fontSize: 13)),
                                      ),
                                    const PopupMenuItem(
                                      value: 'duplicate',
                                      height: 36,
                                      child: Text('Duplicate', style: TextStyle(fontSize: 13)),
                                    ),
                                    if (index > 0)
                                      const PopupMenuItem(
                                        value: 'up',
                                        height: 36,
                                        child: Text('Move Up', style: TextStyle(fontSize: 13)),
                                      ),
                                    if (index < controller.profiles.length - 1)
                                      const PopupMenuItem(
                                        value: 'down',
                                        height: 36,
                                        child: Text('Move Down', style: TextStyle(fontSize: 13)),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (pingMs != null)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 5),
                                    child: Text(
                                      pingMs >= 0 ? '${pingMs}ms' : 'ERR',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        fontFamily: 'Consolas',
                                        color: pingMs >= 0
                                            ? const Color(0xFF00E5A0)
                                            : cs.error,
                                      ),
                                    ),
                                  ),
                                Text(
                                  p.protocolBadge,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: cs.primary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleMenuAction(BuildContext context, String action) async {
    final controller = widget.controller;
    switch (action) {
      case 'clipboard':
        final clip = await Clipboard.getData('text/plain');
        if (!context.mounted) return;
        try {
          final added = controller.importFromText(clip?.text ?? '');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text('Imported "${added.name}" ${added.protocolBadge}'),
            ),
          );
        } catch (e) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
          );
        }
        break;
      case 'file':
        try {
          final added = await controller.importFromVCFile();
          if (!context.mounted || added == null) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text('Imported locked .vc "${added.name}"'),
            ),
          );
        } catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Import failed: $e')),
          );
        }
        break;
      case 'export_vc':
        final active = controller.activeProfile;
        if (active == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No active config selected')),
          );
        } else if (!active.isLockedVC) {
          await showExportVCFileDialog(context, controller, active);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Locked .vc configs cannot be re-exported')),
          );
        }
        break;
      case 'ping_all':
        if (controller.profiles.isEmpty) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 1),
            content: Text('Pinging all servers in parallel...'),
          ),
        );
        final fastest = await controller.pingAllServers(autoSelectFastest: true);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              fastest != null
                  ? 'Fastest: ${fastest.name} (${controller.profileLatencies[fastest.id]}ms)'
                  : 'No reachable servers responded',
            ),
          ),
        );
        break;
      case 'backup_export':
        try {
          final path = await controller.exportBackupToFile();
          if (!context.mounted || path == null) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text('Backup saved to $path'),
            ),
          );
        } catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Backup failed: $e')),
          );
        }
        break;
      case 'backup_import':
        try {
          final count = await controller.importBackupFromFile();
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(
                count > 0
                    ? 'Restored $count config${count == 1 ? "" : "s"} from backup'
                    : 'No new configs imported',
              ),
            ),
          );
        } catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Restore failed: $e')),
          );
        }
        break;
    }
  }

  void _showQuickQR(BuildContext context) {
    final controller = widget.controller;
    final p = controller.activeProfile;
    if (p == null) return;
    String uriData;
    try {
      if (p.isLockedVC && p.vcBase64.isNotEmpty) {
        uriData = 'vc://${p.vcBase64}';
      } else {
        final exported = controller.exportActiveToVC(
          author: 'V2connect',
          bannerNote: p.name,
          password: '',
          isLocked: true,
          allowEditAuth: false,
          allowEditSNI: true,
        );
        uriData = exported['uri'] ?? '';
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('QR error: $e')));
      return;
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: QrImageView(data: uriData, size: 190),
            ),
            const SizedBox(height: 8),
            Text(
              'Encrypted .vc QR (${p.protocolBadge})',
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF8B949E)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: uriData));
              Navigator.of(ctx).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(duration: Duration(seconds: 1), content: Text('vc:// copied')),
              );
            },
            child: const Text('COPY'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('CLOSE'),
          ),
        ],
      ),
    );
  }

  static String _modeShort(String m) {
    if (Platform.isAndroid) return 'Android VPN';
    return switch (m) {
      'system_proxy' => 'Sys Proxy',
      'tun' => 'TUN',
      _ => 'Local',
    };
  }

  static String _fmt(int bytes) {
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)}GB';
  }
}

/// Compact Live Speed Sparkline Graph + Session Timer + Data Usage + Exit IP bar.
class _LiveTelemetryCard extends StatelessWidget {
  final AppController controller;
  final VoidCallback? onTapExitIP;

  const _LiveTelemetryCard({
    required this.controller,
    this.onTapExitIP,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final status = controller.status;
    final stats = controller.stats;
    final dur = controller.sessionDuration;
    final hh = dur.inHours.toString().padLeft(2, '0');
    final mm = (dur.inMinutes % 60).toString().padLeft(2, '0');
    final ss = (dur.inSeconds % 60).toString().padLeft(2, '0');

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 1: Green pulse + Session Timer + Ping + Total Traffic + IP Geo shortcut
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: Color(0xFF00E5A0),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$hh:$mm:$ss',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  fontFamily: 'Consolas',
                  color: Color(0xFF00E5A0),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${status.lastPingMs >= 0 ? "${status.lastPingMs}ms" : "probe"} • ↓${_HomeViewState._fmt(stats.downloadBytes)} ↑${_HomeViewState._fmt(stats.uploadBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'Consolas',
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              if (onTapExitIP != null)
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: onTapExitIP,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.public_rounded, size: 12, color: cs.primary),
                        const SizedBox(width: 3),
                        Text(
                          controller.ipGeoResult != null && controller.ipGeoResult!.code.isNotEmpty
                              ? controller.ipGeoResult!.code
                              : 'IP',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          // Row 2: Live Dual-Line Sparkline Graph + Real-time KB/s Speeds
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 28,
                  child: CustomPaint(
                    painter: _SpeedSparklinePainter(
                      downSamples: controller.downSpeedHistory,
                      upSamples: controller.upSpeedHistory,
                      downColor: const Color(0xFF00E5A0),
                      upColor: const Color(0xFF38BDF8),
                      gridColor: Theme.of(context).dividerColor,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '↓ ${_HomeViewState._fmt(stats.downloadSpeedBps)}/s',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'Consolas',
                      color: Color(0xFF00E5A0),
                    ),
                  ),
                  Text(
                    '↑ ${_HomeViewState._fmt(stats.uploadSpeedBps)}/s',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'Consolas',
                      color: Color(0xFF38BDF8),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SpeedSparklinePainter extends CustomPainter {
  final List<double> downSamples;
  final List<double> upSamples;
  final Color downColor;
  final Color upColor;
  final Color gridColor;

  _SpeedSparklinePainter({
    required this.downSamples,
    required this.upSamples,
    required this.downColor,
    required this.upColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    // Subtle baseline & midline
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.45)
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      gridPaint,
    );
    canvas.drawLine(
      Offset(0, size.height * 0.5),
      Offset(size.width, size.height * 0.5),
      gridPaint,
    );

    double maxVal = 1024; // minimum 1 KB/s scale so idle line sits cleanly at bottom
    for (final v in downSamples) {
      maxVal = math.max(maxVal, v);
    }
    for (final v in upSamples) {
      maxVal = math.max(maxVal, v);
    }

    _drawSeries(canvas, size, downSamples, maxVal, downColor, fill: true);
    _drawSeries(canvas, size, upSamples, maxVal, upColor, fill: false);
  }

  void _drawSeries(
    Canvas canvas,
    Size size,
    List<double> samples,
    double maxVal,
    Color color, {
    required bool fill,
  }) {
    if (samples.length < 2) return;
    final stepX = size.width / (samples.length - 1);
    final linePath = Path();
    final fillPath = Path();

    for (int i = 0; i < samples.length; i++) {
      final x = i * stepX;
      final norm = (samples[i] / maxVal).clamp(0.0, 1.0);
      final y = size.height - 2 - norm * (size.height - 4);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, size.height - 1);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }

    if (fill) {
      fillPath.lineTo(size.width, size.height - 1);
      fillPath.close();
      final fillPaint = Paint()
        ..color = color.withValues(alpha: 0.16)
        ..style = PaintingStyle.fill;
      canvas.drawPath(fillPath, fillPaint);
    }

    final strokePaint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SpeedSparklinePainter oldDelegate) => true;
}
