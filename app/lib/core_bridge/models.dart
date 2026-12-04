class ResponseRule {
  String match;
  String replacement;

  ResponseRule({required this.match, required this.replacement});

  factory ResponseRule.fromJson(Map<String, dynamic> json) => ResponseRule(
        match: (json['match'] ?? '') as String,
        replacement: (json['replacement'] ?? '') as String,
      );

  Map<String, dynamic> toJson() => {
        'match': match,
        'replacement': replacement,
      };
}

class V2Profile {
  String id;
  String name;
  String protocol; // vless, vmess, trojan, shadowsocks, hysteria2, wireguard, ssh, dnstt, udpcustom, socks, http, raw_json, direct
  String address;
  int port;

  // Credentials
  String uuid;
  String username;
  String password;
  String method;
  String flow;
  int alterId;

  // Transport & TLS / REALITY
  String transportType; // tcp, ws, grpc, httpupgrade
  String transportPath;
  String transportHost;
  String serviceName;
  bool tlsEnabled;
  String sni;
  String fingerprint;
  bool allowInsecure;
  String realityPubKey;
  String realityShortId;
  bool fragmentEnabled;

  // NetMod SSH / HTTP Proxy Injection
  String injectionMode;
  String proxyType; // none, http, socks, ws
  String payload;
  String proxyHost;
  int proxyPort;
  String responseStatus; // e.g. "200 Connection established"
  String responsePosition; // "pre_request" | "post_request"
  List<ResponseRule> responseRules;

  // Protocol-specific extensions
  int sshUdpgwPort;
  String dnsttNameserver;
  String dnsttPublicKey;
  String dnsttResolver;
  String dnsttResolverType;
  String udpCustomPortRange;
  String udpCustomObfs;
  String hy2ObfsType;
  String hy2ObfsPassword;
  String wgPrivateKey;
  String wgPeerPubKey;
  String wgLocalAddress;
  String rawJson;

  // Locked .vc provider profile metadata (decrypted strictly inside Go core)
  bool isLockedVC;
  String vcBase64;
  String vcAuthor;
  String vcBanner;
  bool vcRequiresPassword;
  bool vcAllowEditSNI;

  V2Profile({
    required this.id,
    required this.name,
    required this.protocol,
    this.address = '',
    this.port = 443,
    this.uuid = '',
    this.username = '',
    this.password = '',
    this.method = '',
    this.flow = '',
    this.alterId = 0,
    this.transportType = 'tcp',
    this.transportPath = '',
    this.transportHost = '',
    this.serviceName = '',
    this.tlsEnabled = false,
    this.sni = '',
    this.fingerprint = 'chrome',
    this.allowInsecure = false,
    this.realityPubKey = '',
    this.realityShortId = '',
    this.fragmentEnabled = false,
    this.injectionMode = '',
    this.proxyType = 'none',
    this.payload = '',
    this.proxyHost = '',
    this.proxyPort = 0,
    this.responseStatus = '200 Connection established',
    this.responsePosition = 'pre_request',
    this.responseRules = const [],
    this.sshUdpgwPort = 7300,
    this.dnsttNameserver = '',
    this.dnsttPublicKey = '',
    this.dnsttResolver = '8.8.8.8:53',
    this.dnsttResolverType = 'udp',
    this.udpCustomPortRange = '1-65535',
    this.udpCustomObfs = '',
    this.hy2ObfsType = '',
    this.hy2ObfsPassword = '',
    this.wgPrivateKey = '',
    this.wgPeerPubKey = '',
    this.wgLocalAddress = '10.0.0.2/32',
    this.rawJson = '',
    this.isLockedVC = false,
    this.vcBase64 = '',
    this.vcAuthor = '',
    this.vcBanner = '',
    this.vcRequiresPassword = false,
    this.vcAllowEditSNI = false,
  });

  /// NetMod-style card protocol tag, e.g. "(SSH + HTTP)", "(SSH + TLS)", "(TROJAN)".
  String get protocolBadge {
    switch (protocol) {
      case 'ssh':
        if (tlsEnabled && (proxyType == 'http' || payload.isNotEmpty)) {
          return '(SSH + TLS)';
        }
        if (tlsEnabled) return '(SSH + TLS)';
        if (proxyType == 'http' || payload.isNotEmpty) return '(SSH + HTTP)';
        return '(SSH)';
      case 'dnstt':
        return '(DNSTT + SSH)';
      case 'udpcustom':
        return '(UDP CUSTOM)';
      case 'raw_json':
        return '(JSON)';
      case 'shadowsocks':
        return '(SS)';
      default:
        return '(${protocol.toUpperCase()})';
    }
  }

  /// Displays "Locked" for encrypted .vc profiles (just like NetMod PC).
  String get displayEndpoint => isLockedVC ? 'Locked' : '$address:$port';

  /// Deep-clones this profile with a new ID and name (used for Duplicate).
  V2Profile duplicate({String? newName}) {
    final map = toJson();
    map['id'] = 'prof-${DateTime.now().microsecondsSinceEpoch}';
    map['name'] = newName ?? '$name (Copy)';
    return V2Profile.fromJson(map);
  }

  factory V2Profile.fromJson(Map<String, dynamic> j) {
    final tr = (j['transport'] as Map<String, dynamic>?) ?? const {};
    final tls = (j['tls'] as Map<String, dynamic>?) ?? const {};
    final frag = (tls['fragment'] as Map<String, dynamic>?) ?? const {};
    final inj = (j['injection'] as Map<String, dynamic>?) ?? const {};
    final ssh = (j['ssh'] as Map<String, dynamic>?) ?? const {};
    final dnstt = (j['dnstt'] as Map<String, dynamic>?) ?? const {};
    final udpc = (j['udp_custom'] as Map<String, dynamic>?) ?? const {};
    final hy2 = (j['hysteria2'] as Map<String, dynamic>?) ?? const {};
    final wg = (j['wireguard'] as Map<String, dynamic>?) ?? const {};

    final rawRules = (inj['response_replace'] as List<dynamic>?) ?? const [];
    final wgAddrs = (wg['local_address'] as List<dynamic>?) ?? const [];

    return V2Profile(
      id: (j['id'] ?? 'prof-${DateTime.now().millisecondsSinceEpoch}') as String,
      name: (j['name'] ?? 'Imported Profile') as String,
      protocol: (j['protocol'] ?? 'vless') as String,
      address: (j['address'] ?? '') as String,
      port: (j['port'] ?? 443) as int,
      uuid: (j['uuid'] ?? '') as String,
      username: (j['username'] ?? '') as String,
      password: (j['password'] ?? '') as String,
      method: (j['method'] ?? '') as String,
      flow: (j['flow'] ?? '') as String,
      alterId: (j['alter_id'] ?? 0) as int,
      transportType: (tr['type'] ?? 'tcp') as String,
      transportPath: (tr['path'] ?? '') as String,
      transportHost: (tr['host'] ?? '') as String,
      serviceName: (tr['service_name'] ?? '') as String,
      tlsEnabled: (tls['enabled'] ?? false) as bool,
      sni: (tls['sni'] ?? '') as String,
      fingerprint: (tls['fingerprint'] ?? '') as String,
      allowInsecure: (tls['allow_insecure'] ?? false) as bool,
      realityPubKey: (tls['reality_public_key'] ?? '') as String,
      realityShortId: (tls['reality_short_id'] ?? '') as String,
      fragmentEnabled: (frag['enabled'] ?? false) as bool,
      injectionMode: (inj['mode'] ?? '') as String,
      proxyType: (inj['proxy_type'] ?? 'none') as String,
      payload: (inj['payload'] ?? '') as String,
      proxyHost: (inj['proxy_host'] ?? '') as String,
      proxyPort: (inj['proxy_port'] ?? 0) as int,
      responseStatus: (inj['response_status'] ?? '200 Connection established') as String,
      responsePosition: (inj['response_position'] ?? 'pre_request') as String,
      responseRules: rawRules
          .map((e) => ResponseRule.fromJson(e as Map<String, dynamic>))
          .toList(),
      sshUdpgwPort: (ssh['udpgw_port'] ?? 7300) as int,
      dnsttNameserver: (dnstt['nameserver'] ?? '') as String,
      dnsttPublicKey: (dnstt['public_key'] ?? '') as String,
      dnsttResolver: (dnstt['resolver'] ?? '8.8.8.8:53') as String,
      dnsttResolverType: (dnstt['resolver_type'] ?? 'udp') as String,
      udpCustomPortRange: (udpc['port_range'] ?? '1-65535') as String,
      udpCustomObfs: (udpc['obfs'] ?? '') as String,
      hy2ObfsType: (hy2['obfs_type'] ?? '') as String,
      hy2ObfsPassword: (hy2['obfs_password'] ?? '') as String,
      wgPrivateKey: (wg['private_key'] ?? '') as String,
      wgPeerPubKey: (wg['peer_public_key'] ?? '') as String,
      wgLocalAddress: wgAddrs.isNotEmpty ? wgAddrs.first.toString() : '10.0.0.2/32',
      rawJson: (j['raw_json'] ?? '') as String,
      isLockedVC: (j['is_locked_vc'] ?? false) as bool,
      vcBase64: (j['vc_base64'] ?? '') as String,
      vcAuthor: (j['vc_author'] ?? '') as String,
      vcBanner: (j['vc_banner'] ?? '') as String,
      vcRequiresPassword: (j['vc_requires_password'] ?? false) as bool,
      vcAllowEditSNI: (j['vc_allow_edit_sni'] ?? false) as bool,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'protocol': protocol,
        'address': address,
        'port': port,
        if (uuid.isNotEmpty) 'uuid': uuid,
        if (username.isNotEmpty) 'username': username,
        if (password.isNotEmpty) 'password': password,
        if (method.isNotEmpty) 'method': method,
        if (flow.isNotEmpty) 'flow': flow,
        if (alterId > 0) 'alter_id': alterId,
        'transport': {
          if (transportType.isNotEmpty) 'type': transportType,
          if (transportPath.isNotEmpty) 'path': transportPath,
          if (transportHost.isNotEmpty) 'host': transportHost,
          if (serviceName.isNotEmpty) 'service_name': serviceName,
        },
        'tls': {
          'enabled': tlsEnabled,
          if (sni.isNotEmpty) 'sni': sni,
          if (fingerprint.isNotEmpty) 'fingerprint': fingerprint,
          'allow_insecure': allowInsecure,
          if (realityPubKey.isNotEmpty) 'reality_public_key': realityPubKey,
          if (realityShortId.isNotEmpty) 'reality_short_id': realityShortId,
          'fragment': {'enabled': fragmentEnabled},
        },
        'injection': {
          if (injectionMode.isNotEmpty) 'mode': injectionMode,
          if (proxyType.isNotEmpty) 'proxy_type': proxyType,
          if (payload.isNotEmpty) 'payload': payload,
          if (proxyHost.isNotEmpty) 'proxy_host': proxyHost,
          if (proxyPort > 0) 'proxy_port': proxyPort,
          if (responseStatus.isNotEmpty) 'response_status': responseStatus,
          if (responsePosition.isNotEmpty) 'response_position': responsePosition,
          if (responseRules.isNotEmpty)
            'response_replace': responseRules.map((r) => r.toJson()).toList(),
        },
        if (protocol == 'ssh' || protocol == 'dnstt')
          'ssh': {'udpgw_port': sshUdpgwPort},
        if (protocol == 'dnstt')
          'dnstt': {
            'nameserver': dnsttNameserver,
            'public_key': dnsttPublicKey,
            'resolver': dnsttResolver,
            'resolver_type': dnsttResolverType,
          },
        if (protocol == 'udpcustom')
          'udp_custom': {
            'port_range': udpCustomPortRange,
            'obfs': udpCustomObfs,
          },
        if (protocol == 'hysteria2' && hy2ObfsType.isNotEmpty)
          'hysteria2': {
            'obfs_type': hy2ObfsType,
            'obfs_password': hy2ObfsPassword,
          },
        if (protocol == 'wireguard')
          'wireguard': {
            'private_key': wgPrivateKey,
            'peer_public_key': wgPeerPubKey,
            'local_address': [wgLocalAddress],
          },
        if (rawJson.isNotEmpty) 'raw_json': rawJson,
        if (isLockedVC) 'is_locked_vc': true,
        if (vcBase64.isNotEmpty) 'vc_base64': vcBase64,
        if (vcAuthor.isNotEmpty) 'vc_author': vcAuthor,
        if (vcBanner.isNotEmpty) 'vc_banner': vcBanner,
        if (vcRequiresPassword) 'vc_requires_password': true,
        if (vcAllowEditSNI) 'vc_allow_edit_sni': true,
      };
}

class SavedPayload {
  String id;
  String name;
  String host;
  String payload;

  SavedPayload({
    required this.id,
    required this.name,
    required this.host,
    required this.payload,
  });

  factory SavedPayload.fromJson(Map<String, dynamic> j) => SavedPayload(
        id: (j['id'] ?? 'pay-${DateTime.now().millisecondsSinceEpoch}') as String,
        name: (j['name'] ?? 'Payload') as String,
        host: (j['host'] ?? '') as String,
        payload: (j['payload'] ?? '') as String,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'host': host,
        'payload': payload,
      };
}

class RuntimeSettings {
  String mode; // system_proxy | tun | proxy_only
  String listenAddr;
  int httpPort;
  int socksPort;
  bool enableIPv6;
  bool bypassLAN;
  String remoteDNS;
  bool darkTheme;
  bool autoReconnect;
  bool killSwitch;
  bool minimizeToTray;
  bool autoRefreshSubs;
  bool autoConnectOnLaunch;
  bool enableNotifications;
  List<String> bypassApps;
  List<String> proxyApps;

  RuntimeSettings({
    this.mode = 'system_proxy',
    this.listenAddr = '127.0.0.1',
    this.httpPort = 10809,
    this.socksPort = 10808,
    this.enableIPv6 = false,
    this.bypassLAN = true,
    this.remoteDNS = '1.1.1.1',
    this.darkTheme = true,
    this.autoReconnect = true,
    this.killSwitch = false,
    this.minimizeToTray = true,
    this.autoRefreshSubs = false,
    this.autoConnectOnLaunch = false,
    this.enableNotifications = true,
    List<String>? bypassApps,
    List<String>? proxyApps,
  })  : bypassApps = bypassApps ?? [],
        proxyApps = proxyApps ?? [];

  factory RuntimeSettings.fromJson(Map<String, dynamic> j) => RuntimeSettings(
        mode: (j['mode'] ?? 'system_proxy') as String,
        listenAddr: (j['listen_addr'] ?? '127.0.0.1') as String,
        httpPort: (j['http_port'] ?? 10809) as int,
        socksPort: (j['socks_port'] ?? 10808) as int,
        enableIPv6: (j['enable_ipv6'] ?? false) as bool,
        bypassLAN: (j['bypass_lan'] ?? true) as bool,
        remoteDNS: (j['remote_dns'] ?? '1.1.1.1') as String,
        darkTheme: (j['dark_theme'] ?? true) as bool,
        autoReconnect: (j['auto_reconnect'] ?? true) as bool,
        killSwitch: (j['kill_switch'] ?? false) as bool,
        minimizeToTray: (j['minimize_to_tray'] ?? true) as bool,
        autoRefreshSubs: (j['auto_refresh_subs'] ?? false) as bool,
        autoConnectOnLaunch: (j['auto_connect_on_launch'] ?? false) as bool,
        enableNotifications: (j['enable_notifications'] ?? true) as bool,
        bypassApps: ((j['bypass_apps'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        proxyApps: ((j['proxy_apps'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'listen_addr': listenAddr,
        'http_port': httpPort,
        'socks_port': socksPort,
        'tun_name': 'V2connect-TUN',
        'tun_mtu': 1420,
        'enable_ipv6': enableIPv6,
        'bypass_lan': bypassLAN,
        'remote_dns': remoteDNS,
        'dark_theme': darkTheme,
        'auto_reconnect': autoReconnect,
        'kill_switch': killSwitch,
        'minimize_to_tray': minimizeToTray,
        'auto_refresh_subs': autoRefreshSubs,
        'auto_connect_on_launch': autoConnectOnLaunch,
        'enable_notifications': enableNotifications,
        'bypass_apps': bypassApps,
        'proxy_apps': proxyApps,
        'async_ping_url': 'https://cp.cloudflare.com/generate_204',
        'connect_timeout_sec': 8,
      };
}

class SubscriptionItem {
  String id;
  String name;
  String url;
  int nodeCount;
  String lastUpdated;

  SubscriptionItem({
    required this.id,
    required this.name,
    required this.url,
    this.nodeCount = 0,
    this.lastUpdated = '',
  });

  factory SubscriptionItem.fromJson(Map<String, dynamic> j) => SubscriptionItem(
        id: (j['id'] ?? '') as String,
        name: (j['name'] ?? 'Subscription') as String,
        url: (j['url'] ?? '') as String,
        nodeCount: (j['node_count'] ?? 0) as int,
        lastUpdated: (j['last_updated'] ?? '') as String,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'node_count': nodeCount,
        'last_updated': lastUpdated,
      };
}

class HostCheckResult {
  final String host;
  final String ip;
  final int statusCode;
  final String server;
  final String cdn;
  final String tlsVersion;
  final int latencyMs;
  final bool ok;
  final String error;

  const HostCheckResult({
    required this.host,
    this.ip = '',
    this.statusCode = 0,
    this.server = '',
    this.cdn = '',
    this.tlsVersion = '',
    this.latencyMs = 0,
    this.ok = false,
    this.error = '',
  });

  factory HostCheckResult.fromJson(Map<String, dynamic> j) => HostCheckResult(
        host: (j['host'] ?? '') as String,
        ip: (j['ip'] ?? '') as String,
        statusCode: (j['status_code'] ?? 0) as int,
        server: (j['server'] ?? '') as String,
        cdn: (j['cdn'] ?? '') as String,
        tlsVersion: (j['tls_version'] ?? '') as String,
        latencyMs: (j['latency_ms'] ?? 0) as int,
        ok: (j['ok'] ?? false) as bool,
        error: (j['error'] ?? '') as String,
      );
}

class ResolveHostResult {
  final String hostname;
  final List<String> ipv4;
  final List<String> ipv6;
  final String primary;

  const ResolveHostResult({
    required this.hostname,
    this.ipv4 = const [],
    this.ipv6 = const [],
    this.primary = '',
  });

  factory ResolveHostResult.fromJson(Map<String, dynamic> j) => ResolveHostResult(
        hostname: (j['hostname'] ?? '') as String,
        ipv4: ((j['ipv4'] as List<dynamic>?) ?? const []).map((e) => e.toString()).toList(),
        ipv6: ((j['ipv6'] as List<dynamic>?) ?? const []).map((e) => e.toString()).toList(),
        primary: (j['primary'] ?? '') as String,
      );
}

class IPGeoResult {
  final String ip;
  final String country;
  final String code;
  final String region;
  final String city;
  final String isp;
  final String org;
  final String asn;
  final String timezone;
  final double lat;
  final double lon;

  const IPGeoResult({
    required this.ip,
    this.country = '',
    this.code = '',
    this.region = '',
    this.city = '',
    this.isp = '',
    this.org = '',
    this.asn = '',
    this.timezone = '',
    this.lat = 0,
    this.lon = 0,
  });

  factory IPGeoResult.fromJson(Map<String, dynamic> j) => IPGeoResult(
        ip: (j['ip'] ?? '') as String,
        country: (j['country'] ?? '') as String,
        code: (j['country_code'] ?? '') as String,
        region: (j['region'] ?? '') as String,
        city: (j['city'] ?? '') as String,
        isp: (j['isp'] ?? '') as String,
        org: (j['org'] ?? '') as String,
        asn: (j['asn'] ?? '') as String,
        timezone: (j['timezone'] ?? '') as String,
        lat: ((j['lat'] ?? 0) as num).toDouble(),
        lon: ((j['lon'] ?? 0) as num).toDouble(),
      );
}

class EngineStatus {
  final String state;
  final String activeProfile;
  final String protocol;
  final String mode;
  final int startupMs;
  final int lastPingMs;
  final DateTime? connectedSince;
  final String errorMessage;
  final String httpListen;
  final String socksListen;
  final int reconnectCount;

  const EngineStatus({
    this.state = 'disconnected',
    this.activeProfile = '',
    this.protocol = '',
    this.mode = '',
    this.startupMs = 0,
    this.lastPingMs = -1,
    this.connectedSince,
    this.errorMessage = '',
    this.httpListen = '',
    this.socksListen = '',
    this.reconnectCount = 0,
  });

  bool get isConnected => state == 'connected';
  bool get isConnecting => state == 'connecting';
  bool get isReconnecting => state == 'reconnecting';

  factory EngineStatus.fromJson(Map<String, dynamic> json) {
    DateTime? since;
    final rawSince = json['connected_since'];
    if (rawSince is String && rawSince.isNotEmpty && !rawSince.startsWith('0001-')) {
      since = DateTime.tryParse(rawSince);
    }
    return EngineStatus(
      state: (json['state'] ?? 'disconnected') as String,
      activeProfile: (json['active_profile'] ?? '') as String,
      protocol: (json['protocol'] ?? '') as String,
      mode: (json['mode'] ?? '') as String,
      startupMs: (json['startup_ms'] ?? 0) as int,
      lastPingMs: (json['last_ping_ms'] ?? -1) as int,
      connectedSince: since,
      errorMessage: (json['error_message'] ?? '') as String,
      httpListen: (json['http_listen'] ?? '') as String,
      socksListen: (json['socks_listen'] ?? '') as String,
      reconnectCount: (json['reconnect_count'] ?? 0) as int,
    );
  }
}

class TrafficStats {
  final int uploadBytes;
  final int downloadBytes;
  final int uploadSpeedBps;
  final int downloadSpeedBps;
  final int activeConns;

  const TrafficStats({
    this.uploadBytes = 0,
    this.downloadBytes = 0,
    this.uploadSpeedBps = 0,
    this.downloadSpeedBps = 0,
    this.activeConns = 0,
  });

  factory TrafficStats.fromJson(Map<String, dynamic> json) => TrafficStats(
        uploadBytes: (json['upload_bytes'] ?? 0) as int,
        downloadBytes: (json['download_bytes'] ?? 0) as int,
        uploadSpeedBps: (json['upload_speed_bps'] ?? 0) as int,
        downloadSpeedBps: (json['download_speed_bps'] ?? 0) as int,
        activeConns: (json['active_conns'] ?? 0) as int,
      );
}

class CoreLogEntry {
  final int seq;
  final String timestamp;
  final String level;
  final String tag;
  final String message;

  const CoreLogEntry({
    required this.seq,
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
  });

  factory CoreLogEntry.fromJson(Map<String, dynamic> json) => CoreLogEntry(
        seq: (json['seq'] ?? 0) as int,
        timestamp: (json['timestamp'] ?? '') as String,
        level: (json['level'] ?? 'INFO') as String,
        tag: (json['tag'] ?? 'CORE') as String,
        message: (json['message'] ?? '') as String,
      );
}

/// Windows-only native Mobile Hotspot + integrated Proxy Share status.
class HotspotStatus {
  final bool supported;
  final bool active;
  final String state;
  final String ssid;
  final String passphrase;
  final int clients;
  final int maxClients;
  final String gatewayIP;
  final int httpPort;
  final int socksPort;
  final bool proxyShared;

  const HotspotStatus({
    this.supported = false,
    this.active = false,
    this.state = 'Off',
    this.ssid = '',
    this.passphrase = '',
    this.clients = 0,
    this.maxClients = 8,
    this.gatewayIP = '192.168.137.1',
    this.httpPort = 10809,
    this.socksPort = 10808,
    this.proxyShared = false,
  });

  /// Standard Wi-Fi QR string so phones can join the hotspot with one scan.
  String get wifiQrPayload {
    String esc(String s) => s.replaceAll('\\', '\\\\').replaceAll(';', r'\;').replaceAll(',', r'\,').replaceAll(':', r'\:');
    return 'WIFI:T:WPA;S:${esc(ssid)};P:${esc(passphrase)};;';
  }

  factory HotspotStatus.fromJson(Map<String, dynamic> j) => HotspotStatus(
        supported: (j['supported'] ?? false) as bool,
        active: (j['active'] ?? false) as bool,
        state: (j['state'] ?? 'Off') as String,
        ssid: (j['ssid'] ?? '') as String,
        passphrase: (j['passphrase'] ?? '') as String,
        clients: (j['clients'] ?? 0) as int,
        maxClients: (j['max_clients'] ?? 8) as int,
        gatewayIP: (j['gateway_ip'] ?? '192.168.137.1') as String,
        httpPort: (j['http_port'] ?? 10809) as int,
        socksPort: (j['socks_port'] ?? 10808) as int,
        proxyShared: (j['proxy_shared'] ?? false) as bool,
      );
}
