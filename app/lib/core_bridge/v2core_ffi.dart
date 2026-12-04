import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'models.dart';

typedef _NoArgNative = Pointer<Utf8> Function();
typedef _NoArgDart = Pointer<Utf8> Function();

typedef _OneStrNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _OneStrDart = Pointer<Utf8> Function(Pointer<Utf8>);

typedef _TwoStrNative = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _TwoStrDart = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);

typedef _ThreeStrNative = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
);
typedef _ThreeStrDart = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
);

typedef _PollLogsNative = Pointer<Utf8> Function(Uint64);
typedef _PollLogsDart = Pointer<Utf8> Function(int);

typedef _BuildPayloadNative = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Int32,
  Int32,
  Int32,
  Int32,
);
typedef _BuildPayloadDart = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  int,
  int,
  int,
  int,
);

typedef _FreeStrNative = Void Function(Pointer<Utf8>);
typedef _FreeStrDart = void Function(Pointer<Utf8>);

typedef _ThreeIntNative = Pointer<Utf8> Function(Int32, Int32, Int32);
typedef _ThreeIntDart = Pointer<Utf8> Function(int, int, int);

typedef _StrIntNative = Pointer<Utf8> Function(Pointer<Utf8>, Int32);
typedef _StrIntDart = Pointer<Utf8> Function(Pointer<Utf8>, int);

/// Direct C-ABI FFI bridge to v2core.dll (Windows) / libv2core.so (Linux & Android).
class V2CoreBridge {
  late final DynamicLibrary _lib;
  late final _NoArgDart _version;
  late final _NoArgDart _getHWID;
  late final _TwoStrDart _start;
  late final _ThreeStrDart _startVC;
  late final _NoArgDart _stop;
  late final _NoArgDart _getStatus;
  late final _NoArgDart _getStats;
  late final _PollLogsDart _pollLogs;
  late final _NoArgDart _clearLogs;
  late final _OneStrDart _testPing;
  late final _OneStrDart _parseURI;
  late final _OneStrDart _formatURI;
  late final _NoArgDart _getAutoStart;
  late final _StrIntDart _setAutoStart;
  late final _OneStrDart _fetchSub;
  late final _OneStrDart _batchPing;
  late final _OneStrDart _checkHosts;
  late final _NoArgDart _listProcesses;
  late final _NoArgDart _getLocalIPs;
  late final _OneStrDart _resolveHost;
  late final _OneStrDart _ipGeoLookup;
  late final _OneStrDart _registerVCAssoc;
  late final _OneStrDart _inspectVC;
  late final _TwoStrDart _exportVC;
  late final _BuildPayloadDart _buildPayload;
  late final _ThreeIntDart _hotspotStatus;
  late final _OneStrDart _hotspotStart;
  late final _ThreeIntDart _hotspotStop;
  late final _FreeStrDart _freeString;

  final String loadedPath;

  V2CoreBridge._(this._lib, this.loadedPath) {
    _version = _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_Version');
    _getHWID = _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_GetHWID');
    _start = _lib.lookupFunction<_TwoStrNative, _TwoStrDart>('V2Core_Start');
    _startVC =
        _lib.lookupFunction<_ThreeStrNative, _ThreeStrDart>('V2Core_StartVC');
    _stop = _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_Stop');
    _getStatus =
        _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_GetStatus');
    _getStats =
        _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_GetStats');
    _pollLogs =
        _lib.lookupFunction<_PollLogsNative, _PollLogsDart>('V2Core_PollLogs');
    _clearLogs =
        _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_ClearLogs');
    _testPing =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_TestPing');
    _parseURI =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_ParseURI');
    _formatURI =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_FormatURI');
    _getAutoStart =
        _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_GetAutoStart');
    _setAutoStart =
        _lib.lookupFunction<_StrIntNative, _StrIntDart>('V2Core_SetAutoStart');
    _fetchSub = _lib.lookupFunction<_OneStrNative, _OneStrDart>(
      'V2Core_FetchSubscription',
    );
    _batchPing =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_BatchPing');
    _checkHosts =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_CheckHosts');
    _listProcesses =
        _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_ListProcesses');
    _getLocalIPs =
        _lib.lookupFunction<_NoArgNative, _NoArgDart>('V2Core_GetLocalIPs');
    _resolveHost =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_ResolveHost');
    _ipGeoLookup =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_IPGeoLookup');
    _registerVCAssoc = _lib.lookupFunction<_OneStrNative, _OneStrDart>(
      'V2Core_RegisterVCFileAssoc',
    );
    _inspectVC =
        _lib.lookupFunction<_OneStrNative, _OneStrDart>('V2Core_InspectVC');
    _exportVC =
        _lib.lookupFunction<_TwoStrNative, _TwoStrDart>('V2Core_ExportVC');
    _buildPayload = _lib
        .lookupFunction<_BuildPayloadNative, _BuildPayloadDart>('V2Core_BuildPayload');
    _hotspotStatus = _lib
        .lookupFunction<_ThreeIntNative, _ThreeIntDart>('V2Core_HotspotStatus');
    _hotspotStart = _lib
        .lookupFunction<_OneStrNative, _OneStrDart>('V2Core_HotspotStart');
    _hotspotStop = _lib
        .lookupFunction<_ThreeIntNative, _ThreeIntDart>('V2Core_HotspotStop');
    _freeString =
        _lib.lookupFunction<_FreeStrNative, _FreeStrDart>('V2Core_FreeString');
  }

  /// Opens v2core from a specific known path (safe to call from background isolates).
  static V2CoreBridge openAt(String path) =>
      V2CoreBridge._(DynamicLibrary.open(path), path);

  /// Resolves and loads the native v2core shared library across dev & release layouts.
  static V2CoreBridge load() {
    final candidates = _librarySearchPaths();
    Object? lastErr;
    for (final path in candidates) {
      if (path.contains(Platform.pathSeparator) && !File(path).existsSync()) {
        continue;
      }
      try {
        final lib = DynamicLibrary.open(path);
        return V2CoreBridge._(lib, path);
      } catch (e) {
        lastErr = e;
      }
    }
    throw StateError(
      'Unable to load v2core native library. Checked: ${candidates.join(", ")}. Last error: $lastErr',
    );
  }

  static List<String> _librarySearchPaths() {
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir\\v2core.dll',
        '${Directory.current.path}\\v2core.dll',
        '${Directory.current.path}\\..\\core\\build\\windows-x64\\v2core.dll',
        '${Directory.current.path}\\core\\build\\windows-x64\\v2core.dll',
        'v2core.dll',
      ];
    }
    if (Platform.isLinux) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir/lib/libv2core.so',
        '$exeDir/libv2core.so',
        '../core/build/linux-x64/libv2core.so',
        'libv2core.so',
      ];
    }
    if (Platform.isAndroid) {
      return ['libv2core.so'];
    }
    return ['libv2core.dylib'];
  }

  Map<String, dynamic> _consumeJson(Pointer<Utf8> ptr) {
    try {
      final raw = ptr.toDartString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['ok'] != true) {
        throw Exception(decoded['error'] ?? 'Unknown v2core error');
      }
      return decoded;
    } finally {
      _freeString(ptr);
    }
  }

  String version() {
    final res = _consumeJson(_version());
    final data = res['data'] as Map<String, dynamic>;
    return '${data['name']} ${data['version']}';
  }

  String getHWID() {
    final res = _consumeJson(_getHWID());
    return (res['data'] as Map<String, dynamic>)['hwid'] as String;
  }

  EngineStatus start(V2Profile profile, RuntimeSettings settings) {
    final pPtr = jsonEncode(profile.toJson()).toNativeUtf8();
    final sPtr = jsonEncode(settings.toJson()).toNativeUtf8();
    try {
      final res = _consumeJson(_start(pPtr, sPtr));
      return EngineStatus.fromJson(res['data'] as Map<String, dynamic>);
    } finally {
      calloc.free(pPtr);
      calloc.free(sPtr);
    }
  }

  Map<String, dynamic> startVC({
    required String vcBase64,
    String password = '',
    String overrideSNI = '',
    required RuntimeSettings settings,
  }) {
    final vcPtr = vcBase64.toNativeUtf8();
    final optsPtr = jsonEncode({
      if (password.isNotEmpty) 'Password': password,
      if (overrideSNI.isNotEmpty) 'OverrideSNI': overrideSNI,
    }).toNativeUtf8();
    final sPtr = jsonEncode(settings.toJson()).toNativeUtf8();
    try {
      final res = _consumeJson(_startVC(vcPtr, optsPtr, sPtr));
      return res['data'] as Map<String, dynamic>;
    } finally {
      calloc.free(vcPtr);
      calloc.free(optsPtr);
      calloc.free(sPtr);
    }
  }

  EngineStatus stop() {
    final res = _consumeJson(_stop());
    return EngineStatus.fromJson(res['data'] as Map<String, dynamic>);
  }

  EngineStatus getStatus() {
    final res = _consumeJson(_getStatus());
    return EngineStatus.fromJson(res['data'] as Map<String, dynamic>);
  }

  TrafficStats getStats() {
    final res = _consumeJson(_getStats());
    return TrafficStats.fromJson(res['data'] as Map<String, dynamic>);
  }

  List<CoreLogEntry> pollLogs(int afterSeq) {
    final res = _consumeJson(_pollLogs(afterSeq));
    final list = (res['data'] as List<dynamic>? ?? const []);
    return list
        .map((e) => CoreLogEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  void clearLogs() {
    _consumeJson(_clearLogs());
  }

  int testPing([String probeURL = 'https://cp.cloudflare.com/generate_204']) {
    final urlPtr = probeURL.toNativeUtf8();
    try {
      final res = _consumeJson(_testPing(urlPtr));
      return (res['data'] as Map<String, dynamic>)['ping_ms'] as int;
    } finally {
      calloc.free(urlPtr);
    }
  }

  V2Profile parseURI(String link) {
    final ptr = link.toNativeUtf8();
    try {
      final res = _consumeJson(_parseURI(ptr));
      return V2Profile.fromJson(res['data'] as Map<String, dynamic>);
    } finally {
      calloc.free(ptr);
    }
  }

  String formatURI(V2Profile profile) {
    final ptr = jsonEncode(profile.toJson()).toNativeUtf8();
    try {
      final res = _consumeJson(_formatURI(ptr));
      return (res['data'] as Map<String, dynamic>)['uri'] as String;
    } finally {
      calloc.free(ptr);
    }
  }

  bool getAutoStart() {
    final res = _consumeJson(_getAutoStart());
    return ((res['data'] as Map<String, dynamic>)['enabled'] ?? false) as bool;
  }

  void setAutoStart(String exePath, bool enabled) {
    final ptr = exePath.toNativeUtf8();
    try {
      _consumeJson(_setAutoStart(ptr, enabled ? 1 : 0));
    } finally {
      calloc.free(ptr);
    }
  }

  List<V2Profile> fetchSubscription(String subURL) {
    final ptr = subURL.toNativeUtf8();
    try {
      final res = _consumeJson(_fetchSub(ptr));
      final list = (res['data'] as List<dynamic>? ?? const []);
      return list
          .map((e) => V2Profile.fromJson(e as Map<String, dynamic>))
          .toList();
    } finally {
      calloc.free(ptr);
    }
  }

  Map<String, int> batchPing(List<V2Profile> profiles) {
    final payload = profiles
        .map((p) => {'id': p.id, 'address': p.address, 'port': p.port})
        .toList();
    final ptr = jsonEncode(payload).toNativeUtf8();
    try {
      final res = _consumeJson(_batchPing(ptr));
      final list = (res['data'] as List<dynamic>? ?? const []);
      final map = <String, int>{};
      for (final item in list) {
        final m = item as Map<String, dynamic>;
        map[(m['id'] ?? '') as String] = (m['latency_ms'] ?? -1) as int;
      }
      return map;
    } finally {
      calloc.free(ptr);
    }
  }

  List<HostCheckResult> checkHosts({
    required List<String> hosts,
    required String method,
    required bool useHTTPS,
    String proxyAddr = '',
  }) {
    final ptr = jsonEncode({
      'hosts': hosts,
      'method': method,
      'use_https': useHTTPS,
      if (proxyAddr.isNotEmpty) 'proxy_addr': proxyAddr,
      'timeout_ms': 4000,
    }).toNativeUtf8();
    try {
      final res = _consumeJson(_checkHosts(ptr));
      final list = (res['data'] as List<dynamic>? ?? const []);
      return list
          .map((e) => HostCheckResult.fromJson(e as Map<String, dynamic>))
          .toList();
    } finally {
      calloc.free(ptr);
    }
  }

  List<String> listProcesses() {
    final res = _consumeJson(_listProcesses());
    final list = (res['data'] as List<dynamic>? ?? const []);
    return list.map((e) => e.toString()).toList();
  }

  List<String> getLocalIPs() {
    final res = _consumeJson(_getLocalIPs());
    final list = (res['data'] as List<dynamic>? ?? const []);
    return list.map((e) => e.toString()).toList();
  }

  ResolveHostResult resolveHost(String hostname) {
    final ptr = hostname.toNativeUtf8();
    try {
      final res = _consumeJson(_resolveHost(ptr));
      return ResolveHostResult.fromJson(res['data'] as Map<String, dynamic>);
    } finally {
      calloc.free(ptr);
    }
  }

  IPGeoResult ipGeoLookup([String ipOrEmpty = '']) {
    final ptr = ipOrEmpty.toNativeUtf8();
    try {
      final res = _consumeJson(_ipGeoLookup(ptr));
      return IPGeoResult.fromJson(res['data'] as Map<String, dynamic>);
    } finally {
      calloc.free(ptr);
    }
  }

  void registerVCFileAssociation(String exePath) {
    final ptr = exePath.toNativeUtf8();
    try {
      _consumeJson(_registerVCAssoc(ptr));
    } finally {
      calloc.free(ptr);
    }
  }

  Map<String, dynamic> inspectVC(String vcBase64) {
    final ptr = vcBase64.toNativeUtf8();
    try {
      final res = _consumeJson(_inspectVC(ptr));
      return res['data'] as Map<String, dynamic>;
    } finally {
      calloc.free(ptr);
    }
  }

  Map<String, String> exportVC({
    required V2Profile profile,
    required String author,
    required String bannerNote,
    required String password,
    required bool isLocked,
    required bool allowEditAuth,
    required bool allowEditSNI,
    String allowedHWID = '',
    int expiresAtUnix = 0,
  }) {
    final pPtr = jsonEncode(profile.toJson()).toNativeUtf8();
    final oPtr = jsonEncode({
      'Author': author,
      'BannerNote': bannerNote,
      'Password': password,
      'Lock': {
        'is_locked': isLocked,
        'require_password': password.isNotEmpty,
        if (allowedHWID.isNotEmpty) 'allowed_hwids': [allowedHWID],
        if (expiresAtUnix > 0) 'expires_at_unix': expiresAtUnix,
        'allow_edit_auth': allowEditAuth,
        'allow_edit_sni': allowEditSNI,
      },
    }).toNativeUtf8();
    try {
      final res = _consumeJson(_exportVC(pPtr, oPtr));
      final data = res['data'] as Map<String, dynamic>;
      return {
        'vc_base64': data['vc_base64'] as String,
        'vc_uri': data['vc_uri'] as String,
      };
    } finally {
      calloc.free(pPtr);
      calloc.free(oPtr);
    }
  }

  String buildPayload({
    required String method,
    required String host,
    required bool split,
    required bool frontInject,
    required bool keepAlive,
    required bool dualConnect,
  }) {
    final mPtr = method.toNativeUtf8();
    final hPtr = host.toNativeUtf8();
    try {
      final res = _consumeJson(_buildPayload(
        mPtr,
        hPtr,
        split ? 1 : 0,
        frontInject ? 1 : 0,
        keepAlive ? 1 : 0,
        dualConnect ? 1 : 0,
      ));
      return (res['data'] as Map<String, dynamic>)['payload'] as String;
    } finally {
      calloc.free(mPtr);
      calloc.free(hPtr);
    }
  }

  HotspotStatus hotspotStatus({
    required int httpPort,
    required int socksPort,
    required bool proxyShared,
  }) {
    final res = _consumeJson(
      _hotspotStatus(httpPort, socksPort, proxyShared ? 1 : 0),
    );
    return HotspotStatus.fromJson(res['data'] as Map<String, dynamic>);
  }

  HotspotStatus hotspotStart({
    required String ssid,
    required String passphrase,
    required int httpPort,
    required int socksPort,
  }) {
    final ptr = jsonEncode({
      'ssid': ssid,
      'passphrase': passphrase,
      'http_port': httpPort,
      'socks_port': socksPort,
    }).toNativeUtf8();
    try {
      final res = _consumeJson(_hotspotStart(ptr));
      return HotspotStatus.fromJson(res['data'] as Map<String, dynamic>);
    } finally {
      calloc.free(ptr);
    }
  }

  HotspotStatus hotspotStop({
    required int httpPort,
    required int socksPort,
    required bool proxyShared,
  }) {
    final res = _consumeJson(
      _hotspotStop(httpPort, socksPort, proxyShared ? 1 : 0),
    );
    return HotspotStatus.fromJson(res['data'] as Map<String, dynamic>);
  }
}
