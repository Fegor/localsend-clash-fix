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
