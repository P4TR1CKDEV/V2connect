import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'core_bridge/window_controls.dart';
import 'features/home/home_view.dart';
import 'features/logs/logs_view.dart';
import 'features/profiles/profiles_vc_view.dart';
import 'features/settings/settings_view.dart';
import 'features/tools/host_checker_view.dart';
import 'features/tools/host_to_ip_dialog.dart';
import 'features/tools/ip_geo_view.dart';
import 'features/tools/tools_view.dart';
import 'state/app_controller.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(V2ConnectApp(initialArgs: args));
}

class V2ConnectApp extends StatefulWidget {
  final List<String> initialArgs;

  const V2ConnectApp({super.key, this.initialArgs = const []});

  @override
  State<V2ConnectApp> createState() => _V2ConnectAppState();
}

class _V2ConnectAppState extends State<V2ConnectApp> {
  final AppController _controller = AppController();

  @override
  void initState() {
    super.initState();
    _controller.init();
    // Auto-import any .vc config file double-clicked in Windows Explorer
    for (final arg in widget.initialArgs) {
      if (arg.toLowerCase().endsWith('.vc')) {
        _controller.importVCFileFromPath(arg);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final isDark = _controller.isDarkTheme;
        final darkTheme = ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: const Color(0xFF0D1117),
          dividerColor: const Color(0xFF21262D),
          colorScheme: const ColorScheme.dark(
            primary: Color(0xFF8B5CF6), // Vibrant electric purple accent
            onPrimary: Colors.white,
            secondary: Color(0xFF00E5A0),
            surface: Color(0xFF161B22),
            error: Color(0xFFEF4444),
          ),
        );
        final lightTheme = ThemeData.light(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: const Color(0xFFF6F7F9),
          dividerColor: const Color(0xFFE2E5EA),
          colorScheme: const ColorScheme.light(
            primary: Color(0xFF7C3AED), // Royal purple accent
            onPrimary: Colors.white,
            secondary: Color(0xFF0EA5E9),
            surface: Colors.white,
            error: Color(0xFFDC2626),
          ),
        );

        return MaterialApp(
          title: 'V2connect',
          debugShowCheckedModeBanner: false,
          theme: lightTheme,
          darkTheme: darkTheme,
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          home: V2ConnectShell(controller: _controller),
        );
      },
    );
  }
}

class V2ConnectShell extends StatefulWidget {
  final AppController controller;

  const V2ConnectShell({super.key, required this.controller});

  @override
  State<V2ConnectShell> createState() => _V2ConnectShellState();
}

class _V2ConnectShellState extends State<V2ConnectShell> {
  // 0=Home, 1=Logs, 2=IP Geo, 3=Host Checker, 4=Payload Tools, 5=.vc & Subs, 6=Settings
  int _selectedNav = 0;

  @override
  void initState() {
    super.initState();
    WindowControls.setTrayCallbacks(
      onToggleConnect: _handlePlayFab,
      onQuit: _quitApp,
      onAndroidNetworkChanged: widget.controller.handleAndroidNetworkUpdate,
      onOpenVCFile: (path) async {
        try {
          final added = await widget.controller.importVCFileFromPath(path);
          if (added != null && mounted) {
            setState(() => _selectedNav = 0);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                content: Text('Imported .vc "${added.name}"'),
              ),
            );
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Import failed: $e')),
            );
          }
        }
      },
    );
  }

  Future<void> _quitApp() async {
    if (widget.controller.isCoreReady &&
        (widget.controller.status.isConnected || widget.controller.status.isConnecting)) {
      await widget.controller.toggleConnect();
    }
    await WindowControls.close();
  }

  Future<void> _handleClose() async {
    if (widget.controller.settings.minimizeToTray && WindowControls.isDesktopBorderless) {
      await WindowControls.hideToTray();
      return;
    }
    await _quitApp();
  }

  Future<void> _handlePlayFab() async {
    final c = widget.controller;
    if (!c.isCoreReady || c.isBusy) return;

    if (c.status.isConnected || c.status.isConnecting) {
      await c.toggleConnect();
      return;
    }

    final active = c.activeProfile;
    if (active == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 2),
            content: Text('No config available. Tap 📄+ or import a config first.'),
          ),
        );
      }
      return;
    }

    // If selected card is a password-protected .vc config, prompt for password cleanly.
    if (active.isLockedVC && active.vcRequiresPassword) {
      final passCtrl = TextEditingController();
      final sniCtrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Unlock ${active.name}', style: const TextStyle(fontSize: 15)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: passCtrl,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Config Password',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (active.vcAllowEditSNI) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: sniCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Custom SNI (optional)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('CANCEL'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('CONNECT'),
            ),
          ],
        ),
      );
      if (ok == true) {
        await c.toggleConnect(
          password: passCtrl.text,
          overrideSNI: sniCtrl.text.trim(),
        );
      }
      passCtrl.dispose();
      sniCtrl.dispose();
      return;
    }

    await c.toggleConnect();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final isDark = c.isDarkTheme;
    final isConnected = c.status.isConnected;

    final pages = [
      HomeView(
        controller: c,
        onOpenExportVC: () => setState(() => _selectedNav = 5),
        onOpenIPGeo: () => setState(() => _selectedNav = 2),
      ),
      LogsView(controller: c),
      IPGeoView(controller: c),
      HostCheckerView(controller: c),
      ToolsView(controller: c),
      ProfilesVCView(controller: c),
      SettingsView(controller: c),
    ];

    final isDesktop = WindowControls.isDesktopBorderless;

    return Scaffold(
      body: SafeArea(
        top: !isDesktop,
        bottom: !isDesktop,
        child: Container(
          decoration: isDesktop
              ? BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor, width: 1),
                )
              : null,
          child: Column(
            children: [
              // Custom Borderless Draggable Title Bar (Windows desktop only)
              if (isDesktop) ...[
                _CustomTitleBar(
                  isDark: isDark,
                  isConnected: isConnected,
                  onMinimize: WindowControls.minimize,
                  onClose: _handleClose,
                ),
                Divider(height: 1, thickness: 1, color: Theme.of(context).dividerColor),
              ],

            // NetMod-style Slim Left Icon Rail + Active Workspace + Floating Play FAB
            Expanded(
              child: Stack(
                children: [
                  Row(
                    children: [
                      _SlimLeftRail(
                        selectedIndex: _selectedNav,
                        isDark: isDark,
                        onSelect: (idx) => setState(() => _selectedNav = idx),
                        onHostToIP: () => showHostToIPDialog(context, c),
                      ),
                      VerticalDivider(width: 1, thickness: 1, color: Theme.of(context).dividerColor),
                      Expanded(child: pages[_selectedNav]),
                    ],
                  ),

                  // Persistent Animated Radar Ping + Play / Stop Floating Controls
                  Positioned(
                    right: 14,
                    bottom: 16,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _FloatingPingButton(
                          controller: c,
                          isConnected: isConnected,
                        ),
                        const SizedBox(height: 10),
                        FloatingActionButton(
                          heroTag: 'v2connect-play-fab',
                          tooltip: isConnected ? 'Disconnect' : 'Connect',
                          backgroundColor:
                              isConnected ? const Color(0xFF00E5A0) : cs.primary,
                          foregroundColor:
                              isConnected ? const Color(0xFF0D1117) : Colors.white,
                          elevation: 5,
                          shape: const CircleBorder(),
                          onPressed:
                              c.isCoreReady && !c.isBusy ? _handlePlayFab : null,
                          child: Icon(
                            isConnected
                                ? Icons.stop_rounded
                                : Icons.play_arrow_rounded,
                            size: 30,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _FloatingPingButton extends StatefulWidget {
  final AppController controller;
  final bool isConnected;

  const _FloatingPingButton({
    required this.controller,
    required this.isConnected,
  });

  @override
  State<_FloatingPingButton> createState() => _FloatingPingButtonState();
}

class _FloatingPingButtonState extends State<_FloatingPingButton>
    with TickerProviderStateMixin {
  late final AnimationController _radarCtrl;
  late final AnimationController _resultBurstCtrl;
  bool _wasPinging = false;
  bool _hovered = false;
  bool _pressed = false;
  int _lastMeasuredMs = -1;

  @override
  void initState() {
    super.initState();
    _radarCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );
    _resultBurstCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void didUpdateWidget(covariant _FloatingPingButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pinging = widget.controller.isPinging;
    final active = widget.controller.activeProfile;
    final ms = widget.isConnected
        ? widget.controller.status.lastPingMs
        : (active != null ? (widget.controller.profileLatencies[active.id] ?? -1) : -1);

    if (pinging && !_wasPinging) {
      _radarCtrl.repeat();
    } else if (!pinging && _wasPinging) {
      _radarCtrl.stop();
      _radarCtrl.reset();
      _resultBurstCtrl.forward(from: 0);
    } else if (!pinging && ms >= 0 && ms != _lastMeasuredMs) {
      _resultBurstCtrl.forward(from: 0);
    }
    _wasPinging = pinging;
    _lastMeasuredMs = ms;
  }

  @override
  void dispose() {
    _radarCtrl.dispose();
    _resultBurstCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pinging = widget.controller.isPinging;
    final active = widget.controller.activeProfile;
    final ms = widget.isConnected
        ? widget.controller.status.lastPingMs
        : (active != null ? (widget.controller.profileLatencies[active.id] ?? -1) : -1);

    final Color accentColor = pinging
        ? const Color(0xFF38BDF8)
        : ms >= 0
            ? (ms < 300
                ? const Color(0xFF00E5A0)
                : ms < 900
                    ? const Color(0xFFF59E0B)
                    : cs.error)
            : cs.primary;

    final bool canTap = widget.controller.isCoreReady && !pinging;

    return Tooltip(
      message: widget.isConnected
          ? 'Test real HTTPS 204 latency through tunnel'
          : 'TCP ping selected server',
      child: MouseRegion(
        cursor: canTap ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          onTapDown: canTap ? (_) => setState(() => _pressed = true) : null,
          onTapUp: canTap ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: () => setState(() => _pressed = false),
          onTap: canTap ? widget.controller.triggerPing : null,
          child: AnimatedBuilder(
            animation: Listenable.merge([_radarCtrl, _resultBurstCtrl]),
            builder: (context, child) {
              // Elastic pop when a fresh latency arrives
              double burstScale = 1.0;
              if (_resultBurstCtrl.isAnimating) {
                final t = _resultBurstCtrl.value;
                burstScale = 1.0 + math.sin(t * math.pi) * 0.12;
              }
              final hoverScale = _pressed
                  ? 0.91
                  : (_hovered ? 1.06 : 1.0);

              return SizedBox(
                width: 60,
                height: 60,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Expanding sonar waves while pinging or completion pulse ring
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _PingRadarPainter(
                          radarProgress: pinging ? _radarCtrl.value : 0,
                          isPinging: pinging,
                          burstProgress: _resultBurstCtrl.isAnimating
                              ? _resultBurstCtrl.value
                              : 0,
                          color: accentColor,
                        ),
                      ),
                    ),
                    // Circular tactile Ping button
                    Transform.scale(
                      scale: hoverScale * burstScale,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: cs.surface,
                          border: Border.all(
                            color: accentColor.withValues(alpha: pinging ? 0.95 : 0.72),
                            width: pinging ? 2.0 : 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accentColor.withValues(
                                alpha: pinging
                                    ? 0.36
                                    : (_hovered ? 0.28 : 0.16),
                              ),
                              blurRadius: pinging ? 14 : (_hovered ? 11 : 7),
                              spreadRadius: pinging ? 1 : 0,
                            ),
                          ],
                        ),
                        child: Center(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            switchInCurve: Curves.easeOutBack,
                            switchOutCurve: Curves.easeIn,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(scale: anim, child: child),
                            ),
                            child: pinging
                                ? Icon(
                                    Icons.radar_rounded,
                                    key: const ValueKey('ping-active'),
                                    size: 22,
                                    color: accentColor,
                                  )
                                : ms >= 0
                                    ? Column(
                                        key: ValueKey('ping-$ms'),
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            '$ms',
                                            style: TextStyle(
                                              fontFamily: 'Consolas',
                                              fontSize: ms >= 1000 ? 11 : 12.5,
                                              fontWeight: FontWeight.w800,
                                              height: 1.0,
                                              color: accentColor,
                                            ),
                                          ),
                                          Text(
                                            'ms',
                                            style: TextStyle(
                                              fontSize: 8.5,
                                              fontWeight: FontWeight.w700,
                                              height: 1.05,
                                              color: accentColor.withValues(alpha: 0.8),
                                            ),
                                          ),
                                        ],
                                      )
                                    : Column(
                                        key: const ValueKey('ping-idle'),
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.network_ping_rounded,
                                            size: 16,
                                            color: accentColor,
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            'PING',
                                            style: TextStyle(
                                              fontFamily: 'Consolas',
                                              fontSize: 8.5,
                                              fontWeight: FontWeight.w800,
                                              height: 1.0,
                                              letterSpacing: 0.4,
                                              color: accentColor,
                                            ),
                                          ),
                                        ],
                                      ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PingRadarPainter extends CustomPainter {
  final double radarProgress;
  final bool isPinging;
  final double burstProgress;
  final Color color;

  _PingRadarPainter({
    required this.radarProgress,
    required this.isPinging,
    required this.burstProgress,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const baseRadius = 22.0;
    final maxRadius = size.width / 2;

    if (isPinging) {
      // Two staggered sonar pulse waves expanding outward
      for (final phase in const [0.0, 0.5]) {
        final t = (radarProgress + phase) % 1.0;
        final radius = baseRadius + (maxRadius - baseRadius) * t;
        final alpha = (1.0 - t) * 0.55;
        final wavePaint = Paint()
          ..color = color.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * (1.0 - t * 0.5);
        canvas.drawCircle(center, radius, wavePaint);
      }

      // Rotating radar sweep arc around the button rim
      final arcRect = Rect.fromCircle(center: center, radius: baseRadius + 2.5);
      final sweepPaint = Paint()
        ..color = color.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        arcRect,
        radarProgress * math.pi * 2,
        math.pi * 0.7,
        false,
        sweepPaint,
      );
    }

    // Crisp single ring burst when ping finishes with a result
    if (burstProgress > 0 && burstProgress < 1) {
      final eased = Curves.easeOutCubic.transform(burstProgress);
      final radius = baseRadius + (maxRadius - baseRadius) * eased;
      final burstPaint = Paint()
        ..color = color.withValues(alpha: (1.0 - eased) * 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * (1.0 - eased * 0.6);
      canvas.drawCircle(center, radius, burstPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PingRadarPainter old) =>
      old.radarProgress != radarProgress ||
      old.isPinging != isPinging ||
      old.burstProgress != burstProgress ||
      old.color != color;
}

class _SlimLeftRail extends StatelessWidget {
  final int selectedIndex;
  final bool isDark;
  final ValueChanged<int> onSelect;
  final VoidCallback onHostToIP;

  const _SlimLeftRail({
    required this.selectedIndex,
    required this.isDark,
    required this.onSelect,
    required this.onHostToIP,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = isDark ? const Color(0xFF0A0E14) : const Color(0xFFF0F2F5);

    return Container(
      width: 52,
      color: bg,
      child: Column(
        children: [
          _railItem(context, 0, Icons.home_rounded, 'Home', cs),
          _railItem(context, 1, Icons.article_outlined, 'Logs', cs),
          _railItem(context, 2, Icons.location_on_outlined, 'IP Geo Lookup', cs),
          // Exact NetMod Image 5: instant "Host to IP" popup modal!
          Tooltip(
            message: 'Host to IP',
            child: InkWell(
              onTap: onHostToIP,
              child: SizedBox(
                width: 52,
                height: 48,
                child: Icon(
                  Icons.dns_outlined,
                  size: 21,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
          _railItem(context, 3, Icons.cloud_done_outlined, 'Host Checker', cs),
          _railItem(context, 4, Icons.terminal_rounded, 'Payload Tools', cs),
          _railItem(context, 5, Icons.shield_outlined, '.vc & Subs', cs),
          const Spacer(),
          _railItem(context, 6, Icons.settings_outlined, 'Settings & Routing', cs),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _railItem(
    BuildContext context,
    int index,
    IconData icon,
    String tooltip,
    ColorScheme cs,
  ) {
    final active = selectedIndex == index;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () => onSelect(index),
        child: Container(
          width: 52,
          height: 48,
          decoration: BoxDecoration(
            color: active ? cs.primary.withValues(alpha: 0.14) : Colors.transparent,
            border: active
                ? Border(left: BorderSide(color: cs.primary, width: 3))
                : null,
          ),
          child: Icon(
            icon,
            size: 21,
            color: active ? cs.primary : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _CustomTitleBar extends StatelessWidget {
  final bool isDark;
  final bool isConnected;
  final VoidCallback onMinimize;
  final VoidCallback onClose;

  const _CustomTitleBar({
    required this.isDark,
    required this.isConnected,
    required this.onMinimize,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => WindowControls.startDrag(),
      child: Container(
        height: 40,
        padding: const EdgeInsets.only(left: 12, right: 6),
        color: isDark ? const Color(0xFF0A0E14) : Colors.white,
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: cs.primary),
              ),
              child: Icon(Icons.bolt_rounded, color: cs.primary, size: 14),
            ),
            const SizedBox(width: 8),
            const Text(
              'V2connect',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
            ),
            const SizedBox(width: 7),
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: isConnected ? const Color(0xFF00E5A0) : const Color(0xFF6E7681),
                shape: BoxShape.circle,
              ),
            ),
            const Spacer(),
            _CaptionBtn(
              tooltip: 'Minimize',
              icon: Icons.remove_rounded,
              hoverColor: cs.onSurface.withValues(alpha: 0.1),
              onTap: onMinimize,
            ),
            const SizedBox(width: 2),
            _CaptionBtn(
              tooltip: 'Close',
              icon: Icons.close_rounded,
              hoverColor: const Color(0xFFDC2626),
              onTap: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

class _CaptionBtn extends StatefulWidget {
  final String tooltip;
  final IconData icon;
  final Color hoverColor;
  final VoidCallback onTap;

  const _CaptionBtn({
    required this.tooltip,
    required this.icon,
    required this.hoverColor,
    required this.onTap,
  });

  @override
  State<_CaptionBtn> createState() => _CaptionBtnState();
}

class _CaptionBtnState extends State<_CaptionBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            width: 30,
            height: 26,
            decoration: BoxDecoration(
              color: _hovered ? widget.hoverColor : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              widget.icon,
              size: 15,
              color: _hovered ? Colors.white : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
