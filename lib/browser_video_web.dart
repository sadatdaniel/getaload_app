// Web: reaches the <video> that media_kit made, to feed it a stream of the server (web/stream.js) and to read its error.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('getaloadStream')
external JSObject _stream(JSObject video, String base, String type, double duration, double start);

@JS('getaloadKeepPlaying')
external JSFunction _keepPlaying(JSObject video);

class BrowserVideo {
  JSObject? _video, _playing;
  JSFunction? _release;

  /// iPhones have no MediaSource: they get the file itself.
  bool get streams => globalContext.has('MediaSource') && globalContext.has('getaloadStream');
  bool can(String type) =>
      streams &&
      ((globalContext['MediaSource'] as JSObject).callMethod('isTypeSupported'.toJS, type.toJS) as JSBoolean).toDart;

  Future<void> attach(Future<int> handle) async {
    final all = globalContext[r'$com.alexmercerind.media_kit.instances'] as JSObject?; // media_kit's own registry
    _video = all?['${await handle}'] as JSObject?;
    if (_video != null && globalContext.has('getaloadKeepPlaying')) _release ??= _keepPlaying(_video!);
  }

  /// Address for the player; the server's answer is fetched and seeked behind it.
  String stream(String base, String type, double duration, double start) {
    stop();
    _playing = _stream(_video!, base, type, duration, start);
    return (_playing!['url'] as JSString).toDart;
  }

  /// MediaError.code: 0 none, 2 network, 3 can't decode, 4 can't open.
  int get errorCode => ((_video?['error'] as JSObject?)?['code'] as JSNumber?)?.toDartInt ?? 0;
  String get errorText => (_video?['getaloadError'] as JSString?)?.toDart ?? '';

  void close() {
    stop();
    _release?.callAsFunction();
    _release = null;
  }

  void stop() {
    _playing?.callMethod('stop'.toJS);
    _playing = null;
    _video?.delete('getaloadError'.toJS);
  }
}
