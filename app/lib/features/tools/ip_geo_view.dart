import 'package:material_ui/material_ui.dart';

import '../../state/app_controller.dart';

/// NetMod Pin-icon screen: IP Geo Lookup (checks active tunneled/public IP or any target IP).
class IPGeoView extends StatefulWidget {
  final AppController controller;

  const IPGeoView({super.key, required this.controller});

  @override
  State<IPGeoView> createState() => _IPGeoViewState();
}

class _IPGeoViewState extends State<IPGeoView> {
  final _ipCtrl = TextEditingController();

  @override
  void dispose() {
    _ipCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final geo = c.ipGeoResult;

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
              const Text(
                'IP Geo Lookup',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Check My Current IP',
                icon: const Icon(Icons.my_location_rounded, size: 20),
                onPressed: c.isCoreReady && !c.isLookingUpGeo
                    ? () {
                        _ipCtrl.clear();
                        c.lookupIPGeo();
                      }
                    : null,
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 84),
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ipCtrl,
                      style: const TextStyle(fontSize: 13),
                      onSubmitted: (_) => c.lookupIPGeo(_ipCtrl.text),
                      decoration: InputDecoration(
                        hintText: 'Leave blank for My IP, or enter IP',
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
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: c.isCoreReady && !c.isLookingUpGeo
                        ? () => c.lookupIPGeo(_ipCtrl.text)
                        : null,
                    child: Text(c.isLookingUpGeo ? '...' : 'Lookup'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (c.ipGeoError != null)
                Text(c.ipGeoError!, style: TextStyle(color: cs.error, fontSize: 12)),
              if (geo != null)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Theme.of(context).dividerColor),
                  ),
                  child: Column(
                    children: [
                      _geoRow('IP Address', geo.ip, highlight: true),
                      _geoRow('Country', '${geo.country} (${geo.code})'),
                      _geoRow('Region / City', '${geo.region}, ${geo.city}'),
                      _geoRow('ISP', geo.isp),
                      _geoRow('Org', geo.org),
                      _geoRow('ASN', geo.asn),
                      _geoRow('Timezone', geo.timezone),
                      _geoRow('Coords', '${geo.lat}, ${geo.lon}'),
                    ],
                  ),
                )
              else if (!c.isLookingUpGeo)
                Padding(
                  padding: const EdgeInsets.only(top: 32),
                  child: Column(
                    children: [
                      Icon(Icons.location_on_outlined, size: 42, color: cs.onSurfaceVariant),
                      const SizedBox(height: 10),
                      Text(
                        'Tap Lookup to inspect your current public or tunneled IP location & ISP.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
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

  Widget _geoRow(String label, String value, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF8B949E)),
            ),
          ),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '-' : value,
              style: TextStyle(
                fontSize: 12.5,
                fontFamily: highlight ? 'Consolas' : null,
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
