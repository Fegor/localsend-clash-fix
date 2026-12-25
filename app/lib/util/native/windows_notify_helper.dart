import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

const _windowsNotifyChannel = MethodChannel('org.localsend.localsend_app/windows_notify');
final _logger = Logger('WindowsNotify');

/// Shows a native Windows bottom-right toast/balloon notification via the
/// Win32 runner channel. No-op on non-Windows platforms.
Future<void> showWindowsSyncNotification({
  required String title,
  required String body,
}) async {
  if (kIsWeb || !Platform.isWindows) {
    return;
  }
  try {
    await _windowsNotifyChannel.invokeMethod<bool>('showNotification', {
      'title': title,
      'body': body,
    });
  } catch (e) {
    _logger.warning('Could not show Windows notification', e);
  }
}

/// Returns the connected Windows Wi-Fi SSID (or null when on Ethernet /
/// disconnected / blocked by OS location settings).
Future<String?> getWindowsWifiSsid() async {
  if (kIsWeb || !Platform.isWindows) {
    return null;
  }
  try {
    final ssid = await _windowsNotifyChannel.invokeMethod<String>('getWifiSsid');
    final trimmed = ssid?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  } catch (e) {
    _logger.warning('Could not read Windows Wi-Fi SSID', e);
    return null;
  }
}
