import 'package:material_ui/material_ui.dart';

import '../../core_bridge/models.dart';
import '../../state/app_controller.dart';

/// Protocol-specific Add / Edit Config screen modeled directly after NetMod PC's
/// dedicated SSH, VMess, VLESS, Trojan, DNSTT, UDP Custom, WireGuard, and JSON editors.
class ConfigEditorScreen extends StatefulWidget {
  final AppController controller;
  final String protocol;
  final V2Profile? existing;
  final int? editIndex;

  const ConfigEditorScreen({
    super.key,
    required this.controller,
    required this.protocol,
    this.existing,
    this.editIndex,
  });

  @override
  State<ConfigEditorScreen> createState() => _ConfigEditorScreenState();
}

class _ConfigEditorScreenState extends State<ConfigEditorScreen> {
  late final TextEditingController _remarksCtrl;
  late final TextEditingController _addrCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _uuidCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _alterIdCtrl;
  late final TextEditingController _pathCtrl;
  late final TextEditingController _hostHdrCtrl;
  late final TextEditingController _svcNameCtrl;
  late final TextEditingController _sniCtrl;
  late final TextEditingController _pbkCtrl;
  late final TextEditingController _sidCtrl;
  late final TextEditingController _udpgwCtrl;
  late final TextEditingController _nsCtrl;
  late final TextEditingController _dnsPubCtrl;
  late final TextEditingController _dnsResCtrl;
  late final TextEditingController _portRangeCtrl;
  late final TextEditingController _obfsCtrl;
  late final TextEditingController _wgPrivCtrl;
  late final TextEditingController _wgPubCtrl;
  late final TextEditingController _wgAddrCtrl;
  late final TextEditingController _rawJsonCtrl;

  // Proxy / Payload sub-dialog values
  late String _payloadText;
  late String _proxyHost;
  late int _proxyPort;

  // Dropdown states
  late String _encryptMethod;
  late String _flow;
  late String _transferProto;
  late String _tlsType; // none, tls, reality
  late String _fingerprint;
  late String _responseStatus;
  late String _responsePos;
  late String _proxyType; // none, http, ws, ws_tls
  late String _dnsResType;
  late bool _fragmentEnabled;
  late bool _allowInsecure;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    final proto = widget.protocol;

    _remarksCtrl = TextEditingController(text: p?.name ?? '');
    _addrCtrl = TextEditingController(text: p?.address ?? '');
    _portCtrl = TextEditingController(
      text: (p?.port ?? (proto == 'ssh' ? 80 : proto == 'wireguard' ? 51820 : 443)).toString(),
    );
    _uuidCtrl = TextEditingController(text: p?.uuid ?? '');
    _userCtrl = TextEditingController(text: p?.username ?? '');
    _passCtrl = TextEditingController(text: p?.password ?? '');
    _alterIdCtrl = TextEditingController(text: (p?.alterId ?? 0).toString());
    _pathCtrl = TextEditingController(text: p?.transportPath ?? '/');
    _hostHdrCtrl = TextEditingController(text: p?.transportHost ?? '');
    _svcNameCtrl = TextEditingController(text: p?.serviceName ?? '');
    _sniCtrl = TextEditingController(text: p?.sni ?? '');
    _pbkCtrl = TextEditingController(text: p?.realityPubKey ?? '');
    _sidCtrl = TextEditingController(text: p?.realityShortId ?? '');
    _udpgwCtrl = TextEditingController(text: (p?.sshUdpgwPort ?? 7300).toString());
    _nsCtrl = TextEditingController(text: p?.dnsttNameserver ?? '');
    _dnsPubCtrl = TextEditingController(text: p?.dnsttPublicKey ?? '');
    _dnsResCtrl = TextEditingController(text: p?.dnsttResolver ?? '8.8.8.8:53');
    _portRangeCtrl = TextEditingController(text: p?.udpCustomPortRange ?? '1-65535');
    _obfsCtrl = TextEditingController(text: p?.udpCustomObfs ?? p?.hy2ObfsPassword ?? '');
    _wgPrivCtrl = TextEditingController(text: p?.wgPrivateKey ?? '');
    _wgPubCtrl = TextEditingController(text: p?.wgPeerPubKey ?? '');
    _wgAddrCtrl = TextEditingController(text: p?.wgLocalAddress ?? '10.0.0.2/32');
    _rawJsonCtrl = TextEditingController(
      text: p?.rawJson ??
          '{\n  "inbounds": [\n    {"type": "http", "listen": "127.0.0.1", "listen_port": 10809}\n  ],\n  "outbounds": [\n    {"type": "direct", "tag": "direct"}\n  ]\n}',
    );

    _payloadText = p?.payload ?? '';
    _proxyHost = p?.proxyHost ?? '';
    _proxyPort = p?.proxyPort ?? 80;

    _encryptMethod = p?.method.isNotEmpty == true
        ? p!.method
        : (proto == 'shadowsocks' ? 'aes-256-gcm' : 'auto');
    _flow = p?.flow ?? '';
    _transferProto = p?.transportType.isNotEmpty == true ? p!.transportType : 'tcp';
    _tlsType = (p?.realityPubKey.isNotEmpty == true)
        ? 'reality'
        : (p?.tlsEnabled == true || proto == 'trojan' || proto == 'hysteria2' ? 'tls' : 'none');
    _fingerprint = p?.fingerprint.isNotEmpty == true ? p!.fingerprint : 'chrome';
    _responseStatus = p?.responseStatus.isNotEmpty == true
        ? p!.responseStatus
        : '200 Connection established';
    _responsePos = p?.responsePosition.isNotEmpty == true ? p!.responsePosition : 'pre_request';
    _proxyType = p?.proxyType.isNotEmpty == true ? p!.proxyType : (proto == 'ssh' ? 'http' : 'none');
    _dnsResType = p?.dnsttResolverType.isNotEmpty == true ? p!.dnsttResolverType : 'udp';
    _fragmentEnabled = p?.fragmentEnabled ?? false;
    _allowInsecure = p?.allowInsecure ?? false;
  }

  @override
  void dispose() {
    for (final c in [
      _remarksCtrl, _addrCtrl, _portCtrl, _uuidCtrl, _userCtrl, _passCtrl,
      _alterIdCtrl, _pathCtrl, _hostHdrCtrl, _svcNameCtrl, _sniCtrl,
      _pbkCtrl, _sidCtrl, _udpgwCtrl, _nsCtrl, _dnsPubCtrl, _dnsResCtrl,
      _portRangeCtrl, _obfsCtrl, _wgPrivCtrl, _wgPubCtrl, _wgAddrCtrl, _rawJsonCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final proto = widget.protocol;
    final title = widget.existing != null
        ? 'Edit Config (${proto.toUpperCase()})'
        : 'Add Config (${proto.toUpperCase()})';

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            tooltip: 'Save',
            icon: const Icon(Icons.check_rounded),
            onPressed: _save,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        onPressed: _save,
        child: const Icon(Icons.check_rounded),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 86),
        children: [
          _filledField(_remarksCtrl, 'Remarks'),
          const SizedBox(height: 12),

          if (proto == 'raw_json') ...[
            TextField(
              controller: _rawJsonCtrl,
              maxLines: 16,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5),
              decoration: const InputDecoration(
                labelText: 'Raw sing-box JSON Config',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
          ] else ...[
            // Side-by-side Address + Port (exact NetMod layout)
            Row(
              children: [
                Expanded(flex: 2, child: _filledField(_addrCtrl, 'Address')),
                const SizedBox(width: 10),
                Expanded(
                  child: _filledField(_portCtrl, 'Port', keyboardType: TextInputType.number),
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (proto == 'ssh') ..._buildSSHFields(cs),
            if (proto == 'dnstt') ..._buildDNSTTFields(),
            if (proto == 'vmess') ..._buildVMessFields(),
            if (proto == 'vless') ..._buildVLESSFields(),
            if (proto == 'trojan') ..._buildTrojanFields(),
            if (proto == 'shadowsocks') ..._buildSSFields(),
            if (proto == 'hysteria2') ..._buildHY2Fields(),
            if (proto == 'wireguard') ..._buildWGFields(),
            if (proto == 'udpcustom') ..._buildUDPCustomFields(),
            if (proto == 'socks' || proto == 'http') ..._buildProxyAuthFields(),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildSSHFields(ColorScheme cs) => [
        _filledField(_userCtrl, 'Username'),
        const SizedBox(height: 12),
        _filledField(_passCtrl, 'Password'),
        const SizedBox(height: 12),
        _outlinedDropdown(
          label: 'Response Status',
          value: _responseStatus,
          items: const [
            '200 Connection established',
            '200 OK',
            '101 Switching Protocols',
          ],
          onChanged: (v) => setState(() => _responseStatus = v),
        ),
        const SizedBox(height: 12),
        _outlinedDropdown(
          label: 'Response Position',
          value: _responsePos,
          items: const ['pre_request', 'post_request'],
          onChanged: (v) => setState(() => _responsePos = v),
        ),
        const SizedBox(height: 12),
        _outlinedDropdown(
          label: 'Proxy Type',
          value: _proxyType,
          items: const ['none', 'http', 'ws', 'ws_tls'],
          onChanged: (v) => setState(() => _proxyType = v),
        ),
        const SizedBox(height: 12),
        if (_proxyType != 'none')
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: _openConfigureProxyDialog,
                icon: const Icon(Icons.alt_route_rounded, size: 19),
                label: const Text(
                  'Configure Proxy & Payload',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        _outlinedDropdown(
          label: 'TLS Type',
          value: _tlsType == 'reality' ? 'tls' : _tlsType,
          items: const ['none', 'tls'],
          onChanged: (v) => setState(() => _tlsType = v),
        ),
        if (_tlsType != 'none') ...[
          const SizedBox(height: 12),
          _filledField(_sniCtrl, 'SNI / Bug Host'),
        ],
        const SizedBox(height: 12),
        _filledField(_udpgwCtrl, 'UDPGW Port (default 7300)', keyboardType: TextInputType.number),
      ];

  List<Widget> _buildDNSTTFields() => [
        _filledField(_nsCtrl, 'Nameserver (e.g. t.example.com)'),
        const SizedBox(height: 12),
        _filledField(_dnsPubCtrl, 'Server Public Key (64 hex chars)'),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(flex: 2, child: _filledField(_dnsResCtrl, 'DNS Resolver')),
            const SizedBox(width: 8),
            Expanded(
              child: _outlinedDropdown(
                label: 'Type',
                value: _dnsResType,
                items: const ['udp', 'doh', 'dot'],
                onChanged: (v) => setState(() => _dnsResType = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _filledField(_userCtrl, 'SSH Username (optional)'),
        const SizedBox(height: 12),
        _filledField(_passCtrl, 'SSH Password (optional)'),
      ];

  List<Widget> _buildVMessFields() => [
        _outlinedDropdown(
          label: 'Encrypt Method',
          value: ['auto', 'aes-128-gcm', 'chacha20-poly1305', 'none'].contains(_encryptMethod)
              ? _encryptMethod
              : 'auto',
          items: const ['auto', 'aes-128-gcm', 'chacha20-poly1305', 'none'],
          onChanged: (v) => setState(() => _encryptMethod = v),
        ),
        const SizedBox(height: 12),
        _filledField(_uuidCtrl, 'User ID (UUID)'),
        const SizedBox(height: 12),
        _filledField(_alterIdCtrl, 'Alter ID', keyboardType: TextInputType.number),
        const SizedBox(height: 12),
        ..._buildTransportAndTLSFields(allowReality: false),
      ];

  List<Widget> _buildVLESSFields() => [
        _filledField(_uuidCtrl, 'User ID (UUID)'),
        const SizedBox(height: 12),
        _outlinedDropdown(
          label: 'Flow',
          value: ['', 'xtls-rprx-vision'].contains(_flow) ? _flow : '',
          items: const ['', 'xtls-rprx-vision'],
          onChanged: (v) => setState(() => _flow = v),
        ),
        const SizedBox(height: 12),
        ..._buildTransportAndTLSFields(allowReality: true),
      ];

  List<Widget> _buildTrojanFields() => [
        _filledField(_passCtrl, 'Password'),
        const SizedBox(height: 12),
        ..._buildTransportAndTLSFields(allowReality: false),
      ];

  List<Widget> _buildSSFields() => [
        _outlinedDropdown(
          label: 'Cipher Method',
          value: [
            'aes-256-gcm',
            'aes-128-gcm',
            'chacha20-ietf-poly1305',
            '2022-blake3-aes-128-gcm',
            '2022-blake3-aes-256-gcm',
            '2022-blake3-chacha20-poly1305',
          ].contains(_encryptMethod)
              ? _encryptMethod
              : 'aes-256-gcm',
          items: const [
            'aes-256-gcm',
            'aes-128-gcm',
            'chacha20-ietf-poly1305',
            '2022-blake3-aes-128-gcm',
            '2022-blake3-aes-256-gcm',
            '2022-blake3-chacha20-poly1305',
          ],
          onChanged: (v) => setState(() => _encryptMethod = v),
        ),
        const SizedBox(height: 12),
        _filledField(_passCtrl, 'Password'),
      ];

  List<Widget> _buildHY2Fields() => [
        _filledField(_passCtrl, 'Password'),
        const SizedBox(height: 12),
        _filledField(_sniCtrl, 'SNI'),
        const SizedBox(height: 12),
        _filledField(_obfsCtrl, 'Salamander Obfs Password (optional)'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Allow Insecure TLS', style: TextStyle(fontSize: 13)),
          value: _allowInsecure,
          onChanged: (v) => setState(() => _allowInsecure = v),
        ),
      ];

  List<Widget> _buildWGFields() => [
        _filledField(_wgPrivCtrl, 'Private Key'),
        const SizedBox(height: 12),
        _filledField(_wgPubCtrl, 'Peer Public Key'),
        const SizedBox(height: 12),
        _filledField(_wgAddrCtrl, 'Local Address (e.g. 10.0.0.2/32)'),
      ];

  List<Widget> _buildUDPCustomFields() => [
        _filledField(_userCtrl, 'Username'),
        const SizedBox(height: 12),
        _filledField(_passCtrl, 'Password'),
        const SizedBox(height: 12),
        _filledField(_portRangeCtrl, 'Port Range (e.g. 1-65535)'),
        const SizedBox(height: 12),
        _filledField(_obfsCtrl, 'Obfs Key (optional)'),
      ];

  List<Widget> _buildProxyAuthFields() => [
        _filledField(_userCtrl, 'Username (optional)'),
        const SizedBox(height: 12),
        _filledField(_passCtrl, 'Password (optional)'),
      ];

  List<Widget> _buildTransportAndTLSFields({required bool allowReality}) => [
        _outlinedDropdown(
          label: 'Transfer Protocol',
          value: ['tcp', 'ws', 'grpc', 'httpupgrade', 'xhttp'].contains(_transferProto)
              ? _transferProto
              : 'tcp',
          items: const ['tcp', 'ws', 'grpc', 'httpupgrade', 'xhttp'],
          onChanged: (v) => setState(() => _transferProto = v),
        ),
        if (_transferProto == 'ws' ||
            _transferProto == 'httpupgrade' ||
            _transferProto == 'xhttp') ...[
          const SizedBox(height: 12),
          _filledField(_pathCtrl, 'Path (e.g. /ws)'),
          const SizedBox(height: 12),
          _filledField(_hostHdrCtrl, 'Host Header (optional)'),
        ],
        if (_transferProto == 'grpc') ...[
          const SizedBox(height: 12),
          _filledField(_svcNameCtrl, 'gRPC Service Name'),
        ],
        const SizedBox(height: 12),
        _outlinedDropdown(
          label: 'TLS Type',
          value: allowReality ? _tlsType : (_tlsType == 'reality' ? 'tls' : _tlsType),
          items: allowReality ? const ['none', 'tls', 'reality'] : const ['none', 'tls'],
          onChanged: (v) => setState(() => _tlsType = v),
        ),
        if (_tlsType != 'none') ...[
          const SizedBox(height: 12),
          _filledField(_sniCtrl, 'SNI / Server Name'),
          const SizedBox(height: 12),
          _outlinedDropdown(
            label: 'uTLS Fingerprint',
            value: ['chrome', 'firefox', 'ios', 'random', ''].contains(_fingerprint)
                ? _fingerprint
                : 'chrome',
            items: const ['chrome', 'firefox', 'ios', 'random', ''],
            onChanged: (v) => setState(() => _fingerprint = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Allow Insecure TLS (skip cert verify)', style: TextStyle(fontSize: 13)),
            value: _allowInsecure,
            onChanged: (v) => setState(() => _allowInsecure = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('TLS Fragmentation (DPI bypass)', style: TextStyle(fontSize: 13)),
            value: _fragmentEnabled,
            onChanged: (v) => setState(() => _fragmentEnabled = v),
          ),
        ],
        if (_tlsType == 'reality') ...[
          const SizedBox(height: 8),
          _filledField(_pbkCtrl, 'REALITY Public Key (pbk)'),
          const SizedBox(height: 12),
          _filledField(_sidCtrl, 'REALITY Short ID (sid)'),
        ],
      ];

  Future<void> _openConfigureProxyDialog() async {
    final hostCtrl = TextEditingController(text: _proxyHost);
    final portCtrl = TextEditingController(text: _proxyPort > 0 ? '$_proxyPort' : '80');
    final payCtrl = TextEditingController(
      text: _payloadText.isNotEmpty
          ? _payloadText
          : 'GET / [protocol][crlf]Host: [sni][crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf][crlf]',
    );

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Configure Proxy & Payload', style: TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 300,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: _filledField(hostCtrl, 'Proxy Host (optional)'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _filledField(portCtrl, 'Port', keyboardType: TextInputType.number),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: payCtrl,
                  maxLines: 5,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5),
                  decoration: const InputDecoration(
                    labelText: 'HTTP Payload',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('CANCEL'),
          ),
          FilledButton(
            onPressed: () {
              setState(() {
                _proxyHost = hostCtrl.text.trim();
                _proxyPort = int.tryParse(portCtrl.text.trim()) ?? 0;
                _payloadText = payCtrl.text;
              });
              Navigator.of(ctx).pop();
            },
            child: const Text('APPLY'),
          ),
        ],
      ),
    );
    hostCtrl.dispose();
    portCtrl.dispose();
    payCtrl.dispose();
  }

  void _save() {
    final proto = widget.protocol;
    final addr = _addrCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 443;
    final name = _remarksCtrl.text.trim().isNotEmpty
        ? _remarksCtrl.text.trim()
        : (addr.isNotEmpty ? addr : proto.toUpperCase());

    final prof = V2Profile(
      id: widget.existing?.id ?? '$proto-${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      protocol: proto,
      address: addr,
      port: port,
      uuid: _uuidCtrl.text.trim(),
      username: _userCtrl.text.trim(),
      password: _passCtrl.text,
      method: _encryptMethod,
      flow: _flow,
      alterId: int.tryParse(_alterIdCtrl.text.trim()) ?? 0,
      transportType: _transferProto,
      transportPath: _pathCtrl.text.trim(),
      transportHost: _hostHdrCtrl.text.trim(),
      serviceName: _svcNameCtrl.text.trim(),
      tlsEnabled: _tlsType != 'none' || proto == 'hysteria2',
      sni: _sniCtrl.text.trim(),
      fingerprint: _fingerprint,
      allowInsecure: _allowInsecure,
      realityPubKey: _tlsType == 'reality' ? _pbkCtrl.text.trim() : '',
      realityShortId: _tlsType == 'reality' ? _sidCtrl.text.trim() : '',
      fragmentEnabled: _fragmentEnabled,
      proxyType: _proxyType,
      proxyHost: _proxyHost,
      proxyPort: _proxyPort,
      payload: _payloadText,
      responseStatus: _responseStatus,
      responsePosition: _responsePos,
      responseRules: widget.existing?.responseRules ?? const [],
      sshUdpgwPort: int.tryParse(_udpgwCtrl.text.trim()) ?? 7300,
      dnsttNameserver: _nsCtrl.text.trim(),
      dnsttPublicKey: _dnsPubCtrl.text.trim(),
      dnsttResolver: _dnsResCtrl.text.trim(),
      dnsttResolverType: _dnsResType,
      udpCustomPortRange: _portRangeCtrl.text.trim(),
      udpCustomObfs: proto == 'udpcustom' ? _obfsCtrl.text.trim() : '',
      hy2ObfsType: proto == 'hysteria2' && _obfsCtrl.text.trim().isNotEmpty ? 'salamander' : '',
      hy2ObfsPassword: proto == 'hysteria2' ? _obfsCtrl.text.trim() : '',
      wgPrivateKey: _wgPrivCtrl.text.trim(),
      wgPeerPubKey: _wgPubCtrl.text.trim(),
      wgLocalAddress: _wgAddrCtrl.text.trim(),
      rawJson: proto == 'raw_json' ? _rawJsonCtrl.text : '',
    );

    if (widget.editIndex != null) {
      widget.controller.replaceProfile(widget.editIndex!, prof);
    } else {
      widget.controller.addProfile(prof);
    }
    Navigator.of(context).pop();
  }

  Widget _filledField(
    TextEditingController ctrl,
    String label, {
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: ctrl,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 13.5),
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        isDense: true,
      ),
    );
  }

  Widget _outlinedDropdown({
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: value,
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        isDense: true,
      ),
      items: items
          .map((e) => DropdownMenuItem(value: e, child: Text(e.isEmpty ? 'none' : e)))
          .toList(),
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }
}
