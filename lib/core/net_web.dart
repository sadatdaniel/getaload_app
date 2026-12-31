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

/// Whether a right click where the mouse is now opens a menu of ours: then the browser's stays away (web/page.js).
void ownMenu(bool own) => _ownMenu = own;

@JS('getaloadOwnMenu')
external set _ownMenu(bool own);

/// Lets the browser save what is behind a link. Through a link on the page: a new window for every file counts as a
/// pop-up, and only the first would open.
void browserSave(String url) {
  final a = _create('a');
  a.href = url;
  a.download = '';
  a.click();
}

@JS('document.createElement')
external _Link _create(String tag);

extension type _Link(JSObject _) implements JSObject {
  external set href(String url);
  external set download(String name);
  external void click();
}
