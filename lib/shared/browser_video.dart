/// The <video> of the web client; see browser_video_web.dart. The apps play with mpv and never use this.
class BrowserVideo {
  bool get streams => false;
  bool can(String type) => false;
  Future<void> attach(Future<int> handle) async {}
  String stream(String base, String type, double duration, double start) => '';
  int get errorCode => 0;
  String get errorText => '';
  void stop() {}
  void close() {}
}
