import 'dart:js_interop';

/// Browsers cannot open raw TCP connections; the test is offered on Android only.
Future<bool> probeTcp(String host, int port) async => false;

@JS('navigator.userAgent')
external String get _agent;

/// What the browser says about itself.
String browserAgent() => _agent;

/// The browser's Back button.
void browserBack() => _back();

@JS('history.back')
external void _back();
