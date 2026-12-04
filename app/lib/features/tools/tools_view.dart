import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core_bridge/models.dart';
import '../../state/app_controller.dart';

/// NetMod `>_` Terminal Tools view: Payload Generator + HTTP Response Replacer.
class ToolsView extends StatefulWidget {
  final AppController controller;

  const ToolsView({super.key, required this.controller});

  @override
  State<ToolsView> createState() => _ToolsViewState();
}

class _ToolsViewState extends State<ToolsView> {
  String _method = 'GET';
  final _hostCtrl = TextEditingController(text: 'bug.cloudflare.com');
  final _payloadOutputCtrl = TextEditingController();
  final _matchCtrl = TextEditingController(text: '101 Switching Protocols');
  final _replaceCtrl = TextEditingController(text: '200 Connection established');

  bool _split = true;
  bool _frontInject = false;
  bool _keepAlive = true;
  bool _dualConnect = false;

  @override
  void dispose() {
    _hostCtrl.dispose();
    _payloadOutputCtrl.dispose();
    _matchCtrl.dispose();
    _replaceCtrl.dispose();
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
          child: const Row(
            children: [
              Expanded(
                child: Text(
                  'Payload & Replacer',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 84),
            children: [
              _Card(
                title: 'PAYLOAD GENERATOR',
                accent: cs.primary,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 98,
                          child: DropdownButtonFormField<String>(
                            isExpanded: true,
                            initialValue: _method,
                            decoration: const InputDecoration(
                              labelText: 'Method',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: const ['GET', 'POST', 'HEAD', 'PUT', 'CONNECT']
                                .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                                .toList(),
                            onChanged: (v) => setState(() => _method = v ?? 'GET'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _hostCtrl,
                            style: const TextStyle(fontSize: 12.5),
                            decoration: const InputDecoration(
                              labelText: 'Bug Host / SNI',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          selected: _split,
                          label: const Text('[split]', style: TextStyle(fontSize: 11)),
                          onSelected: (v) => setState(() => _split = v),
                        ),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          selected: _frontInject,
                          label: const Text('Front Inject', style: TextStyle(fontSize: 11)),
                          onSelected: (v) => setState(() => _frontInject = v),
                        ),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          selected: _keepAlive,
                          label: const Text('Keep-Alive', style: TextStyle(fontSize: 11)),
                          onSelected: (v) => setState(() => _keepAlive = v),
                        ),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          selected: _dualConnect,
                          label: const Text('Dual Connect', style: TextStyle(fontSize: 11)),
                          onSelected: (v) => setState(() => _dualConnect = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: cs.primary,
                              foregroundColor: cs.onPrimary,
                            ),
                            onPressed: c.isCoreReady ? _generate : null,
                            icon: const Icon(Icons.auto_fix_high, size: 15),
                            label: const Text('Generate', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _payloadOutputCtrl.text.isEmpty ||
                                    c.activeProfile == null ||
                                    c.activeProfile!.isLockedVC
                                ? null
                                : () {
                                    final active = c.activeProfile!;
                                    c.updateActiveProfile((p) {
                                      p.payload = _payloadOutputCtrl.text;
                                      p.sni = _hostCtrl.text.trim();
                                      if (p.proxyType == 'none') p.proxyType = 'http';
                                    });
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        duration: const Duration(seconds: 1),
                                        content: Text('Applied to ${active.name}'),
                                      ),
                                    );
                                  },
                            child: const Text('Apply', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Save payload preset',
                          onPressed: _payloadOutputCtrl.text.trim().isEmpty
                              ? null
                              : () => _saveCurrentPayload(context),
                          icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                        ),
                        IconButton(
                          tooltip: 'Copy',
                          onPressed: () => Clipboard.setData(
                            ClipboardData(text: _payloadOutputCtrl.text),
                          ),
                          icon: const Icon(Icons.copy, size: 16),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _payloadOutputCtrl,
                      maxLines: 4,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5),
                      decoration: const InputDecoration(
                        labelText: 'Generated / Custom Payload',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (c.savedPayloads.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      const Text(
                        'SAVED PAYLOADS',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      for (final sp in c.savedPayloads)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () {
                                    setState(() {
                                      _payloadOutputCtrl.text = sp.payload;
                                      if (sp.host.isNotEmpty) {
                                        _hostCtrl.text = sp.host;
                                      }
                                    });
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                                    child: Text(
                                      sp.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: cs.primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Delete saved payload',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.delete_outline, size: 16),
                                onPressed: () => c.deleteSavedPayload(sp.id),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Card(
                title: 'HTTP RESPONSE REPLACER',
                accent: cs.secondary,
                child: Column(
                  children: [
                    TextField(
                      controller: _matchCtrl,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Match Status / Header',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _replaceCtrl,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Replace With',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: c.activeProfile == null || c.activeProfile!.isLockedVC
                            ? null
                            : () {
                                c.updateActiveProfile((p) {
                                  p.responseRules = [
                                    ...p.responseRules,
                                    ResponseRule(
                                      match: _matchCtrl.text.trim(),
                                      replacement: _replaceCtrl.text.trim(),
                                    ),
                                  ];
                                });
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    duration: Duration(seconds: 1),
                                    content: Text('Response Replacer rule added'),
                                  ),
                                );
                              },
                        child: const Text('Add Rule to Active Profile'),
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

  Future<void> _saveCurrentPayload(BuildContext context) async {
    final nameCtrl = TextEditingController(
      text: _hostCtrl.text.trim().isNotEmpty ? '$_method ${_hostCtrl.text.trim()}' : 'My Payload',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save Payload Preset', style: TextStyle(fontSize: 15)),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Preset Name',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('SAVE')),
        ],
      ),
    );
    if (ok == true) {
      widget.controller.savePayloadPreset(
        name: nameCtrl.text,
        host: _hostCtrl.text,
        payload: _payloadOutputCtrl.text,
      );
    }
    nameCtrl.dispose();
  }

  void _generate() {
    final result = widget.controller.buildQuickPayload(
      method: _method,
      host: _hostCtrl.text.trim(),
      split: _split,
      frontInject: _frontInject,
      keepAlive: _keepAlive,
      dualConnect: _dualConnect,
    );
    setState(() => _payloadOutputCtrl.text = result);
  }
}

class _Card extends StatelessWidget {
  final String title;
  final Color accent;
  final Widget child;
  const _Card({required this.title, required this.accent, required this.child});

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
                color: accent,
                letterSpacing: 0.7,
              ),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}
