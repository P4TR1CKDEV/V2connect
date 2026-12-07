import 'dart:io';

import 'package:flutter/services.dart';

/// Native platform controls across Windows (C++ Win32 runner), Android (Kotlin VpnService),
/// and Linux (notify-send / standard window). Safe no-op in widget tests.
class WindowControls {
  static const MethodChannel _channel = MethodChannel('v2connect/window');
  static const MethodChannel _androidChannel = MethodChannel('v2connect/android');

  static bool get isDesktopBorderless => Platform.isWindows;

  /// Registers callbacks invoked by Windows System Tray, single-instance .vc open,
  /// or Android Notification / Quick Settings actions.
  static void setTrayCallbacks({
    required Future<void> Function() onToggleConnect,
    required Future<void> Function() onQuit,
    Future<void> Function(String path)? onOpenVCFile,
    void Function(Map<String, dynamic> info)? onAndroidNetworkChanged,
  }) {
    if (Platform.isWindows) {
      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'trayToggleConnect':
            await onToggleConnect();
            break;
          case 'trayQuit':
            await onQuit();
            break;
          case 'openVCFile':
            final path = call.arguments as String?;
            if (path != null && path.isNotEmpty && onOpenVCFile != null) {
              await onOpenVCFile(path);
            }
            break;
        }
      });
    } else if (Platform.isAndroid) {
      _androidChannel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'vpnToggleConnect':
          case 'vpnDisconnectFromNotification':
            await onToggleConnect();
            break;
          case 'openVCFile':
            final path = call.arguments as String?;
            if (path != null && path.isNotEmpty && onOpenVCFile != null) {
              await onOpenVCFile(path);
            }
            break;
          case 'networkChanged':
            if (call.arguments is Map && onAndroidNetworkChanged != null) {
              final map = Map<String, dynamic>.from(call.arguments as Map);
              onAndroidNetworkChanged(map);
            }
            break;
        }
      });
    }
  }

  static Future<void> startDrag() async {
    if (!isDesktopBorderless) return;
    try {
      await _channel.invokeMethod<void>('startDrag');
    } catch (_) {}
  }

  static Future<void> minimize() async {
    if (!isDesktopBorderless) return;
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<void> hideToTray() async {
    if (!isDesktopBorderless) return;
    try {
      await _channel.invokeMethod<void>('hideToTray');
    } catch (_) {}
  }

  static Future<void> showWindow() async {
    if (!isDesktopBorderless) return;
    try {
      await _channel.invokeMethod<void>('showWindow');
    } catch (_) {}
  }

  static Future<bool> isElevated() async {
    if (!isDesktopBorderless) return false;
    try {
      return (await _channel.invokeMethod<bool>('isElevated')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> restartAsAdmin() async {
    if (!isDesktopBorderless) return false;
    try {
      return (await _channel.invokeMethod<bool>('restartAsAdmin')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> allowHotspotFirewall({
    required int httpPort,
    required int socksPort,
  }) async {
    if (!isDesktopBorderless) return false;
    try {
      return (await _channel.invokeMethod<bool>('allowHotspotFirewall', {
            'httpPort': httpPort,
            'socksPort': socksPort,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> updateTrayStatus({
    required bool connected,
    required String tooltip,
  }) async {
    if (!isDesktopBorderless) return;
    try {
      await _channel.invokeMethod<void>('updateTrayStatus', {
        'connected': connected,
        'tooltip': tooltip,
      });
    } catch (_) {}
  }

  /// Sends a native OS event notification (Connected / Disconnected / Reconnecting).
  static Future<void> showNotification({
    required String title,
    required String body,
  }) async {
    if (Platform.isWindows) {
      try {
        await _channel.invokeMethod<void>('showNotification', {
          'title': title,
          'body': body,
        });
      } catch (_) {}
    } else if (Platform.isAndroid) {
      try {
        await _androidChannel.invokeMethod<void>('showNotification', {
          'title': title,
          'body': body,
        });
      } catch (_) {}
    } else if (Platform.isLinux) {
      try {
        await Process.start('notify-send', ['-a', 'V2connect', title, body]);
      } catch (_) {}
    }
  }

  /// Shows or updates the permanent live data-usage notification while connected.
  static Future<void> updateLiveBanner({
    required String title,
    required String stats,
  }) async {
    if (Platform.isWindows) {
      try {
        await _channel.invokeMethod<void>('updateLiveBanner', {
          'title': title,
          'stats': stats,
        });
      } catch (_) {}
    } else if (Platform.isAndroid) {
      try {
        await _androidChannel.invokeMethod<void>('updateLiveNotification', {
          'title': title,
          'stats': stats,
        });
      } catch (_) {}
    }
  }

  /// Dismisses the permanent live data-usage notification when disconnected.
  static Future<void> hideLiveBanner() async {
    if (Platform.isWindows) {
      try {
        await _channel.invokeMethod<void>('hideLiveBanner');
      } catch (_) {}
    } else if (Platform.isAndroid) {
      try {
        await _androidChannel.invokeMethod<void>('stopVpnService');
      } catch (_) {}
    }
  }

  /// Android-only: starts the native VpnService + permanent foreground notification.
  static Future<bool> startAndroidVpn({
    required String profileName,
    required int httpPort,
    required int socksPort,
  }) async {
    if (!Platform.isAndroid) return true;
    try {
      return (await _androidChannel.invokeMethod<bool>('startVpnService', {
            'profileName': profileName,
            'httpPort': httpPort,
            'socksPort': socksPort,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Android-only: queries the phone's real Access Point / Hotspot IPv4 address for proxy tethering.
  static Future<String> getAndroidShareIP() async {
    if (!Platform.isAndroid) return '';
    try {
      final ip = await _androidChannel.invokeMethod<String>('getDeviceIPv4');
      if (ip != null && ip.trim().isNotEmpty && ip.trim() != '0.0.0.0') {
        return ip.trim();
      }
    } catch (_) {}
    return '192.168.43.1';
  }

  /// Android-only: queries active Wi-Fi / Mobile Data connection state, IPv4, and Access Point IP.
  static Future<Map<String, dynamic>?> getAndroidNetworkInfo() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _androidChannel.invokeMethod<dynamic>('getActiveNetworkInfo');
      if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } catch (_) {}
    return null;
  }

  static Future<void> close() async {
    if (!isDesktopBorderless) return;
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }

  static Future<String?> pickOpenVCFile() async {
    if (Platform.isWindows) {
      try {
        return await _channel.invokeMethod<String>('pickOpenVCFile');
      } catch (_) {
        return null;
      }
    }
    if (Platform.isAndroid) {
      try {
        return await _androidChannel.invokeMethod<String>('pickOpenVCFile');
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static Future<String?> pickSaveVCFile([String suggestedName = 'config.vc']) async {
    if (!isDesktopBorderless) return null;
    try {
      return await _channel.invokeMethod<String>('pickSaveVCFile', suggestedName);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> pickSaveTextFile([String suggestedName = 'v2connect-logs.txt']) async {
    if (!isDesktopBorderless) return null;
    try {
      return await _channel.invokeMethod<String>('pickSaveTextFile', suggestedName);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> pickSaveJsonFile([String suggestedName = 'v2connect-backup.json']) async {
    if (!isDesktopBorderless) return null;
    try {
      return await _channel.invokeMethod<String>('pickSaveJsonFile', suggestedName);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> pickOpenJsonFile() async {
    if (!isDesktopBorderless) return null;
    try {
      return await _channel.invokeMethod<String>('pickOpenJsonFile');
    } catch (_) {
      return null;
    }
  }
}
