import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../core_bridge/models.dart';
import '../core_bridge/v2core_ffi.dart';
import '../core_bridge/window_controls.dart';
import 'storage.dart';

class AppController extends ChangeNotifier {
  V2CoreBridge? _bridge;
  String? bridgeError;
  String coreVersion = 'not loaded';
  String hwid = 'unknown';

  EngineStatus status = const EngineStatus();
  TrafficStats stats = const TrafficStats();
  final List<CoreLogEntry> logs = [];
  int _lastLogSeq = 0;

  RuntimeSettings settings = RuntimeSettings();
  bool isBusy = false;
  bool isPinging = false;
  bool isBatchPinging = false;
  bool isCheckingHosts = false;
  bool isLookingUpGeo = false;
  bool isHotspotBusy = false;
  bool _isRefreshingHotspot = false;
  String? lastBanner;
  String? lastActionError;
  String? hotspotError;
  HotspotStatus hotspot = const HotspotStatus();

  final List<V2Profile> profiles = [];
  final List<SubscriptionItem> subscriptions = [];
  final List<SavedPayload> savedPayloads = [];
  final Map<String, int> profileLatencies = {};
  List<HostCheckResult> hostCheckResults = [];
  IPGeoResult? ipGeoResult;
  String? ipGeoError;
  List<String> runningProcesses = [];
  List<String> localIPs = [];

  // Rolling 32-sample live throughput history (bytes/sec) for the sparkline graph.
  static const int maxSpeedSamples = 32;
  final List<double> downSpeedHistory = List<double>.filled(maxSpeedSamples, 0, growable: true);
  final List<double> upSpeedHistory = List<double>.filled(maxSpeedSamples, 0, growable: true);
  DateTime? _connectedAtLocal;
  bool _lastTrayConnected = false;
  String _lastTrayProfile = '';
  String _lastNotifiedState = 'disconnected';
  String _lastConnectedName = '';
  int _lastSessionDownBytes = 0;
  int _lastSessionUpBytes = 0;
  int _liveBannerTick = 0;
  bool startWithWindows = false;
  bool isElevated = false;
  String androidShareIP = '192.168.43.1';
  String _lastNetworkStateKey = '';
  int _desktopNetPollTick = 0;

  int selectedProfileIndex = -1;
  Timer? _pollTimer;

  V2Profile? get activeProfile =>
      (profiles.isEmpty || selectedProfileIndex < 0 || selectedProfileIndex >= profiles.length)
          ? null
          : profiles[selectedProfileIndex];

  bool get hasProfiles => profiles.isNotEmpty;
  bool get isCoreReady => _bridge != null;
  bool get isLanShareEnabled => settings.listenAddr == '0.0.0.0';
  bool get isDarkTheme => settings.darkTheme;

  Duration get sessionDuration {
    if (!status.isConnected) return Duration.zero;
    final start = status.connectedSince ?? _connectedAtLocal;
    if (start == null) return Duration.zero;
    final diff = DateTime.now().toUtc().difference(start.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  void init({bool loadPersisted = true}) {
    _loadDefaults();
    if (loadPersisted) {
      _restoreFromDisk();
    }

    try {
      _bridge = V2CoreBridge.load();
      coreVersion = _bridge!.version();
      hwid = _bridge!.getHWID();
      status = _bridge!.getStatus();
      localIPs = _bridge!.getLocalIPs();
      final bootLogs = _bridge!.pollLogs(0);
      if (bootLogs.isNotEmpty) {
        logs.addAll(bootLogs);
        _lastLogSeq = bootLogs.last.seq;
      }
      bridgeError = null;
      if (Platform.isWindows) {
        try {
          startWithWindows = _bridge!.getAutoStart();
        } catch (_) {}
        unawaited(WindowControls.isElevated().then((v) {
          isElevated = v;
          notifyListeners();
        }));
        if (localIPs.isEmpty) {
          _lastNetworkStateKey = 'OFFLINE';
          appendLocalLog('WARN', 'NET', 'Disconnected from Network');
        } else {
          _lastNetworkStateKey = localIPs.join(',');
        }
      } else if (Platform.isAndroid) {
        unawaited(WindowControls.getAndroidNetworkInfo().then((info) {
          if (info != null) {
            handleAndroidNetworkUpdate(info);
          } else {
            unawaited(refreshAndroidShareIP());
          }
        }));
      }
      _startPolling();
      _syncTray(force: true);

      if (loadPersisted && settings.autoRefreshSubs && subscriptions.isNotEmpty) {
        unawaited(refreshAllSubscriptions());
      }
      if (loadPersisted &&
          settings.autoConnectOnLaunch &&
          activeProfile != null &&
          !activeProfile!.vcRequiresPassword) {
        unawaited(toggleConnect());
      }
    } catch (e) {
      bridgeError = e.toString();
    }
    notifyListeners();
  }

  void _loadDefaults() {
    profiles
      ..clear()
      ..addAll([
        V2Profile(
          id: 'direct-fast',
          name: 'Direct Local Fast',
          protocol: 'direct',
          address: '127.0.0.1',
          port: 0,
        ),
        V2Profile(
          id: 'ssh-http-sample',
          name: 'SSH + HTTP Sample',
          protocol: 'ssh',
          address: 'ssh.example.com',
          port: 80,
          username: 'user',
          password: '',
          proxyType: 'http',
          responseStatus: '200 Connection established',
          responsePosition: 'pre_request',
          payload:
              'GET / [protocol][crlf]Host: [sni][crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf][crlf]',
        ),
        V2Profile(
          id: 'vless-reality-sample',
          name: 'VLESS + REALITY Sample',
          protocol: 'vless',
          address: 'sg.example.com',
          port: 443,
          uuid: '00000000-0000-0000-0000-000000000000',
          flow: 'xtls-rprx-vision',
          tlsEnabled: true,
          sni: 'www.cloudflare.com',
          fingerprint: 'chrome',
        ),
      ]);
    selectedProfileIndex = profiles.isEmpty ? -1 : 0;
  }

  void _restoreFromDisk() {
    final data = AppStorage.loadRaw();
    if (data == null) return;
    if (data.containsKey('profiles')) {
      final rawProfiles = (data['profiles'] as List<dynamic>?) ?? const [];
      profiles
        ..clear()
        ..addAll(rawProfiles.map((e) => V2Profile.fromJson(e as Map<String, dynamic>)));
    }
    final rawSubs = (data['subscriptions'] as List<dynamic>?) ?? const [];
    subscriptions
      ..clear()
      ..addAll(rawSubs.map((e) => SubscriptionItem.fromJson(e as Map<String, dynamic>)));

    final rawPayloads = (data['saved_payloads'] as List<dynamic>?) ?? const [];
    savedPayloads
      ..clear()
      ..addAll(rawPayloads.map((e) => SavedPayload.fromJson(e as Map<String, dynamic>)));

    if (data['settings'] is Map<String, dynamic>) {
      settings = RuntimeSettings.fromJson(data['settings'] as Map<String, dynamic>);
    }
    if (profiles.isEmpty) {
      selectedProfileIndex = -1;
    } else {
      final idx = (data['selected_index'] as int?) ?? 0;
      selectedProfileIndex = idx.clamp(0, profiles.length - 1);
    }
  }

  void _persist() {
    AppStorage.save(
      profiles: profiles,
      selectedIndex: selectedProfileIndex,
      subscriptions: subscriptions,
      savedPayloads: savedPayloads,
      settings: settings,
    );
  }

  void _syncTray({bool force = false}) {
    final conn = status.isConnected;
    final prof = status.activeProfile;
    final tip = conn
        ? 'V2connect • ${prof.isNotEmpty ? prof : "Connected"} | ↓${_fmtBytes(stats.downloadBytes)} ↑${_fmtBytes(stats.uploadBytes)}'
        : status.isReconnecting
            ? 'V2connect — Reconnecting...'
            : 'V2connect — Disconnected';
    if (!force && conn == _lastTrayConnected && prof == _lastTrayProfile && !conn) {
      return;
    }
    _lastTrayConnected = conn;
    _lastTrayProfile = prof;
    unawaited(WindowControls.updateTrayStatus(connected: conn, tooltip: tip));
  }

  void _syncNotifications() {
    final cur = status.state;
    final profName = status.activeProfile.isNotEmpty
        ? status.activeProfile
        : (_lastConnectedName.isNotEmpty ? _lastConnectedName : (activeProfile?.name ?? 'Server'));

    if (cur == 'connected') {
      _lastConnectedName = profName;
      _lastSessionDownBytes = stats.downloadBytes;
      _lastSessionUpBytes = stats.uploadBytes;
    }

    // 1. State transition event notifications (Connected / Reconnecting / Disconnected)
    if (cur != _lastNotifiedState) {
      final prev = _lastNotifiedState;
      _lastNotifiedState = cur;

      if (settings.enableNotifications) {
        if (cur == 'connected') {
          unawaited(WindowControls.showNotification(
            title: 'V2connect — Connected',
            body: '$profName is connected (init ${status.startupMs}ms)',
          ));
        } else if (cur == 'reconnecting') {
          unawaited(WindowControls.showNotification(
            title: 'V2connect — Reconnecting',
            body: 'Connection to $profName dropped. Reconnecting to server...',
          ));
        } else if (cur == 'disconnected' && (prev == 'connected' || prev == 'reconnecting')) {
          unawaited(WindowControls.showNotification(
            title: 'V2connect — Disconnected',
            body: '$profName closed • Used ↓${_fmtBytes(_lastSessionDownBytes)} ↑${_fmtBytes(_lastSessionUpBytes)}',
          ));
        }
      }

      if (cur == 'disconnected' || cur == 'error') {
        unawaited(WindowControls.hideLiveBanner());
      }
    }

    // 2. Permanent live data-usage notification while connected (refreshed every 1s)
    if (cur == 'connected' && settings.enableNotifications) {
      _liveBannerTick++;
      if (_liveBannerTick >= 2) {
        _liveBannerTick = 0;
        final statsLine =
            '↓${_fmtBytes(stats.downloadBytes)} ↑${_fmtBytes(stats.uploadBytes)} • ↓${_fmtBytes(stats.downloadSpeedBps)}/s';
        unawaited(WindowControls.updateLiveBanner(
          title: 'V2connect • $profName',
          stats: statsLine,
        ));
      }
    }
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)}GB';
  }

  void _resetSpeedHistory() {
    for (int i = 0; i < downSpeedHistory.length; i++) {
      downSpeedHistory[i] = 0;
      upSpeedHistory[i] = 0;
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final b = _bridge;
      if (b == null) return;
      try {
        status = b.getStatus();
        stats = b.getStats();

        if (status.isConnected) {
          _connectedAtLocal ??= status.connectedSince ?? DateTime.now().toUtc();
          downSpeedHistory
            ..removeAt(0)
            ..add(stats.downloadSpeedBps.toDouble());
          upSpeedHistory
            ..removeAt(0)
            ..add(stats.uploadSpeedBps.toDouble());
        } else {
          if (_connectedAtLocal != null) {
            _connectedAtLocal = null;
            _resetSpeedHistory();
          }
        }

        final fresh = b.pollLogs(_lastLogSeq);
        if (fresh.isNotEmpty) {
          logs.addAll(fresh);
          if (logs.length > 1000) {
            logs.removeRange(0, logs.length - 1000);
          }
          _lastLogSeq = fresh.last.seq;
        }
        if (Platform.isWindows) {
          _desktopNetPollTick++;
          if (_desktopNetPollTick >= 6) {
            _desktopNetPollTick = 0;
            _checkDesktopNetworkChange(b);
          }
        }
        _syncTray();
        _syncNotifications();
        notifyListeners();
      } catch (_) {}
    });
  }

  void toggleTheme() {
    settings.darkTheme = !settings.darkTheme;
    _persist();
    notifyListeners();
  }

  void selectProfile(int index) {
    if (index < 0 || index >= profiles.length) return;
    selectedProfileIndex = index;
    lastActionError = null;
    _persist();
    notifyListeners();
  }

  void addProfile(V2Profile profile) {
    profiles.add(profile);
    selectedProfileIndex = profiles.length - 1;
    _persist();
    notifyListeners();
  }

  void replaceProfile(int index, V2Profile updated) {
    if (index < 0 || index >= profiles.length) return;
    profiles[index] = updated;
    _persist();
    notifyListeners();
  }

  void duplicateProfile(int index) {
    if (index < 0 || index >= profiles.length) return;
    final copy = profiles[index].duplicate();
    profiles.insert(index + 1, copy);
    selectedProfileIndex = index + 1;
    _persist();
    notifyListeners();
  }

  void moveProfile(int index, int delta) {
    final target = index + delta;
    if (index < 0 || index >= profiles.length) return;
    if (target < 0 || target >= profiles.length) return;
    final item = profiles.removeAt(index);
    profiles.insert(target, item);
    if (selectedProfileIndex == index) {
      selectedProfileIndex = target;
    } else if (selectedProfileIndex == target) {
      selectedProfileIndex = index;
    }
    _persist();
    notifyListeners();
  }

  void deleteProfile(int index) {
    if (index < 0 || index >= profiles.length) return;
    final removed = profiles.removeAt(index);
    profileLatencies.remove(removed.id);
    if (profiles.isEmpty) {
      selectedProfileIndex = -1;
    } else if (selectedProfileIndex >= profiles.length) {
      selectedProfileIndex = profiles.length - 1;
    } else if (index < selectedProfileIndex) {
      selectedProfileIndex--;
    }
    _persist();
    notifyListeners();
  }

  void updateActiveProfile(void Function(V2Profile p) updater) {
    final p = activeProfile;
    if (p == null) return;
    updater(p);
    _persist();
    notifyListeners();
  }

  void savePayloadPreset({
    required String name,
    required String host,
    required String payload,
  }) {
    final trimmed = payload.trim();
    if (trimmed.isEmpty) return;
    savedPayloads.insert(
      0,
      SavedPayload(
        id: 'pay-${DateTime.now().microsecondsSinceEpoch}',
        name: name.trim().isEmpty ? (host.trim().isEmpty ? 'Custom Payload' : host.trim()) : name.trim(),
        host: host.trim(),
        payload: trimmed,
      ),
    );
    _persist();
    notifyListeners();
  }

  void deleteSavedPayload(String id) {
    savedPayloads.removeWhere((p) => p.id == id);
    _persist();
    notifyListeners();
  }

  /// Exports all profiles, subscriptions, and saved payloads to a portable JSON backup file.
  Future<String?> exportBackupToFile() async {
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final path = await WindowControls.pickSaveJsonFile('v2connect-backup-$stamp.json');
    if (path == null || path.isEmpty) return null;
    final data = {
      'app': 'V2connect',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'profiles': profiles.map((p) => p.toJson()).toList(),
      'subscriptions': subscriptions.map((s) => s.toJson()).toList(),
      'saved_payloads': savedPayloads.map((p) => p.toJson()).toList(),
    };
    await File(path).writeAsString(const JsonEncoder.withIndent('  ').convert(data), flush: true);
    return path;
  }

  /// Imports profiles (and optional saved payloads / subscriptions) from a JSON backup file.
  Future<int> importBackupFromFile() async {
    final path = await WindowControls.pickOpenJsonFile();
    if (path == null || path.isEmpty) return 0;
    final raw = jsonDecode(await File(path).readAsString());
    int added = 0;
    if (raw is Map<String, dynamic>) {
      final rawProfs = (raw['profiles'] as List<dynamic>?) ?? const [];
      for (final item in rawProfs) {
        if (item is Map<String, dynamic>) {
          final p = V2Profile.fromJson(item);
          if (!profiles.any((e) => e.id == p.id)) {
            profiles.add(p);
            added++;
          }
        }
      }
      final rawPays = (raw['saved_payloads'] as List<dynamic>?) ?? const [];
      for (final item in rawPays) {
        if (item is Map<String, dynamic>) {
          final sp = SavedPayload.fromJson(item);
          if (!savedPayloads.any((e) => e.id == sp.id)) {
            savedPayloads.add(sp);
          }
        }
      }
      final rawSubs = (raw['subscriptions'] as List<dynamic>?) ?? const [];
      for (final item in rawSubs) {
        if (item is Map<String, dynamic>) {
          final s = SubscriptionItem.fromJson(item);
          if (!subscriptions.any((e) => e.url == s.url)) {
            subscriptions.add(s);
          }
        }
      }
    }
    if (added > 0 && selectedProfileIndex < 0 && profiles.isNotEmpty) {
      selectedProfileIndex = 0;
    }
    _persist();
    notifyListeners();
    return added;
  }

  /// Exports all current session logs to a .txt file via native Windows Save dialog.
  Future<String?> exportLogsToFile() async {
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final path = await WindowControls.pickSaveTextFile('v2connect-logs-$stamp.txt');
    if (path == null || path.isEmpty) return null;
    final text = logs
        .map((e) {
          final ts = e.timestamp.length >= 8 ? e.timestamp.substring(0, 8) : e.timestamp;
          return '[$ts] [${e.level}] [${e.tag}] ${e.message}';
        })
        .join('\n');
    await File(path).writeAsString(text, flush: true);
    return path;
  }

  /// Imports a share URI (vless://, vmess://, trojan://, ss://, hy2://, ssh://)
  /// OR an encrypted vc:// config directly onto the Home profile cards list.
  V2Profile importFromText(String rawText) {
    final b = _bridge;
    if (b == null) throw StateError('v2core.dll is not loaded');
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      throw Exception('Clipboard is empty');
    }

    if (trimmed.startsWith('vc://')) {
      final b64 = _normalizeVCBase64(trimmed);
      return _addLockedVCProfile(b64);
    }

    final lines = trimmed
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    V2Profile? lastAdded;
    for (final line in lines) {
      if (line.startsWith('vc://')) {
        lastAdded = _addLockedVCProfile(_normalizeVCBase64(line));
      } else {
        final p = b.parseURI(line);
        addProfile(p);
        lastAdded = p;
      }
    }
    if (lastAdded == null) {
      throw Exception('No valid config found');
    }
    return lastAdded;
  }

  /// Opens a native Windows .vc file picker and adds the imported config card to Home.
  Future<V2Profile?> importFromVCFile() async {
    final path = await WindowControls.pickOpenVCFile();
    if (path == null || path.isEmpty) return null;
    return importVCFileFromPath(path);
  }

  /// Imports a .vc config file directly from a filesystem path (used by file picker
  /// and Windows Explorer double-click association).
  Future<V2Profile?> importVCFileFromPath(String path) async {
    final file = File(path);
    if (!file.existsSync()) return null;
    final bytes = await file.readAsBytes();
    final b64 = base64Encode(bytes);
    return _addLockedVCProfile(b64);
  }

  /// Registers .vc files in Windows HKCU so double-clicking any .vc file opens V2connect.
  void registerVCFileAssociation() {
    final b = _bridge;
    if (b == null) throw StateError('v2core.dll is not loaded');
    b.registerVCFileAssociation(Platform.resolvedExecutable);
  }

  V2Profile _addLockedVCProfile(String vcBase64) {
    final b = _bridge;
    if (b == null) throw StateError('v2core.dll is not loaded');
    final hdr = b.inspectVC(vcBase64);
    final lock = (hdr['lock'] as Map<String, dynamic>?) ?? const {};
    final prof = V2Profile(
      id: 'vc-${DateTime.now().millisecondsSinceEpoch}',
      name: (hdr['name'] ?? 'Locked Config') as String,
      protocol: (hdr['protocol'] ?? 'vless') as String,
      isLockedVC: true,
      vcBase64: vcBase64,
      vcAuthor: (hdr['author'] ?? '') as String,
      vcBanner: (hdr['banner_note'] ?? '') as String,
      vcRequiresPassword: (lock['require_password'] ?? false) as bool,
      vcAllowEditSNI: (lock['allow_edit_sni'] ?? false) as bool,
    );
    addProfile(prof);
    return prof;
  }

  Future<int> addAndRefreshSubscription(String name, String url) async {
    final b = _bridge;
    if (b == null) throw StateError('v2core.dll is not loaded');
    final parsed = await Future<List<V2Profile>>(() => b.fetchSubscription(url));
    final sub = SubscriptionItem(
      id: 'sub-${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'Subscription' : name.trim(),
      url: url.trim(),
      nodeCount: parsed.length,
      lastUpdated: DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' '),
    );
    subscriptions.add(sub);
    profiles.addAll(parsed);
    if (parsed.isNotEmpty) {
      selectedProfileIndex = profiles.length - parsed.length;
    }
    _persist();
    notifyListeners();
    return parsed.length;
  }

  Future<int> refreshSubscription(SubscriptionItem sub) async {
    final b = _bridge;
    if (b == null) throw StateError('v2core.dll is not loaded');
    final parsed = await Future<List<V2Profile>>(() => b.fetchSubscription(sub.url));
    sub.nodeCount = parsed.length;
    sub.lastUpdated = DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' ');
    for (final p in parsed) {
      final existingIdx = profiles.indexWhere((x) => x.id == p.id);
      if (existingIdx >= 0) {
        profiles[existingIdx] = p;
      } else {
        profiles.add(p);
      }
    }
    if (selectedProfileIndex < 0 && profiles.isNotEmpty) {
      selectedProfileIndex = 0;
    }
    _persist();
    notifyListeners();
    return parsed.length;
  }

  Future<void> refreshAllSubscriptions() async {
    for (final sub in List<SubscriptionItem>.from(subscriptions)) {
      try {
        await refreshSubscription(sub);
      } catch (_) {}
    }
  }

  void deleteSubscription(int idx) {
    if (idx < 0 || idx >= subscriptions.length) return;
    subscriptions.removeAt(idx);
    _persist();
    notifyListeners();
  }

  Future<V2Profile?> pingAllServers({bool autoSelectFastest = true}) async {
    final b = _bridge;
    if (b == null || isBatchPinging || profiles.isEmpty) return null;
    isBatchPinging = true;
    notifyListeners();

    try {
      final testable = profiles.where((p) => !p.isLockedVC && p.port > 0).toList();
      final results = await Future<Map<String, int>>(() => b.batchPing(testable));
      profileLatencies
        ..clear()
        ..addAll(results);

      int bestIdx = -1;
      int bestMs = 1 << 30;
      for (int i = 0; i < profiles.length; i++) {
        final ms = results[profiles[i].id] ?? -1;
        if (ms >= 0 && ms < bestMs && profiles[i].protocol != 'direct') {
          bestMs = ms;
          bestIdx = i;
        }
      }
      if (autoSelectFastest && bestIdx >= 0) {
        selectedProfileIndex = bestIdx;
        _persist();
        return profiles[bestIdx];
      }
      return bestIdx >= 0 ? profiles[bestIdx] : null;
    } finally {
      isBatchPinging = false;
      notifyListeners();
    }
  }

  void setMode(String mode) {
    settings.mode = mode;
    _persist();
    notifyListeners();
  }

  void setRoutingSettings({
    int? httpPort,
    int? socksPort,
    bool? lanShare,
    bool? enableIPv6,
    bool? autoReconnect,
    bool? killSwitch,
    bool? minimizeToTray,
    bool? autoRefreshSubs,
    bool? autoConnectOnLaunch,
    bool? enableNotifications,
    String? remoteDNS,
  }) {
    if (httpPort != null && httpPort > 0 && httpPort <= 65535) settings.httpPort = httpPort;
    if (socksPort != null && socksPort > 0 && socksPort <= 65535) settings.socksPort = socksPort;
    if (lanShare != null) settings.listenAddr = lanShare ? '0.0.0.0' : '127.0.0.1';
    if (enableIPv6 != null) settings.enableIPv6 = enableIPv6;
    if (autoReconnect != null) settings.autoReconnect = autoReconnect;
    if (killSwitch != null) settings.killSwitch = killSwitch;
    if (minimizeToTray != null) settings.minimizeToTray = minimizeToTray;
    if (autoRefreshSubs != null) settings.autoRefreshSubs = autoRefreshSubs;
    if (autoConnectOnLaunch != null) settings.autoConnectOnLaunch = autoConnectOnLaunch;
    if (enableNotifications != null) {
      settings.enableNotifications = enableNotifications;
      if (!enableNotifications) {
        unawaited(WindowControls.hideLiveBanner());
      }
    }
    if (remoteDNS != null && remoteDNS.trim().isNotEmpty) {
      settings.remoteDNS = remoteDNS.trim();
    }
    _persist();
    notifyListeners();
  }

  void setStartWithWindows(bool enabled) {
    final b = _bridge;
    if (b == null || !Platform.isWindows) return;
    b.setAutoStart(Platform.resolvedExecutable, enabled);
    startWithWindows = enabled;
    notifyListeners();
  }

  String formatShareURI(V2Profile profile) {
    final b = _bridge;
    if (b == null) throw StateError('v2core is not loaded');
    return b.formatURI(profile);
  }

  Future<bool> restartAsAdmin() async {
    if (status.isConnected || status.isConnecting) {
      await toggleConnect();
    }
    return WindowControls.restartAsAdmin();
  }

  Future<bool> allowHotspotFirewall() => WindowControls.allowHotspotFirewall(
        httpPort: settings.httpPort,
        socksPort: settings.socksPort,
      );

  void appendLocalLog(String level, String tag, String message) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}.000';
    logs.add(CoreLogEntry(
      seq: _lastLogSeq,
      timestamp: ts,
      level: level,
      tag: tag,
      message: message,
    ));
    if (logs.length > 1000) {
      logs.removeRange(0, logs.length - 1000);
    }
    notifyListeners();
  }

  void _checkDesktopNetworkChange(V2CoreBridge b) {
    try {
      final ips = b.getLocalIPs();
      localIPs = ips;
      if (ips.isEmpty) {
        if (_lastNetworkStateKey != 'OFFLINE') {
          _lastNetworkStateKey = 'OFFLINE';
          appendLocalLog('WARN', 'NET', 'Disconnected from Network');
        }
      } else {
        final key = ips.join(',');
        if (key != _lastNetworkStateKey) {
          _lastNetworkStateKey = key;
          appendLocalLog('INFO', 'NET', 'Network IP: ${ips.first}');
        }
      }
    } catch (_) {}
  }

  /// Android-only: handles startup & live Wi-Fi / Mobile Data changes pushed by Kotlin NetworkCallback.
  void handleAndroidNetworkUpdate(Map<String, dynamic> info) {
    final apIp = (info['apIp'] ?? '').toString().trim();
    if (apIp.isNotEmpty && apIp != '0.0.0.0') {
      androidShareIP = apIp;
    }

    final connected = (info['connected'] ?? false) as bool;
    final type = (info['type'] ?? 'Network').toString();
    final ip = (info['ip'] ?? '').toString().trim();

    if (!connected) {
      if (_lastNetworkStateKey != 'OFFLINE') {
        _lastNetworkStateKey = 'OFFLINE';
        appendLocalLog('WARN', 'NET', 'Disconnected from Network');
      }
      return;
    }

    final key = '$type|$ip';
    if (key != _lastNetworkStateKey) {
      _lastNetworkStateKey = key;
      if (ip.isNotEmpty) {
        appendLocalLog('INFO', 'NET', '$type IP: $ip');
      } else {
        appendLocalLog('INFO', 'NET', '$type connected');
      }
    } else {
      notifyListeners();
    }
  }

  /// Android-only: refreshes the phone's sharing IPv4 (Access Point / Hotspot).
  Future<void> refreshAndroidShareIP() async {
    if (!Platform.isAndroid) return;
    final ip = await WindowControls.getAndroidShareIP();
    if (ip.isNotEmpty) {
      androidShareIP = ip;
      notifyListeners();
    }
  }

  /// Android-only: toggles Network Tethering proxy sharing on port 8089 (`IP:8089`).
  Future<void> setAndroidTethering(bool enabled) async {
    if (!Platform.isAndroid) return;
    settings.listenAddr = enabled ? '0.0.0.0' : '127.0.0.1';
    if (enabled) {
      settings.httpPort = 8089;
    }
    _persist();
    if (enabled) {
      await refreshAndroidShareIP();
    }
    // If tunnel is currently active, rebind cleanly to the new listen address & port 8089.
    final b = _bridge;
    if (b != null && status.isConnected && activeProfile != null && !activeProfile!.isLockedVC) {
      try {
        b.stop();
        status = b.start(activeProfile!, settings);
        if (status.isConnected) {
          unawaited(WindowControls.startAndroidVpn(
            profileName: activeProfile!.name,
            httpPort: settings.httpPort,
            socksPort: settings.socksPort,
          ));
        }
      } catch (e) {
        lastActionError = e.toString().replaceFirst('Exception: ', '');
      }
    }
    notifyListeners();
  }

  void toggleBypassApp(String exeName) {
    final name = exeName.trim();
    if (name.isEmpty) return;
    if (settings.bypassApps.contains(name)) {
      settings.bypassApps.remove(name);
    } else {
      settings.bypassApps.add(name);
    }
    _persist();
    notifyListeners();
  }

  void refreshProcessesAndIPs() {
    final b = _bridge;
    if (b == null) return;
    try {
      runningProcesses = b.listProcesses();
      localIPs = b.getLocalIPs();
      notifyListeners();
    } catch (_) {}
  }

  /// Windows-only: queries native Windows Mobile Hotspot status without blocking UI frames.
  Future<void> refreshHotspotStatus() async {
    if (!Platform.isWindows) return;
    final b = _bridge;
    if (b == null || isHotspotBusy || _isRefreshingHotspot) return;
    _isRefreshingHotspot = true;
    hotspotError = null;
    try {
      final path = b.loadedPath;
      final hp = settings.httpPort;
      final sp = settings.socksPort;
      final shared = isLanShareEnabled;
      hotspot = await Isolate.run(
        () => V2CoreBridge.openAt(path).hotspotStatus(
          httpPort: hp,
          socksPort: sp,
          proxyShared: shared,
        ),
      );
    } catch (e) {
      hotspotError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      _isRefreshingHotspot = false;
      notifyListeners();
    }
  }

  /// Windows-only: starts native Windows Mobile Hotspot and integrates LAN proxy sharing (0.0.0.0).
  Future<void> startWindowsHotspot({
    required String ssid,
    required String passphrase,
  }) async {
    if (!Platform.isWindows) return;
    final b = _bridge;
    if (b == null || isHotspotBusy) return;

    isHotspotBusy = true;
    hotspotError = null;
    notifyListeners();

    try {
      // 1. Ensure LAN Proxy Share (0.0.0.0) is enabled so Hotspot clients can reach HTTP/SOCKS proxy.
      final wasLocalOnly = settings.listenAddr != '0.0.0.0';
      if (wasLocalOnly) {
        settings.listenAddr = '0.0.0.0';
        _persist();
      }

      // 2. If already connected on 127.0.0.1, rebind tunnel to 0.0.0.0 automatically (unlocked profile).
      if (wasLocalOnly && status.isConnected && activeProfile != null && !activeProfile!.isLockedVC) {
        b.stop();
        status = b.start(activeProfile!, settings);
      }

      // 3. Start Windows Mobile Hotspot on a background isolate.
      final path = b.loadedPath;
      final hp = settings.httpPort;
      final sp = settings.socksPort;
      hotspot = await Isolate.run(
        () => V2CoreBridge.openAt(path).hotspotStart(
          ssid: ssid,
          passphrase: passphrase,
          httpPort: hp,
          socksPort: sp,
        ),
      );
      localIPs = b.getLocalIPs();
    } catch (e) {
      hotspotError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      isHotspotBusy = false;
      notifyListeners();
    }
  }

  /// Windows-only: stops native Windows Mobile Hotspot cleanly.
  Future<void> stopWindowsHotspot() async {
    if (!Platform.isWindows) return;
    final b = _bridge;
    if (b == null || isHotspotBusy) return;

    isHotspotBusy = true;
    hotspotError = null;
    notifyListeners();

    try {
      final path = b.loadedPath;
      final hp = settings.httpPort;
      final sp = settings.socksPort;
      final shared = isLanShareEnabled;
      hotspot = await Isolate.run(
        () => V2CoreBridge.openAt(path).hotspotStop(
          httpPort: hp,
          socksPort: sp,
          proxyShared: shared,
        ),
      );
      localIPs = b.getLocalIPs();
    } catch (e) {
      hotspotError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      isHotspotBusy = false;
      notifyListeners();
    }
  }

  Future<ResolveHostResult> resolveHost(String hostname) async {
    final b = _bridge;
    if (b == null) throw StateError('v2core.dll is not loaded');
    return Future<ResolveHostResult>(() => b.resolveHost(hostname));
  }

  Future<void> lookupIPGeo([String ipOrEmpty = '']) async {
    final b = _bridge;
    if (b == null || isLookingUpGeo) return;
    isLookingUpGeo = true;
    ipGeoError = null;
    notifyListeners();
    try {
      ipGeoResult = await Future<IPGeoResult>(() => b.ipGeoLookup(ipOrEmpty));
    } catch (e) {
      ipGeoError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      isLookingUpGeo = false;
      notifyListeners();
    }
  }

  Future<void> runHostCheck({
    required List<String> hosts,
    required String method,
    required bool useHTTPS,
    String proxyAddr = '',
  }) async {
    final b = _bridge;
    if (b == null || isCheckingHosts) return;
    isCheckingHosts = true;
    notifyListeners();
    try {
      hostCheckResults = await Future<List<HostCheckResult>>(
        () => b.checkHosts(
          hosts: hosts,
          method: method,
          useHTTPS: useHTTPS,
          proxyAddr: proxyAddr,
        ),
      );
    } finally {
      isCheckingHosts = false;
      notifyListeners();
    }
  }

  void clearHostCheckResults() {
    hostCheckResults = [];
    notifyListeners();
  }

  Future<void> toggleConnect({String password = '', String overrideSNI = ''}) async {
    final b = _bridge;
    if (b == null || isBusy) return;

    if (!status.isConnected && !status.isConnecting && activeProfile == null) {
      lastActionError = 'No config selected. Add or import a config first.';
      notifyListeners();
      return;
    }

    isBusy = true;
    lastActionError = null;
    notifyListeners();

    try {
      if (status.isConnected || status.isConnecting || status.isReconnecting) {
        status = b.stop();
        lastBanner = null;
        _connectedAtLocal = null;
        _resetSpeedHistory();
        unawaited(WindowControls.hideLiveBanner());
      } else {
        final prof = activeProfile!;
        if (prof.isLockedVC && prof.vcBase64.isNotEmpty) {
          final res = b.startVC(
            vcBase64: prof.vcBase64,
            password: password,
            overrideSNI: overrideSNI,
            settings: settings,
          );
          final hdr = res['header'] as Map<String, dynamic>?;
          lastBanner = (hdr?['banner_note'] as String?) ?? '';
          status = EngineStatus.fromJson(res['status'] as Map<String, dynamic>);
        } else {
          status = b.start(prof, settings);
        }
        if (status.isConnected) {
          _connectedAtLocal = status.connectedSince ?? DateTime.now().toUtc();
          _resetSpeedHistory();
          if (Platform.isAndroid) {
            unawaited(WindowControls.startAndroidVpn(
              profileName: prof.name,
              httpPort: settings.httpPort,
              socksPort: settings.socksPort,
            ));
          }
        }
      }
      _syncTray(force: true);
      _syncNotifications();
    } catch (e) {
      lastActionError = e.toString().replaceFirst('Exception: ', '');
      try {
        status = b.getStatus();
      } catch (_) {}
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> triggerPing() async {
    final b = _bridge;
    if (b == null || isPinging) return;
    isPinging = true;
    notifyListeners();
    try {
      if (status.isConnected) {
        await Future<void>(() => b.testPing());
        status = b.getStatus();
      } else {
        final prof = activeProfile;
        if (prof != null && !prof.isLockedVC && prof.port > 0) {
          final results = await Future<Map<String, int>>(
            () => b.batchPing([prof]),
          );
          profileLatencies.addAll(results);
        }
      }
    } catch (e) {
      lastActionError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      isPinging = false;
      notifyListeners();
    }
  }

  Map<String, String> exportActiveToVC({
    required String author,
    required String bannerNote,
    required String password,
    required bool isLocked,
    required bool allowEditAuth,
    required bool allowEditSNI,
    String allowedHWID = '',
    int expiresInHours = 0,
  }) {
    final b = _bridge;
    if (b == null) throw StateError('v2core.dll is not loaded');
    final prof = activeProfile;
    if (prof == null) throw StateError('No active profile selected');
    final expiresAt = expiresInHours > 0
        ? (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000) +
            (expiresInHours * 3600)
        : 0;
    return b.exportVC(
      profile: prof,
      author: author,
      bannerNote: bannerNote,
      password: password,
      isLocked: isLocked,
      allowEditAuth: allowEditAuth,
      allowEditSNI: allowEditSNI,
      allowedHWID: allowedHWID,
      expiresAtUnix: expiresAt,
    );
  }

  Future<String?> saveVCBytesToDisk(
    String vcBase64, {
    String? suggestedName,
  }) async {
    final rawName = (suggestedName ?? activeProfile?.name ?? 'config').trim();
    final safe = rawName
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\-\. ]'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    final fileName = safe.isEmpty
        ? 'config.vc'
        : (safe.toLowerCase().endsWith('.vc') ? safe : '$safe.vc');
    final path = await WindowControls.pickSaveVCFile(fileName);
    if (path == null || path.isEmpty) return null;
    final bytes = base64Decode(vcBase64);
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  String _normalizeVCBase64(String input) {
    final trimmed = input.trim();
    if (trimmed.startsWith('vc://')) {
      final rawUrl = trimmed.substring(5);
      final bytes = base64Url.decode(base64Url.normalize(rawUrl));
      return base64Encode(bytes);
    }
    return trimmed;
  }

  String buildQuickPayload({
    required String method,
    required String host,
    required bool split,
    required bool frontInject,
    required bool keepAlive,
    required bool dualConnect,
  }) {
    final b = _bridge;
    if (b == null) return '';
    return b.buildPayload(
      method: method,
      host: host,
      split: split,
      frontInject: frontInject,
      keepAlive: keepAlive,
      dualConnect: dualConnect,
    );
  }

  void clearLogs() {
    _bridge?.clearLogs();
    logs.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    try {
      if (_bridge != null && status.isConnected) {
        _bridge!.stop();
      }
    } catch (_) {}
    super.dispose();
  }
}
