import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_controller.dart';

/// Exact NetMod PC Host Checker layout (Image 6):
/// URL/Hostname + Method, Proxy Host + Proxy Port, Direct vs HTTP Proxy radio + Check button.
class HostCheckerView extends StatefulWidget {
  final AppController controller;

  const HostCheckerView({super.key, required this.controller});

  @override
  State<HostCheckerView> createState() => _HostCheckerViewState();
}

class _HostCheckerViewState extends State<HostCheckerView> {
  final _urlCtrl = TextEditingController(text: 'cloudflare.com');
  final _proxyHostCtrl = TextEditingController();
  final _proxyPortCtrl = TextEditingController();
  String _method = 'GET';
  bool _useProxy = false;
  bool _useHttps = true;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _proxyHostCtrl.dispose();
    _proxyPortCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        // NetMod Host Checker Top Bar
        Container(
          height: 50,
          padding: const EdgeInsets.only(left: 16, right: 6),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Theme.of(context).dividerColor),
            ),
          ),
          child: Row(
            children: [
              const Text(
                'Host Checker',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Copy results',
                icon: const Icon(Icons.copy_all_outlined, size: 20),
                onPressed: c.hostCheckResults.isEmpty
                    ? null
                    : () {
                        final txt = c.hostCheckResults
                            .map((r) => '${r.host} -> HTTP ${r.statusCode} | ${r.ip} | ${r.cdn} | ${r.latencyMs}ms')
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: txt));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(duration: Duration(seconds: 1), content: Text('Copied')),
                        );
                      },
              ),
              IconButton(
                tooltip: 'Clear results',
                icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                onPressed: c.clearHostCheckResults,
              ),
            ],
          ),
        ),

        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 84),
            children: [
              // Built-in Bug-Host / SNI Scanner Presets
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final preset in const [
                    ('Cloudflare', 'cloudflare.com, 104.16.132.229, 104.18.41.245'),
                    ('CloudFront', 'd111111abcdef8.cloudfront.net, aws.amazon.com'),
                    ('Fastly', 'fastly.net, github.com'),
                    ('Google', 'googleapis.com, youtube.com, m.google.com'),
                  ])
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(preset.$1, style: const TextStyle(fontSize: 10.5)),
                      onPressed: () {
                        setState(() => _urlCtrl.text = preset.$2);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),

              // Row 1: URL or Hostname + Method
              Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: TextField(
                      controller: _urlCtrl,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'URL or Hostname',
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _method,
                      decoration: InputDecoration(
                        labelText: 'Method',
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        isDense: true,
                      ),
                      items: const ['GET', 'HEAD', 'POST']
                          .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                          .toList(),
                      onChanged: (v) => setState(() => _method = v ?? 'GET'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Row 2: Proxy Host + Proxy Port
              Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: TextField(
                      controller: _proxyHostCtrl,
                      enabled: _useProxy,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Proxy Host',
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _proxyPortCtrl,
                      enabled: _useProxy,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Proxy Port',
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Row 3: Direct vs HTTP Proxy + HTTPS + Check button
              Wrap(
                spacing: 6,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: const Text('Direct', style: TextStyle(fontSize: 11.5)),
                    selected: !_useProxy,
                    onSelected: (_) => setState(() => _useProxy = false),
                  ),
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: const Text('HTTP Proxy', style: TextStyle(fontSize: 11.5)),
                    selected: _useProxy,
                    onSelected: (_) => setState(() => _useProxy = true),
                  ),
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    label: const Text('TLS', style: TextStyle(fontSize: 11.5)),
                    selected: _useHttps,
                    onSelected: (v) => setState(() => _useHttps = v),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    ),
                    onPressed: c.isCoreReady && !c.isCheckingHosts ? _runCheck : null,
                    child: Text(
                      c.isCheckingHosts ? 'Checking...' : 'Check',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Output Cards
              for (final r in c.hostCheckResults)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: r.ok
                          ? const Color(0xFF00E5A0).withValues(alpha: 0.45)
                          : cs.error.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              r.host,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ),
                          Text(
                            r.ok ? 'HTTP ${r.statusCode} (${r.latencyMs}ms)' : 'FAILED',
                            style: TextStyle(
                              fontFamily: 'Consolas',
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: r.ok ? const Color(0xFF00E5A0) : cs.error,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      SelectableText(
                        r.ok
                            ? 'IP: ${r.ip.isEmpty ? "-" : r.ip}\nServer: ${r.server.isEmpty ? "-" : r.server}\nCDN: ${r.cdn}  •  ${r.tlsVersion.isEmpty ? "Plain HTTP" : r.tlsVersion}'
                            : r.error,
                        style: TextStyle(
                          fontFamily: 'Consolas',
                          fontSize: 11.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _runCheck() async {
    final hosts = _urlCtrl.text
        .split(RegExp(r'[\n,]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (hosts.isEmpty) return;

    String proxyAddr = '';
    if (_useProxy && _proxyHostCtrl.text.trim().isNotEmpty) {
      final p = _proxyPortCtrl.text.trim().isNotEmpty ? _proxyPortCtrl.text.trim() : '80';
      proxyAddr = '${_proxyHostCtrl.text.trim()}:$p';
    }

    await widget.controller.runHostCheck(
      hosts: hosts,
      method: _method,
      useHTTPS: _useHttps,
      proxyAddr: proxyAddr,
    );
  }
}
