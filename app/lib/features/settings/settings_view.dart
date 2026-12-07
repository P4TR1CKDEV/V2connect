import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core_bridge/window_controls.dart';
import '../../state/app_controller.dart';

/// Routing, TUN/Proxy mode, LAN Proxy Sharing, Per-App .exe Split Tunneling,
/// Device HWID, and Dark/Light Theme settings.
class SettingsView extends StatefulWidget {
  final AppController controller;

  const SettingsView({super.key, required this.controller});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  final _dnsCtrl = TextEditingController();
  final _httpPortCtrl = TextEditingController();
  final _socksPortCtrl = TextEditingController();
  final _exeCtrl = TextEditingController();
  final _ssidCtrl = TextEditingController();
  final _hotspotPassCtrl = TextEditingController();
  bool _obscureHotspotPass = true;
  bool _syncedHotspotFields = false;

  @override
  void initState() {
    super.initState();
    _dnsCtrl.text = widget.controller.settings.remoteDNS;
    _httpPortCtrl.text = widget.controller.settings.httpPort.toString();
    _socksPortCtrl.text = widget.controller.settings.socksPort.toString();
    _ssidCtrl.text = widget.controller.hotspot.ssid;
    _hotspotPassCtrl.text = widget.controller.hotspot.passphrase;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.refreshProcessesAndIPs();
      if (Platform.isWindows) {
        widget.controller.refreshHotspotStatus().then((_) {
          if (!mounted) return;
          if (!_syncedHotspotFields) {
            final hs = widget.controller.hotspot;
            if (_ssidCtrl.text.isEmpty && hs.ssid.isNotEmpty) {
              _ssidCtrl.text = hs.ssid;
            }
            if (_hotspotPassCtrl.text.isEmpty && hs.passphrase.isNotEmpty) {
              _hotspotPassCtrl.text = hs.passphrase;
            }
            _syncedHotspotFields = true;
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _dnsCtrl.dispose();
    _httpPortCtrl.dispose();
    _socksPortCtrl.dispose();
    _exeCtrl.dispose();
    _ssidCtrl.dispose();
    _hotspotPassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        Container(
          height: 50,
          padding: const EdgeInsets.only(left: 16, right: 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Theme.of(context).dividerColor),
            ),
          ),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Settings & Routing',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: c.isDarkTheme ? 'Switch to NetMod Light Theme' : 'Switch to Dark Theme',
                icon: Icon(c.isDarkTheme ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 20),
                onPressed: c.toggleTheme,
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 84),
            children: [
              // Tunnel Mode Card (Desktop only; Android always uses native VpnService)
              if (!Platform.isAndroid)
                _SectionCard(
                  title: 'TUNNEL MODE',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        style: ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 4)),
                          textStyle: WidgetStateProperty.all(
                            const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                        segments: const [
                          ButtonSegment(value: 'system_proxy', label: Text('Sys Proxy')),
                          ButtonSegment(value: 'tun', label: Text('TUN')),
                          ButtonSegment(value: 'proxy_only', label: Text('Local')),
                        ],
                        selected: {c.settings.mode},
                        onSelectionChanged: (s) => c.setMode(s.first),
                      ),
                    ),
                    if (Platform.isWindows && c.settings.mode == 'tun') ...[
                      const SizedBox(height: 8),
                      if (c.isElevated)
                        Row(
                          children: [
                            const Icon(Icons.verified_user_rounded, size: 14, color: Color(0xFF00E5A0)),
                            const SizedBox(width: 6),
                            const Text(
                              'Running as Administrator — Wintun TUN ready',
                              style: TextStyle(fontSize: 11, color: Color(0xFF00E5A0), fontWeight: FontWeight.w600),
                            ),
                          ],
                        )
                      else
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: cs.primary,
                              foregroundColor: cs.onPrimary,
                            ),
                            onPressed: c.restartAsAdmin,
                            icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                            label: const Text('Restart as Administrator (for TUN)'),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (Platform.isWindows) ...[
                const SizedBox(height: 10),
                _buildWindowsHotspotCard(context, c, cs),
              ],
              if (Platform.isAndroid) ...[
                const SizedBox(height: 10),
                _buildAndroidTetheringCard(context, c, cs),
              ],
              const SizedBox(height: 10),

              // Reliability, Notifications & Windows System Tray
              _SectionCard(
                title: 'RELIABILITY, NOTIFICATIONS & STARTUP',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Notifications & Live Usage Banner', style: TextStyle(fontSize: 13)),
                      subtitle: const Text(
                        'Notify on connect/disconnect/reconnect + permanent live data usage',
                        style: TextStyle(fontSize: 11),
                      ),
                      value: c.settings.enableNotifications,
                      onChanged: (v) => c.setRoutingSettings(enableNotifications: v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Auto-Reconnect & Network Watchdog', style: TextStyle(fontSize: 13)),
                      subtitle: const Text(
                        'Recover automatically on Wi-Fi/Hotspot switch or drop',
                        style: TextStyle(fontSize: 11),
                      ),
                      value: c.settings.autoReconnect,
                      onChanged: (v) => c.setRoutingSettings(autoReconnect: v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('TUN Kill Switch', style: TextStyle(fontSize: 13)),
                      subtitle: const Text(
                        'Prevent traffic leak if TUN tunnel drops',
                        style: TextStyle(fontSize: 11),
                      ),
                      value: c.settings.killSwitch,
                      onChanged: (v) => c.setRoutingSettings(killSwitch: v),
                    ),
                    if (Platform.isWindows)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Start with Windows (Minimized)', style: TextStyle(fontSize: 13)),
                        value: c.startWithWindows,
                        onChanged: c.isCoreReady ? c.setStartWithWindows : null,
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Auto-Connect Last Config on Launch', style: TextStyle(fontSize: 13)),
                      value: c.settings.autoConnectOnLaunch,
                      onChanged: (v) => c.setRoutingSettings(autoConnectOnLaunch: v),
                    ),
                    if (Platform.isWindows)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Minimize to System Tray on Close', style: TextStyle(fontSize: 13)),
                        subtitle: const Text(
                          'Keep tunnel alive in tray (Right-click tray -> Quit)',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: c.settings.minimizeToTray,
                        onChanged: (v) => c.setRoutingSettings(minimizeToTray: v),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Auto-Refresh Subscriptions on Launch', style: TextStyle(fontSize: 13)),
                      value: c.settings.autoRefreshSubs,
                      onChanged: (v) => c.setRoutingSettings(autoRefreshSubs: v),
                    ),
                    if (WindowControls.isDesktopBorderless) ...[
                      const SizedBox(height: 4),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: WindowControls.hideToTray,
                          icon: const Icon(Icons.visibility_off_outlined, size: 16),
                          label: const Text('Hide Window to System Tray'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // LAN Share + DNS + IPv6 (desktop shows full LAN Share & ports; Android uses Network Tethering card above)
              _SectionCard(
                title: Platform.isAndroid ? 'DNS & NETWORK' : 'LAN SHARE & DNS',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!Platform.isAndroid) ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('LAN / Wi-Fi Proxy Share', style: TextStyle(fontSize: 13)),
                        subtitle: Text(
                          c.isLanShareEnabled
                              ? '${c.hotspot.active ? c.hotspot.gatewayIP : (c.localIPs.isNotEmpty ? c.localIPs.first : "192.168.137.1")}:${c.settings.httpPort} (HTTP) • :${c.settings.socksPort} (SOCKS)'
                              : 'Localhost only (127.0.0.1)',
                          style: const TextStyle(fontSize: 11),
                        ),
                        value: c.isLanShareEnabled,
                        onChanged: (v) => c.setRoutingSettings(lanShare: v),
                      ),
                      if (c.isLanShareEnabled && c.localIPs.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SelectableText(
                            c.localIPs
                                .map((ip) => '$ip:${c.settings.httpPort} (HTTP) | :${c.settings.socksPort} (SOCKS)')
                                .join('\n'),
                            style: TextStyle(
                              fontFamily: 'Consolas',
                              fontSize: 11,
                              color: cs.primary,
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _httpPortCtrl,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(fontSize: 12.5, fontFamily: 'Consolas'),
                              decoration: const InputDecoration(
                                labelText: 'HTTP Port',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _socksPortCtrl,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(fontSize: 12.5, fontFamily: 'Consolas'),
                              decoration: const InputDecoration(
                                labelText: 'SOCKS5 Port',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _dnsCtrl,
                            style: const TextStyle(fontSize: 12.5, fontFamily: 'Consolas'),
                            decoration: const InputDecoration(
                              labelText: 'Remote DNS',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            final hp = int.tryParse(_httpPortCtrl.text.trim());
                            final sp = int.tryParse(_socksPortCtrl.text.trim());
                            c.setRoutingSettings(
                              httpPort: hp,
                              socksPort: sp,
                              remoteDNS: _dnsCtrl.text,
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(duration: Duration(seconds: 1), content: Text('Ports & DNS saved')),
                            );
                          },
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Enable IPv6', style: TextStyle(fontSize: 13)),
                      value: c.settings.enableIPv6,
                      onChanged: (v) => c.setRoutingSettings(enableIPv6: v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // Per-App Split Tunneling (Desktop only)
              if (!Platform.isAndroid) ...[
                _SectionCard(
                  title: 'SPLIT TUNNELING (BYPASS .EXE)',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _exeCtrl,
                            style: const TextStyle(fontSize: 12, fontFamily: 'Consolas'),
                            decoration: const InputDecoration(
                              labelText: 'Process (e.g. steam.exe)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            if (_exeCtrl.text.trim().isEmpty) return;
                            c.toggleBypassApp(_exeCtrl.text);
                            _exeCtrl.clear();
                          },
                          child: const Text('Add'),
                        ),
                      ],
                    ),
                    if (c.settings.bypassApps.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final exe in c.settings.bypassApps)
                            InputChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(exe, style: const TextStyle(fontSize: 11, fontFamily: 'Consolas')),
                              onDeleted: () => c.toggleBypassApp(exe),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'ACTIVE WINDOWS PROCESSES',
                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                          onPressed: c.refreshProcessesAndIPs,
                          child: const Text('Refresh', style: TextStyle(fontSize: 11.5)),
                        ),
                      ],
                    ),
                    SizedBox(
                      height: 140,
                      child: c.runningProcesses.isEmpty
                          ? const Center(child: Text('No processes loaded', style: TextStyle(fontSize: 11.5)))
                          : ListView.builder(
                              itemCount: c.runningProcesses.length,
                              itemBuilder: (_, idx) {
                                final proc = c.runningProcesses[idx];
                                return CheckboxListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  visualDensity: VisualDensity.compact,
                                  value: c.settings.bypassApps.contains(proc),
                                  title: Text(proc, style: const TextStyle(fontSize: 11.5, fontFamily: 'Consolas')),
                                  onChanged: (_) => c.toggleBypassApp(proc),
                                );
                              },
                            ),
                    ),
                  ],
                ),
                ),
                const SizedBox(height: 10),
              ],

              // Device HWID & Windows .vc File Association Card
              _SectionCard(
                title: '.vc CONFIG FILE & DEVICE HWID',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            c.hwid,
                            style: const TextStyle(
                              fontFamily: 'Consolas',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy HWID',
                          icon: const Icon(Icons.copy, size: 17),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: c.hwid));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                duration: Duration(seconds: 1),
                                content: Text('HWID copied'),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    if (Platform.isWindows) ...[
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: c.isCoreReady
                              ? () {
                                  try {
                                    c.registerVCFileAssociation();
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        duration: Duration(seconds: 2),
                                        content: Text('Associated .vc files with V2connect on Windows!'),
                                      ),
                                    );
                                  } catch (e) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Failed: $e')),
                                    );
                                  }
                                }
                              : null,
                          icon: const Icon(Icons.description_outlined, size: 16),
                          label: const Text('Associate .vc Files with Windows'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAndroidTetheringCard(
    BuildContext context,
    AppController c,
    ColorScheme cs,
  ) {
    final enabled = c.isLanShareEnabled;
    final shareAddr = '${c.androidShareIP}:8089';

    return _SectionCard(
      title: 'NETWORK TETHERING',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text(
              'Network Tethering',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              enabled ? 'Proxy sharing active on port 8089' : 'Off',
              style: const TextStyle(fontSize: 11),
            ),
            value: enabled,
            onChanged: (v) => c.setAndroidTethering(v),
          ),
          if (enabled) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: cs.primary.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      shareAddr,
                      style: TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: cs.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh IP',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: c.refreshAndroidShareIP,
                  ),
                  IconButton(
                    tooltip: 'Copy',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.copy_rounded, size: 18, color: cs.primary),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: shareAddr));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          duration: const Duration(seconds: 1),
                          content: Text('Copied $shareAddr'),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWindowsHotspotCard(
    BuildContext context,
    AppController c,
    ColorScheme cs,
  ) {
    final hs = c.hotspot;
    final active = hs.active;

    return _SectionCard(
      title: 'WI-FI HOTSPOT + PROXY SHARE (WINDOWS)',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (active ? const Color(0xFF00E5A0) : cs.outline).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      active ? Icons.wifi_tethering_rounded : Icons.wifi_tethering_off_rounded,
                      size: 13,
                      color: active ? const Color(0xFF00E5A0) : cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      active
                          ? 'ON • ${hs.clients}/${hs.maxClients} devices'
                          : hs.state.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: active ? const Color(0xFF00E5A0) : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Refresh Hotspot Status',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                onPressed: c.isCoreReady && !c.isHotspotBusy ? c.refreshHotspotStatus : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _ssidCtrl,
            style: const TextStyle(fontSize: 12.5),
            decoration: const InputDecoration(
              labelText: 'Hotspot Name (SSID)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _hotspotPassCtrl,
            obscureText: _obscureHotspotPass,
            style: const TextStyle(fontSize: 12.5, fontFamily: 'Consolas'),
            decoration: InputDecoration(
              labelText: 'Password (min 8 chars)',
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureHotspotPass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  size: 17,
                ),
                onPressed: () => setState(() => _obscureHotspotPass = !_obscureHotspotPass),
              ),
            ),
          ),
          if (c.hotspotError != null) ...[
            const SizedBox(height: 6),
            Text(
              c.hotspotError!,
              style: TextStyle(fontSize: 11, color: cs.error),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: active
                ? OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: cs.error,
                      side: BorderSide(color: cs.error.withValues(alpha: 0.65)),
                    ),
                    onPressed: c.isCoreReady && !c.isHotspotBusy ? c.stopWindowsHotspot : null,
                    icon: c.isHotspotBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.stop_circle_outlined, size: 16),
                    label: Text(c.isHotspotBusy ? 'Stopping...' : 'Stop Wi-Fi Hotspot'),
                  )
                : FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                    ),
                    onPressed: c.isCoreReady && !c.isHotspotBusy
                        ? () => c.startWindowsHotspot(
                              ssid: _ssidCtrl.text.trim(),
                              passphrase: _hotspotPassCtrl.text.trim(),
                            )
                        : null,
                    icon: c.isHotspotBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.wifi_tethering_rounded, size: 16),
                    label: Text(c.isHotspotBusy ? 'Starting...' : 'Start Hotspot + Share Proxy'),
                  ),
          ),
          if (active) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'PHONE PROXY SETTINGS',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: cs.primary,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _showHotspotQRDialog(context, c),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.qr_code_2_rounded, size: 14, color: cs.primary),
                              const SizedBox(width: 4),
                              Text(
                                'Wi-Fi QR',
                                style: TextStyle(
                                  fontSize: 11,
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
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          'Host: ${hs.gatewayIP}\nHTTP: ${c.settings.httpPort}  •  SOCKS5: ${c.settings.socksPort}',
                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy Proxy Host:Port',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: '${hs.gatewayIP}:${c.settings.httpPort}'),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              duration: Duration(seconds: 1),
                              content: Text('Hotspot proxy copied'),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  if (!c.status.isConnected) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Connect a tunnel (▶) to share VPN traffic over this hotspot.',
                      style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                final ok = await c.allowHotspotFirewall();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    duration: const Duration(seconds: 2),
                    content: Text(
                      ok
                          ? 'Windows Firewall rule added for ports ${c.settings.httpPort}, ${c.settings.socksPort}'
                          : 'Firewall prompt cancelled',
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.security_rounded, size: 15),
              label: const Text('Allow Proxy in Windows Firewall', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  void _showHotspotQRDialog(BuildContext context, AppController c) {
    final hs = c.hotspot;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Join "${hs.ssid}"', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: QrImageView(data: hs.wifiQrPayload, size: 185),
            ),
            const SizedBox(height: 10),
            SelectableText(
              '1. Scan QR to join Wi-Fi\n2. Set Manual HTTP Proxy:\n   ${hs.gatewayIP} : ${c.settings.httpPort}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('CLOSE'),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _SectionCard({required this.title, required this.child});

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
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: cs.primary,
                letterSpacing: 0.7,
              ),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
