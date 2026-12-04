import 'package:flutter_test/flutter_test.dart';
import 'package:v2connect/core_bridge/models.dart';
import 'package:v2connect/core_bridge/v2core_ffi.dart';

void main() {
  test('Live dart:ffi bridge loads v2core.dll and runs full .vc lifecycle', () {
    final bridge = V2CoreBridge.load();

    final ver = bridge.version();
    expect(ver, contains('v2core'));

    final hwid = bridge.getHWID();
    expect(hwid, startsWith('V2C-'));

    // Test URI parser over FFI (VLESS + REALITY)
    final parsed = bridge.parseURI(
      'vless://11111111-2222-3333-4444-555555555555@sg.example.com:443?security=reality&sni=www.cloudflare.com&fp=chrome&pbk=PUBKEY&sid=abcd&flow=xtls-rprx-vision#SG-Node',
    );
    expect(parsed.protocol, equals('vless'));
    expect(parsed.name, equals('SG-Node'));
    expect(parsed.realityPubKey, equals('PUBKEY'));

    // Test Phase 4 Windows process list, LAN IP discovery, and Host-to-IP over FFI
    final procs = bridge.listProcesses();
    expect(procs, isNotEmpty);
    final ips = bridge.getLocalIPs();
    expect(ips, isA<List<String>>());
    final resolved = bridge.resolveHost('localhost');
    expect(resolved.primary, isNotEmpty);

    // Test Payload Generator over FFI
    final payload = bridge.buildPayload(
      method: 'GET',
      host: 'bug.cloudflare.com',
      split: true,
      frontInject: false,
      keepAlive: true,
      dualConnect: false,
    );
    expect(payload, contains('[split]'));
    expect(payload, contains('Host: bug.cloudflare.com'));

    // Export locked .vc config bound to this device HWID
    final prof = V2Profile(
      id: 'ffi-test',
      name: 'FFI Fast Direct',
      protocol: 'direct',
    );
    final exported = bridge.exportVC(
      profile: prof,
      author: 'FFI Tester',
      bannerNote: 'Hello from encrypted .vc',
      password: 'test-password',
      isLocked: true,
      allowEditAuth: false,
      allowEditSNI: true,
      allowedHWID: hwid,
    );
    expect(exported['vc_uri'], startsWith('vc://'));

    // Inspect unencrypted header
    final header = bridge.inspectVC(exported['vc_base64']!);
    expect(header['name'], equals('FFI Fast Direct'));
    expect(header['author'], equals('FFI Tester'));

    // Unlock & start inside native Go memory (proxy_only mode so OS proxy is untouched during tests)
    final started = bridge.startVC(
      vcBase64: exported['vc_base64']!,
      password: 'test-password',
      settings: RuntimeSettings(
        mode: 'proxy_only',
        httpPort: 19809,
        socksPort: 19808,
      ),
    );
    final status = EngineStatus.fromJson(started['status'] as Map<String, dynamic>);
    expect(status.state, equals('connected'));
    expect(status.startupMs, lessThan(500));

    final logs = bridge.pollLogs(0);
    expect(logs, isNotEmpty);

    final stopped = bridge.stop();
    expect(stopped.state, equals('disconnected'));
  });
}
