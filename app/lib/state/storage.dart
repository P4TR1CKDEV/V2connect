import 'dart:convert';
import 'dart:io';

import '../core_bridge/models.dart';

/// Persists V2connect profiles, subscriptions, saved payloads, and runtime settings cleanly on disk
/// (`%APPDATA%\V2connect\state.json` on Windows, `~/.config/v2connect/state.json` on Linux).
class AppStorage {
  static File _stateFile() {
    if (Platform.isAndroid) {
      return File('/data/user/0/com.v2connect.v2connect/files/state.json');
    }
    String baseDir;
    if (Platform.isWindows) {
      baseDir = Platform.environment['APPDATA'] ?? Directory.current.path;
    } else {
      final home = Platform.environment['HOME'] ?? Directory.current.path;
      baseDir = '$home/.config';
    }
    return File('$baseDir${Platform.pathSeparator}V2connect${Platform.pathSeparator}state.json');
  }

  static Map<String, dynamic>? loadRaw() {
    try {
      final f = _stateFile();
      if (!f.existsSync()) return null;
      return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static void save({
    required List<V2Profile> profiles,
    required int selectedIndex,
    required List<SubscriptionItem> subscriptions,
    required List<SavedPayload> savedPayloads,
    required RuntimeSettings settings,
  }) {
    try {
      final f = _stateFile();
      if (!f.parent.existsSync()) {
        f.parent.createSync(recursive: true);
      }
      final payload = {
        'version': 2,
        'selected_index': selectedIndex,
        'profiles': profiles.map((p) => p.toJson()).toList(),
        'subscriptions': subscriptions.map((s) => s.toJson()).toList(),
        'saved_payloads': savedPayloads.map((p) => p.toJson()).toList(),
        'settings': settings.toJson(),
      };
      f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(payload));
    } catch (_) {}
  }
}
