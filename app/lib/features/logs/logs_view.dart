import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_controller.dart';

/// NetMod PC Log screen: bordered rows with [HH:MM:SS] timestamps,
/// live sing-box + SSH + DNSTT + Watchdog diagnostics, Level Filter, Save (.txt), Copy & Clear.
class LogsView extends StatefulWidget {
  final AppController controller;

  const LogsView({super.key, required this.controller});

  @override
  State<LogsView> createState() => _LogsViewState();
}

class _LogsViewState extends State<LogsView> {
  String _levelFilter = 'ALL'; // ALL, INFO, WARN, ERROR

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final allLogs = controller.logs;
    final logs = _levelFilter == 'ALL'
        ? allLogs
        : _levelFilter == 'INFO'
            ? allLogs.where((e) => e.level == 'INFO' || e.level == 'CONNECTED').toList()
            : allLogs.where((e) => e.level == _levelFilter).toList();
    final divider = Theme.of(context).dividerColor;
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        Container(
          height: 50,
          padding: const EdgeInsets.only(left: 16, right: 4),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: divider)),
          ),
          child: Row(
            children: [
              const Text(
                'Log',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Save logs to .txt file',
                visualDensity: VisualDensity.compact,
                onPressed: allLogs.isEmpty
                    ? null
                    : () async {
                        try {
                          final path = await controller.exportLogsToFile();
                          if (!context.mounted || path == null) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              duration: const Duration(seconds: 2),
                              content: Text('Logs saved to $path'),
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Save failed: $e')),
                          );
                        }
                      },
                icon: const Icon(Icons.save_alt_rounded, size: 19),
              ),
              IconButton(
                tooltip: 'Copy all logs',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  final text = logs
                      .map((e) {
                        final ts = e.timestamp.length >= 8 ? e.timestamp.substring(0, 8) : e.timestamp;
                        return '[$ts] [${e.tag}] ${e.message}';
                      })
                      .join('\n');
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(duration: Duration(seconds: 1), content: Text('Logs copied')),
                  );
                },
                icon: const Icon(Icons.copy_all_outlined, size: 19),
              ),
              IconButton(
                tooltip: 'Clear logs',
                visualDensity: VisualDensity.compact,
                onPressed: controller.clearLogs,
                icon: const Icon(Icons.delete_sweep_outlined, size: 19),
              ),
            ],
          ),
        ),
        // Compact Level Filter Strip
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: divider)),
          ),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final lvl in const ['ALL', 'INFO', 'WARN', 'ERROR'])
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  label: Text(lvl, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                  selected: _levelFilter == lvl,
                  onSelected: (_) => setState(() => _levelFilter = lvl),
                ),
            ],
          ),
        ),
        Expanded(
          child: logs.isEmpty
              ? const Center(
                  child: Text(
                    'No log events yet.\nTap ▶ to connect and trace handshakes.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF8B949E), fontSize: 12.5),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 112),
                  itemCount: logs.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: divider),
                  itemBuilder: (context, index) {
                    final e = logs[index];
                    final ts = e.timestamp.length >= 8 ? e.timestamp.substring(0, 8) : e.timestamp;
                    final isConfigConnected = e.level == 'CONNECTED';
                    final purple = cs.primary;
                    return Container(
                      color: isConfigConnected ? purple.withValues(alpha: 0.12) : null,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: SelectableText.rich(
                        TextSpan(
                          style: const TextStyle(fontSize: 12.5, height: 1.35),
                          children: [
                            TextSpan(
                              text: '[$ts] ',
                              style: const TextStyle(
                                fontFamily: 'Consolas',
                                color: Color(0xFF8B949E),
                              ),
                            ),
                            TextSpan(
                              text: '[${e.tag}] ',
                              style: TextStyle(
                                fontFamily: 'Consolas',
                                fontWeight: FontWeight.w700,
                                color: isConfigConnected ? purple : _levelColor(e.level),
                              ),
                            ),
                            TextSpan(
                              text: e.message,
                              style: isConfigConnected
                                  ? TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: purple,
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  static Color _levelColor(String level) {
    switch (level) {
      case 'CONNECTED':
        return const Color(0xFF8B5CF6);
      case 'ERROR':
        return const Color(0xFFEF4444);
      case 'WARN':
        return const Color(0xFFF59E0B);
      case 'DEBUG':
        return const Color(0xFFA78BFA);
      default:
        return const Color(0xFF00E5A0);
    }
  }
}
