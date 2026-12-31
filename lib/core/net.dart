import 'dart:io';

/// Whether a TCP connection to host:port succeeds within 5 seconds (from this device).
Future<bool> probeTcp(String host, int port) async {
  try {
    final s = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

/// What the browser says about itself; there is none here.
String browserAgent() => '';

/// The browser's Back button; there is none here.
void browserBack() {}

/// Whether a right click where the mouse is now opens a menu of ours instead of the browser's; there is none here.
void ownMenu(bool own) {}

/// Lets the browser save what is behind a link; there is none here.
void browserSave(String url) {}
