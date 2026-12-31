// The video player (media_kit / libmpv). Plays any Playable: server files through the local pinning proxy,
// files on the phone, and later plugin streams.
import 'dart:async';
import 'dart:math' show min;

import 'package:android_intent_plus/android_intent.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide Playable, Playlist;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/device.dart';
import '../core/api.dart';
import 'browser_play.dart';
import 'browser_video.dart' if (dart.library.js_interop) 'browser_video_web.dart';
import 'middle_text.dart';
import 'pick_folder.dart';
import 'media.dart';
import 'player_subs.dart';
import '../core/proxy.dart' if (dart.library.js_interop) '../core/proxy_web.dart';
import '../core/settings.dart';
import '../state/files.dart' show parentOf;
import 'subtitles.dart';
import 'ui.dart';
import 'watch.dart';
import 'window.dart';

bool _mediaKitReady = false;

Future<void> play(BuildContext context, Playable item, {Playlist? list}) {
  if (!_mediaKitReady) {
    MediaKit.ensureInitialized(); // here, not in main(), so the player stays out of the first download
    _mediaKitReady = true;
  }
  return Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PlayerScreen(item: item, list: list),
    ),
  );
}

class PlayerScreen extends StatefulWidget {
  final Playable item;
  final Playlist? list; // the rest of the folder, for previous/next
  const PlayerScreen({super.key, required this.item, this.list});
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with Says {
  // The app can outlive its screen while files are saved (Android): a film must not play on without one.
  late final AppLifecycleListener _life;
  final _keys = FocusNode(debugLabel: 'player keys');
  final _s = AppSettings.instance;
  late final _player = Player(
    configuration: PlayerConfiguration(bufferSize: _s.bufferMiB << 20, title: widget.item.title),
  );
  late final _video = VideoController(
    _player,
    configuration: VideoControllerConfiguration(hwdec: _s.hwdec, enableHardwareAcceleration: _s.hwdec != 'no'),
  );
  late double _subScale = _s.subtitleScale;
  BoxFit _fit = BoxFit.contain;
  String _hwdec = '';
  double _audioDelay = 0;
  late final _subs = PlayerSubs(_player, _mpv);
  late final SubStyle _st1 = _s.subStyle(1), _st2 = _s.subStyle(2); // mutated in place, saved on change
  bool _stats = false; // the stats-for-nerds overlay
  Map<String, String> _statVals = {};
  Timer? _statTimer;
  String _error = '';
  Timer? _saver;
  // The resume point while playback has not reached it yet. Saving meanwhile would store about 0, which means "start
  // over" and wipes the position saved on the server for the person's other devices.
  Duration? _pending;
  DateTime _openedAt = DateTime.now();

  /// mpv itself; null on web, where only basic playback is available.
  // Typed dynamic: the web build of media_kit has no setProperty/command, so they must not be referenced statically.
  dynamic get _mpv => kIsWeb ? null : _player.platform;
  late Playable _item = widget.item;
  late int _index = widget.list?.index ?? 0;

  // Phones: landscape videos turn the screen to landscape (also with auto-rotate off), like other players; the
  // rotate button overrides it for this session. Leaving the player gives the app its normal orientation back.
  bool _landscape = false, _rotatedByHand = false;

  // Swipe down to close (middle third: the left and right halves keep their brightness and volume swipes).
  double _drag = 0;

  void _dragEnd(DragEndDetails d) {
    if (_drag > 140 || (d.primaryVelocity ?? 0) > 900) {
      Navigator.maybePop(context); // dispose saves the position
    } else {
      setState(() => _drag = 0);
    }
  }

  void _orient(bool landscape) {
    if (!isPhone) return; // desktops and the web keep their window as it is
    _landscape = landscape;
    SystemChrome.setPreferredOrientations(
      landscape ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : [DeviceOrientation.portraitUp],
    );
  }

  void _followVideo(_) {
    final w = _player.state.width, h = _player.state.height;
    if (!_rotatedByHand && w != null && h != null && w > 0 && h > 0) _orient(w > h);
  }

  // ---- in a browser: the file itself, or a stream the server repackages (browser_play.dart) ----
  final _web = BrowserVideo();
  Map? _info; // what is inside the video; null: not known (no ffmpeg on the server, still downloading, in an archive)
  int _sound = 0; // the sound track, for videos with several
  List<WebSource> _sources = const [];
  WebSource? _source;
  bool _switching = false;
  static final _undecodable = <String>{}; // codecs this browser failed on, so the next episode starts right away

  Future<void> _openWeb(Duration? start) async {
    await _web.attach(_player.handle);
    _info = null;
    if (_path != null && _web.streams) {
      try {
        _info = await _api!.call('GET', '/v1/fs/video?path=${Uri.encodeQueryComponent(_path!)}') as Map;
      } catch (_) {} // the file itself, then
    }
    _sound = _info == null ? 0 : pickSound(soundsOf(_info!), _s.preferredLanguages);
    await _webFrom(start);
  }

  Future<void> _webFrom(Duration? start) async {
    _sources = _info == null ? const [WebSource('file')] : webSources(_info!, _sound, _web.can, _undecodable);
    await _webNext(start);
  }

  // The next way to play it; none left: say why.
  Future<void> _webNext(Duration? start) async {
    final reason = _web.errorText;
    if (_sources.isEmpty) {
      _web.stop();
      if (mounted) setState(() => _error = webProblem(_info, reason));
      return;
    }
    final s = _source = _sources.first;
    _sources = _sources.sublist(1);
    if (s.kind == 'file') {
      _web.stop();
      return _player.open(Media(_item.url, start: start));
    }
    final raw = (await _api!.signedPath(_path!)).toString();
    final url = _web.stream(
      '${raw.replaceFirst('/v1/raw/', '/v1/play/')}&a=$_sound${s.kind == 'convert' ? '&convert=1' : ''}',
      s.type,
      (_info!['duration'] as num).toDouble(),
      (start ?? Duration.zero).inMilliseconds / 1000,
    );
    await _player.open(Media(url)); // the stream starts at the resume point by itself
  }

  Future<void> _webError() async {
    final code = _web.errorCode, codec = (_info?['video'] as Map?)?['codec'] as String?;
    // Without a code the browser only says that a load was replaced, or that it waits for a click.
    if (code == 0 || _switching || !mounted) return;
    _switching = true;
    if (code == 3 && codec != null && codec != 'h264' && _source?.kind != 'convert') {
      _undecodable.add(codec);
      _sources = _sources.where((s) => s.kind == 'convert').toList();
    }
    final at = _player.state.position;
    try {
      await _webNext(_pending ?? (at > Duration.zero ? at : null));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
    _switching = false;
  }

  // The server the item is on, and its path there (null: a stream or a file on the phone, nothing can be saved).
  late final Api? _api = widget.item.via == null ? null : Api(widget.item.via!);
  String? get _path => (_item.source['archive'] ?? '').isEmpty && _api != null ? _item.source['path'] : null;

  // In a browser the focus falls back to the page when the bars hide, and then no shortcut would work until a click.
  void _keepKeys() {
    if (_keys.hasFocus) return;
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted && !_keys.hasFocus && (ModalRoute.of(context)?.isCurrent ?? false)) _keys.requestFocus();
    });
  }

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onDetach: _player.pause);
    _keys.addListener(_keepKeys);
    _subs.addListener(() => mounted ? setState(() {}) : null);
    _hwdec = _s.hwdec;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _player.stream.error.listen(_onError);
    // Playback moving on means the last error was a hiccup mpv recovered from.
    _player.stream.position.listen(
      (_) => _error.isNotEmpty && _player.state.playing ? setState(() => _error = '') : null,
    );
    _player.stream.width.listen(_followVideo);
    _player.stream.height.listen(_followVideo);
    _player.stream.completed.listen((done) {
      if (done && _s.autoplayNext && widget.list != null && _index + 1 < widget.list!.length) _announce();
      if (!done && _upNext != null) _stay(); // someone went back into this one
    });
    _open();
    _saver = Timer.periodic(const Duration(seconds: 5), (_) => _save());
  }

  // mpv also reports errors it recovers from (a damaged audio packet it skips), so an error is only shown when
  // playback has not moved on two seconds later.
  void _onError(String e) {
    if (kIsWeb) return unawaited(_webError());
    final at = _player.state.position;
    Timer(const Duration(seconds: 2), () {
      if (mounted && (!_player.state.playing || _player.state.position == at)) setState(() => _error = e);
    });
  }

  @override
  void dispose() {
    _life.dispose();
    _keys.dispose();
    _saver?.cancel();
    _count?.cancel();
    _statTimer?.cancel();
    _save(force: true);
    _subs.dispose();
    _web.close();
    _api?.close();
    _player.dispose();
    if (_madeFull) defaultExitNativeFullscreen();
    if (isPhone) SystemChrome.setPreferredOrientations([]); // back to the app's normal orientation
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _open() async {
    _pending = const Duration(days: 1); // no saving until this file's resume point is known (below)
    _openedAt = DateTime.now();
    final mpv = _mpv;
    if (mpv != null) {
      await mpv.setProperty('cache', 'yes');
      await mpv.setProperty('demuxer-max-bytes', '${_s.bufferMiB}MiB');
      await mpv.setProperty('demuxer-readahead-secs', '${_s.readaheadSecs}');
      if (_s.preferredLanguages.isNotEmpty) {
        await mpv.setProperty('alang', _s.preferredLanguages);
        await mpv.setProperty('slang', _s.preferredLanguages);
      }
    }
    // Where the person stopped on any of their devices (the server keeps the newest), else on this one.
    final start = await WatchSync.position(_item) ?? _s.position(_item.id);
    _pending = start;
    _openedAt = DateTime.now();
    if (kIsWeb) {
      await _openWeb(start);
    } else {
      final url = await LocalProxy.instance.wrap(_item.url, _item.via);
      await _player.open(Media(url, httpHeaders: _item.headers, start: start));
    }
    try {
      _ids.clear();
      await _subs.open(_item);
      // The one chosen for it before can have any name, so it may not be among those that belong to it.
      final mine = _s.subtitleOf(_item.id);
      if (mine != null && mine.contains('/') && !_subs.names.contains(mine.split('/').last) && !_subs.off) {
        await _useFile(mine).catchError((_) {}); // it was moved or deleted
      }
    } catch (e) {
      tell(e); // the video plays without them
    }
    if (start != null && mounted) {
      say(
        context,
        'Resumed at ${_fmt(start)}',
        action: SnackBarAction(
          label: 'Start over',
          onPressed: () {
            _pending = null; // starting over is a real choice: save it
            _player.seek(Duration.zero);
          },
        ),
      );
    }
  }

  void _save({bool force = false}) {
    final pos = _player.state.position, dur = _player.state.duration;
    if (dur == Duration.zero) return; // nothing loaded yet
    final p = _pending;
    if (p != null) {
      // Not at the resume point yet (it can take a moment); give up waiting after 15 s in case the start was ignored.
      final waiting = DateTime.now().difference(_openedAt) < const Duration(seconds: 15);
      if (pos + const Duration(seconds: 2) < p && waiting) return;
      _pending = null;
    }
    _s.savePosition(_item.id, pos, dur);
    _s.touchRecent(_item.toJson(), pos, dur);
    WatchSync.push(_item, pos, dur, force: force);
  }

  // ---- up next: a few seconds to say no before the next one starts ----

  int? _upNext; // seconds left
  Timer? _count;

  void _announce() {
    _count?.cancel();
    setState(() => _upNext = 5);
    _count = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_upNext == 1) return unawaited(_go(1));
      setState(() => _upNext = _upNext! - 1);
    });
  }

  void _stay() {
    _count?.cancel();
    if (_upNext != null) setState(() => _upNext = null);
  }

  Widget _upNextBox() => Material(
    color: const Color(0xE61E293B),
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Up next in $_upNext s', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: MiddleText(widget.list!.name(_index + 1), style: const TextStyle(color: Colors.white)),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _stay,
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: const Text('Stop'),
              ),
              FilledButton(onPressed: () => _go(1), child: const Text('Play now')),
            ],
          ),
        ],
      ),
    ),
  );

  // Previous or next file of the folder. The current position is saved first, so coming back resumes.
  Future<void> _go(int delta) async {
    _stay();
    final list = widget.list;
    final i = _index + delta;
    if (list == null || i < 0 || i >= list.length) return;
    _save(force: true);
    try {
      final next = await list.open(i);
      if (!mounted) return;
      setState(() {
        _item = next;
        _index = i;
        _error = '';
      });
      await _open();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  // Our own fullscreen: media_kit's opens another route, which would lose our subtitles and overlays. Asking the
  // window itself also notices when the browser left fullscreen by Escape.
  bool _madeFull = false;
  Future<void> _fullscreen() async {
    final v = View.of(context);
    if (v.physicalSize.height >= v.display.size.height - 1) return defaultExitNativeFullscreen();
    _madeFull = true;
    return defaultEnterNativeFullscreen();
  }

  DateTime _clickedAt = DateTime(0);
  // A double-click on the picture (not on the bars above and below it) switches fullscreen.
  void _doubleClick(PointerUpEvent e) {
    final h = MediaQuery.sizeOf(context).height, now = DateTime.now();
    if (!isDesktop || e.position.dy < 64 || e.position.dy > h - 110) return;
    final twice = now.difference(_clickedAt) < const Duration(milliseconds: 400);
    _clickedAt = twice ? DateTime(0) : now;
    if (twice) _fullscreen();
  }

  void _volumeBy(double d) => _player.setVolume((_player.state.volume + d).clamp(0, 100));

  void _seekBy(int secs) {
    final p = _player.state.position + Duration(seconds: secs);
    _player.seek(p < Duration.zero ? Duration.zero : p);
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  Future<void> _openWith() async {
    final url = await LocalProxy.instance.wrap(_item.url, _item.via);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // The proxy link only works while this app is alive; other apps play it like any http stream.
      await AndroidIntent(action: 'action_view', data: url, type: 'video/*').launchChooser('Open with');
    } else {
      await launchUrl(Uri.parse(url), webOnlyWindowName: '_blank');
    }
  }

  // ---- sheets ----

  static String _label(dynamic t) {
    final parts = <String>[
      if ((t.title ?? '').isNotEmpty) t.title,
      if ((t.language ?? '').isNotEmpty) t.language,
      if ((t.codec ?? '').isNotEmpty) t.codec,
      if (t is AudioTrack && (t.channels ?? '').isNotEmpty) t.channels!,
      if (t is VideoTrack && t.w != null) '${t.w}x${t.h}',
    ];
    return parts.isEmpty ? 'Track ${t.id}' : parts.join(' · ');
  }

  Widget _section(String title, List<Widget> chips) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: chips),
      ],
    ),
  );

  // ---- subtitles: two lines, each with its own position, look and timing ----

  // Drawn by us (media_kit's own view is hidden) so subtitle 1 and 2 can sit in different places and styles.
  // If both are put at the same edge and distance, they stack instead of overlapping.
  Widget _subtitles(List<String> lines) => LayoutBuilder(
    builder: (c, box) {
      final h = box.maxHeight;
      Widget text(String s, SubStyle st) {
        final fs = (h * 0.045 * st.size * _subScale).clamp(10.0, 72.0);
        final base = TextStyle(fontSize: fs, height: 1.25, fontWeight: st.bold ? FontWeight.w700 : FontWeight.w500);
        final fill = Text(
          s,
          textAlign: TextAlign.center,
          style: base.copyWith(color: Color(st.color)),
        );
        if (st.background == 'outline') {
          final stroke = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = fs * 0.14
            ..strokeJoin = StrokeJoin.round
            ..color = Colors.black;
          return Stack(
            children: [
              Text(
                s,
                textAlign: TextAlign.center,
                style: base.copyWith(foreground: stroke),
              ),
              fill,
            ],
          );
        }
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: st.background == 'box' ? Colors.black.withValues(alpha: 0.6) : null,
            borderRadius: BorderRadius.circular(4),
          ),
          child: fill,
        );
      }

      final one = lines.isNotEmpty ? lines[0].trim() : '', two = lines.length > 1 ? lines[1].trim() : '';
      Widget at(SubStyle st, List<Widget> children) => Positioned(
        left: 24,
        right: 24,
        top: st.top ? h * st.offset : null,
        bottom: st.top ? null : h * st.offset,
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      );
      final together = _st1.top == _st2.top && (_st1.offset - _st2.offset).abs() < 0.08;
      return Stack(
        children: [
          if (together && one.isNotEmpty && two.isNotEmpty)
            at(_st1, _st1.top ? [text(one, _st1), text(two, _st2)] : [text(two, _st2), text(one, _st1)])
          else ...[
            if (one.isNotEmpty) at(_st1, [text(one, _st1)]),
            if (two.isNotEmpty) at(_st2, [text(two, _st2)]),
          ],
        ],
      );
    },
  );

  void _subStyleDialog(int n) {
    _popup(
      'Subtitle $n',
      (c) => StatefulBuilder(
        builder: (c, set) {
          final st = n == 1 ? _st1 : _st2;
          void apply(VoidCallback f) {
            setState(f);
            set(() {});
            _s.setSubStyle(n, st);
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _section('Position', [
                  ChoiceChip(
                    label: const Text('Bottom'),
                    selected: !st.top,
                    onSelected: (_) => apply(() => st.top = false),
                  ),
                  ChoiceChip(label: const Text('Top'), selected: st.top, onSelected: (_) => apply(() => st.top = true)),
                ]),
                Row(
                  children: [
                    const SizedBox(width: 120, child: Text('Distance from edge')),
                    Expanded(
                      child: Slider(value: st.offset, max: 0.45, onChanged: (v) => apply(() => st.offset = v)),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 120, child: Text('Size')),
                    Expanded(
                      child: Slider(value: st.size, min: 0.5, max: 2, onChanged: (v) => apply(() => st.size = v)),
                    ),
                  ],
                ),
                _section('Colour', [
                  for (final (c, l) in [
                    (0xFFFFFFFF, 'White'),
                    (0xFFFFE082, 'Yellow'),
                    (0xFF80DEEA, 'Cyan'),
                    (0xFFA5D6A7, 'Green'),
                  ])
                    ChoiceChip(
                      avatar: CircleAvatar(backgroundColor: Color(c), radius: 7),
                      label: Text(l),
                      selected: st.color == c,
                      onSelected: (_) => apply(() => st.color = c),
                    ),
                ]),
                _section('Background', [
                  for (final (v, l) in [('outline', 'Outline'), ('box', 'Box'), ('none', 'None')])
                    ChoiceChip(
                      label: Text(l),
                      selected: st.background == v,
                      onSelected: (_) => apply(() => st.background = v),
                    ),
                  FilterChip(label: const Text('Bold'), selected: st.bold, onSelected: (v) => apply(() => st.bold = v)),
                ]),
                const SizedBox(height: 8),
                _timing(n - 1, () => set(() {})),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => apply(() {
                    final d = SubStyle.defaults(n);
                    st
                      ..top = d.top
                      ..offset = d.offset
                      ..size = d.size
                      ..color = d.color
                      ..background = d.background
                      ..bold = d.bold;
                  }),
                  child: const Text('Reset to default'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ---- stats for nerds (like YouTube's, or MangoHud above the picture) ----

  static const _statProps = [
    'video-codec',
    'hwdec-current',
    'video-params/w',
    'video-params/h',
    'container-fps',
    'estimated-vf-fps',
    'video-bitrate',
    'audio-codec-name',
    'audio-bitrate',
    'audio-params/channel-count',
    'audio-params/samplerate',
    'frame-drop-count',
    'decoder-frame-drop-count',
    'demuxer-cache-duration',
    'cache-speed',
    'avsync',
    'file-format',
  ];

  void _toggleStats() {
    setState(() => _stats = !_stats);
    _statTimer?.cancel();
    if (_stats) {
      _pollStats();
      _statTimer = Timer.periodic(const Duration(seconds: 1), (_) => _pollStats());
    }
  }

  Future<void> _pollStats() async {
    final m = <String, String>{};
    final mpv = _mpv;
    if (mpv != null) {
      for (final p in _statProps) {
        try {
          m[p] = await mpv.getProperty(p) as String;
        } catch (_) {} // not available for this file (e.g. no audio)
      }
    }
    if (mounted) setState(() => _statVals = m);
  }

  Widget _statsBox() {
    final v = _statVals, st = _player.state;
    String g(String k) => v[k] ?? '';
    double n(String k) => double.tryParse(g(k)) ?? 0;
    String rate(double bits) =>
        bits >= 1e6 ? '${(bits / 1e6).toStringAsFixed(2)} Mb/s' : '${(bits / 1e3).round()} kb/s';
    final hw = g('hwdec-current');
    final rows = <(String, String)>[
      (
        'Video',
        [
          if (g('video-codec').isNotEmpty) g('video-codec').split(' ').first,
          '${st.width ?? g('video-params/w')}x${st.height ?? g('video-params/h')}',
          if (n('container-fps') > 0) '${n('container-fps').toStringAsFixed(2)} fps',
        ].join('  '),
      ),
      if (_mpv != null) ('Decoder', hw.isEmpty || hw == 'no' ? 'software' : 'hardware ($hw)'),
      if (_mpv != null) ('Bitrate', 'video ${rate(n('video-bitrate'))}  audio ${rate(n('audio-bitrate'))}'),
      if (g('audio-codec-name').isNotEmpty)
        (
          'Audio',
          '${g('audio-codec-name')}  ${g('audio-params/channel-count')} ch  ${g('audio-params/samplerate')} Hz',
        ),
      if (_mpv != null)
        (
          'Dropped',
          'decoder ${g('decoder-frame-drop-count').isEmpty ? 0 : g('decoder-frame-drop-count')}  '
              'output ${g('frame-drop-count').isEmpty ? 0 : g('frame-drop-count')}',
        ),
      (
        'Buffer',
        _mpv != null
            ? '${n('demuxer-cache-duration').toStringAsFixed(1)} s ahead  ${(n('cache-speed') / 1e6).toStringAsFixed(2)} MB/s in'
            : '${(st.buffer - st.position).inSeconds} s ahead',
      ),
      if (_mpv != null) ('A/V sync', '${(n('avsync') * 1000).toStringAsFixed(0)} ms'),
      ('Playback', '${st.rate}x  volume ${st.volume.round()}  ${g('file-format')}'),
      (
        'Source',
        _item.via != null
            ? 'server via ${_item.url.startsWith('https') && _item.via!.fp.isNotEmpty ? 'pinned proxy' : 'direct link'}'
            : 'this device',
      ),
    ];
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(8)),
      child: DefaultTextStyle(
        style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: Colors.white, height: 1.45),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (k, val) in rows)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 72,
                    child: Text(k, style: const TextStyle(color: Color(0xFF80DEEA))),
                  ),
                  Text(val),
                ],
              ),
          ],
        ),
      ),
    );
  }

  // Beside the picture, so that it can be seen what a choice does.
  Future<void> _popup(String title, WidgetBuilder content) => showPopup(context, title, content, beside: true);

  // ---- choosing tracks and subtitles ----

  Widget _timing(int n, VoidCallback changed) => _stepper(
    'Timing (+ later, − earlier)',
    '${_subs.delay[n] >= 0 ? '+' : ''}${_subs.delay[n].toStringAsFixed(1)} s',
    () => _subs.shift(n, -0.1).then((_) => changed()),
    () => _subs.shift(n, 0.1).then((_) => changed()),
  );

  final _ids = <String, String>{}; // of the files taken while this one plays: path and track

  // Files taken here can have any name, so these are remembered with their path.
  Future<void> _choose(String id) async {
    await _subs.choose(id);
    final path = _ids.entries.where((e) => e.value == id).firstOrNull?.key;
    if (path != null) await _s.rememberSubtitle(_item.id, path);
  }

  /// Shows a subtitle file of the server, and remembers it for this video.
  Future<void> _useFile(String path) async {
    if (_ids[path] case final id?) return _choose(id);
    final e = FileEntry(name: path.split('/').last, path: path);
    final tag = subtitleTag(e.name, _path?.split('/').last ?? '') ?? stemOf(e.name);
    await _subs.add(
      SubtitleSource((await _api!.signedUrl(e)).toString(), title: e.name, language: languageOf(tag)),
      _item.via,
    );
    _ids[path] = _subs.chosen[0];
    await _choose(_subs.chosen[0]);
  }

  void _find() => findSubtitles(
    context,
    _api!,
    _path!,
    show: _useFile,
    drop: (path) async {
      final id = _ids.remove(path);
      if (id != null) await _subs.remove(id);
    },
  );

  // The next subtitle, to see which one fits. Said in a message with a way on.
  Future<void> _nextSubtitle() async {
    final id = _subs.next;
    if (id == null) {
      return tell(_subs.tracks.isEmpty ? 'This video has no subtitles yet (C).' : 'There is only this one.');
    }
    await _showSubtitle(id);
  }

  Future<void> _showSubtitle(String id) async {
    try {
      await _choose(id);
    } catch (e) {
      return tell(e);
    }
    final all = _subs.tracks, i = all.indexWhere((t) => t.$1 == id);
    if (!mounted || i < 0) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar(); // of the one before
    say(
      context,
      '${all[i].$2} (${i + 1} of ${all.length})',
      action: all.length < 2 ? null : SnackBarAction(label: 'Try next', onPressed: _nextSubtitle),
      duration: const Duration(seconds: 6),
    );
  }

  // The subtitle files beside the video that aren't in the list, because they are named differently. Those of the other
  // videos there, say the other episodes, are left out: "Choose from my files" shows them.
  Future<List<FileEntry>> _others() async {
    if (_path == null) return const [];
    try {
      final l = await _api!.list(parentOf(_path!)), others = l.where((e) => e.isVideo && e.path != _path);
      bool free(FileEntry s) => others.every((v) => subtitleTag(s.name, v.name) == null);
      return l.where((e) => e.isSubtitle && !_subs.names.contains(e.name) && free(e)).toList()
        ..sort((a, b) => byName(a.name, b.name));
    } catch (_) {
      return const []; // the rest of the window works without them
    }
  }

  /// Subtitle files from this device: saved next to the video on the server, and shown.
  Future<void> _addFiles(List<(String, Uint8List)> files) async {
    final video = _path;
    if (video == null) return tell('Subtitles can only be added to files on your server.');
    if (files.isEmpty) return tell('Only subtitle files can be added here.');
    try {
      for (final (name, data) in files) {
        await _useFile(await uploadSubtitle(_api!, name, data, video: video));
      }
      Api.filesChanged.value++;
      tell(files.length == 1 ? 'Subtitles added and saved next to the video' : '${files.length} subtitles added');
    } catch (e) {
      tell(e);
    }
  }

  Future<void> _browse() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: FileEntry.subtitleExts.toList(),
    );
    if (picked.isNotEmpty) await _addFiles([for (final f in picked) (f.name, await f.readAsBytes())]);
  }

  Future<void> _fromServer() async {
    final dir = _path!.substring(0, _path!.lastIndexOf('/'));
    final p = await pickFolder(context, _api!, '', file: (e) => e.isSubtitle, start: dir.isEmpty ? '/' : dir);
    if (p == null) return;
    try {
      await _useFile(p);
    } catch (e) {
      tell(e);
    }
  }

  Future<void> _tracks() async {
    await _subs.refresh();
    final others = _others();
    if (!mounted) return;
    // A sheet covers the place of the subtitles, so it closes and a message offers the next one.
    final small = WindowSize.of(context).compact;
    await _popup(
      'Subtitles and audio',
      (c) => ListenableBuilder(
        listenable: _subs,
        builder: (c, _) => StatefulBuilder(
          builder: (c, set) {
            final cs = Theme.of(c).colorScheme;
            final tr = _player.state.tracks, cur = _player.state.track;
            final audio = tr.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
            final video = tr.video.where((t) => t.id != 'auto' && t.id != 'no').toList();
            final subs = _subs.tracks;
            void pick(int n, String id) => _subs.pick(n, id).catchError((e) => tell(e));
            void first(String id) {
              if (!small || id == 'no') return unawaited(_choose(id).catchError((e) => tell(e)));
              Navigator.pop(c);
              _showSubtitle(id);
            }

            Widget row(String title, {String? sub, IconData? icon, bool on = false, VoidCallback? tap}) => ListTile(
              dense: true,
              selected: on,
              selectedTileColor: cs.primaryContainer,
              leading: SizedBox(width: 20, child: Icon(on ? Icons.check : icon, size: 18)),
              title: Text(title, style: const TextStyle(fontSize: 14)),
              subtitle: sub == null || sub.isEmpty || sub == title
                  ? null
                  : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: tap,
            );
            // Leaves this window first: these open one of their own.
            VoidCallback then(VoidCallback f) => () {
              Navigator.pop(c);
              f();
            };
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  row('Off', on: _subs.chosen[0] == 'no', tap: () => first('no')),
                  for (final (id, name, from) in subs)
                    row(name, sub: from, on: _subs.chosen[0] == id, tap: () => first(id)),
                  FutureBuilder(
                    future: others,
                    builder: (_, snap) {
                      final more = (snap.data ?? const []).where((e) => !_subs.names.contains(e.name)).toList();
                      if (more.isEmpty) return const SizedBox();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                            child: Text(
                              'Also in this folder',
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
                            ),
                          ),
                          for (final e in more)
                            row(
                              e.name,
                              icon: Icons.closed_caption_outlined,
                              tap: () {
                                if (small) Navigator.pop(c);
                                _useFile(e.path).catchError(tell);
                              },
                            ),
                        ],
                      );
                    },
                  ),
                  if (_path != null) ...[
                    const Divider(height: 13),
                    row('Find subtitles online…', icon: Icons.search, tap: then(_find)),
                    row('Choose from my files…', icon: Icons.folder_outlined, tap: then(_fromServer)),
                    row(
                      isDesktop ? 'Add from this computer…' : 'Add from this device…',
                      sub: isDesktop ? 'Or drop a file on the video' : null,
                      icon: Icons.upload_file_outlined,
                      tap: then(_browse),
                    ),
                  ],
                  const Divider(height: 13),
                  if (_subs.chosen[0] != 'no')
                    Padding(padding: const EdgeInsets.only(left: 16), child: _timing(0, () => set(() {}))),
                  row('Position, size and style…', icon: Icons.tune, tap: then(() => _subStyleDialog(1))),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (subs.length > 1)
                          _section('Second subtitle (shown at the same time)', [
                            for (final (id, name, _) in [('no', 'Off', ''), ...subs])
                              ChoiceChip(
                                label: Text(name),
                                selected: _subs.chosen[1] == id,
                                // The first line's track can't be picked again here.
                                onSelected: id != 'no' && id == _subs.chosen[0] ? null : (_) => pick(1, id),
                              ),
                            if (_subs.chosen[1] != 'no')
                              ActionChip(
                                avatar: const Icon(Icons.tune, size: 16),
                                label: const Text('Position, timing, style'),
                                onPressed: then(() => _subStyleDialog(2)),
                              ),
                          ]),
                        if (audio.length > 1)
                          _section('Audio', [
                            for (final t in audio)
                              ChoiceChip(
                                label: Text(_label(t)),
                                selected: cur.audio.id == t.id,
                                onSelected: (_) => _player.setAudioTrack(t).then((_) => set(() {})),
                              ),
                          ]),
                        if (_info != null && soundsOf(_info!).length > 1)
                          _section('Audio', [
                            for (final (i, s) in soundsOf(_info!).indexed)
                              ChoiceChip(
                                label: Text(soundName(s, i)),
                                selected: _sound == i,
                                onSelected: (_) {
                                  _sound = i;
                                  set(() {});
                                  _webFrom(_player.state.position).catchError((e) => tell(e));
                                },
                              ),
                          ]),
                        if (video.length > 1)
                          _section('Video', [
                            for (final t in video)
                              ChoiceChip(
                                label: Text(_label(t)),
                                selected: cur.video.id == t.id,
                                onSelected: (_) => _player.setVideoTrack(t).then((_) => set(() {})),
                              ),
                          ]),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _stepper(String label, String value, VoidCallback minus, VoidCallback plus) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(onPressed: minus, icon: const Icon(Icons.remove), tooltip: '$label down'),
      SizedBox(width: 64, child: Text(value, textAlign: TextAlign.center)),
      IconButton(onPressed: plus, icon: const Icon(Icons.add), tooltip: '$label up'),
    ],
  );

  void _quick() {
    _popup(
      'Playback',
      (c) => StatefulBuilder(
        builder: (c, set) {
          final mpv = _mpv;
          void update(VoidCallback f) {
            setState(f);
            set(() {});
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _section('Speed', [
                    for (final r in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                      ChoiceChip(
                        label: Text('${r}x'),
                        selected: _player.state.rate == r,
                        onSelected: (_) => _player.setRate(r).then((_) => set(() {})),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  if (mpv != null) ...[
                    _stepper(
                      'Audio delay',
                      '${_audioDelay.toStringAsFixed(1)} s',
                      () {
                        update(() => _audioDelay -= 0.1);
                        mpv.setProperty('audio-delay', '$_audioDelay');
                      },
                      () {
                        update(() => _audioDelay += 0.1);
                        mpv.setProperty('audio-delay', '$_audioDelay');
                      },
                    ),
                  ],
                  _stepper(
                    'Subtitle size',
                    '${(_subScale * 100).round()}%',
                    () => update(() => _subScale = (_subScale - 0.1).clamp(0.5, 3.0)),
                    () => update(() => _subScale = (_subScale + 0.1).clamp(0.5, 3.0)),
                  ),
                  _section('Picture', [
                    for (final (f, l) in [(BoxFit.contain, 'Fit'), (BoxFit.cover, 'Fill'), (BoxFit.fill, 'Stretch')])
                      ChoiceChip(label: Text(l), selected: _fit == f, onSelected: (_) => update(() => _fit = f)),
                  ]),
                  if (mpv != null)
                    _section('Decoder', [
                      for (final (v, l) in [('auto-safe', 'Hardware'), ('auto-copy', 'Compatible'), ('no', 'Software')])
                        ChoiceChip(
                          label: Text(l),
                          selected: _hwdec == v,
                          onSelected: (_) async {
                            await mpv.setProperty('hwdec', v);
                            update(() => _hwdec = v);
                          },
                        ),
                    ]),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Stats for nerds', style: TextStyle(fontSize: 14)),
                    value: _stats,
                    onChanged: (_) => update(_toggleStats),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final step = _s.seekStep;
    final list = widget.list;
    final back = {5: Icons.replay_5, 10: Icons.replay_10, 30: Icons.replay_30}[step] ?? Icons.replay;
    final fwd = {5: Icons.forward_5, 10: Icons.forward_10, 30: Icons.forward_30}[step] ?? Icons.forward;
    Widget button(IconData icon, String tip, VoidCallback? tap, {double size = 24}) => IconButton(
      icon: Icon(icon),
      iconSize: size,
      tooltip: tip,
      color: Colors.white,
      disabledColor: Colors.white24,
      onPressed: tap,
    );
    final title = Expanded(
      child: Text(
        list == null ? _item.title : '${_item.title}  ·  ${_index + 1} / ${list.length}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white),
      ),
    );
    final leave = button(Icons.arrow_back, 'Back (Esc)', () => Navigator.maybePop(context));
    final prev = _index > 0 ? () => _go(-1) : null;
    final next = list != null && _index + 1 < list.length ? () => _go(1) : null;
    final tools = [
      button(Icons.closed_caption_outlined, 'Subtitles and audio (C)', _tracks),

      button(Icons.tune, 'Playback (S)', _quick),
      button(Icons.open_in_new, 'Open with', _openWith),
    ];
    final fit = button(
      Icons.aspect_ratio,
      'Fit, fill or stretch',
      () => setState(() => _fit = {BoxFit.contain: BoxFit.cover, BoxFit.cover: BoxFit.fill}[_fit] ?? BoxFit.contain),
    );
    // Computers: one bar at the bottom that follows the mouse, a click pauses, the wheel changes the volume.
    final desktop = MaterialDesktopVideoControlsThemeData(
      playAndPauseOnTap: true,
      toggleFullscreenOnDoublePress: false, // ours, see _fullscreen
      hideMouseOnControlsRemoval: true,
      visibleOnMount: true,
      keyboardShortcuts: const {}, // ours, see _shortcuts
      topButtonBar: [leave, const SizedBox(width: 8), title],
      bottomButtonBar: [
        const MaterialDesktopPlayOrPauseButton(),
        if (list != null) ...[
          button(Icons.skip_previous, 'Previous file (P)', prev),
          button(Icons.skip_next, 'Next file (N)', next),
        ],
        const MaterialDesktopVolumeButton(),
        const MaterialDesktopPositionIndicator(),
        const Spacer(),
        ...tools,
        fit,
        button(Icons.fullscreen, 'Fullscreen (F)', _fullscreen),
      ],
    );
    final touch = MaterialVideoControlsThemeData(
      // Off the screen edge (phones round their corners), and above the bottom buttons: media_kit draws the bar in
      // the same 56-high strip as that row, so anything under 56 + a gap puts the bar across the buttons.
      seekBarMargin: const EdgeInsets.fromLTRB(24, 0, 24, 64),
      seekOnDoubleTap: true,
      seekOnDoubleTapBackwardDuration: Duration(seconds: step),
      seekOnDoubleTapForwardDuration: Duration(seconds: step),
      volumeGesture: true,
      brightnessGesture: true,
      speedUpOnLongPress: true,
      topButtonBar: [leave, const SizedBox(width: 8), title, ...tools],
      primaryButtonBar: [
        const Spacer(flex: 2),
        if (list != null) button(Icons.skip_previous, 'Previous file', prev, size: 32),
        const Spacer(),
        button(back, 'Back $step s', () => _seekBy(-step), size: 36),
        const Spacer(),
        const MaterialPlayOrPauseButton(iconSize: 56),
        const Spacer(),
        button(fwd, 'Forward $step s', () => _seekBy(step), size: 36),
        const Spacer(),
        if (list != null) button(Icons.skip_next, 'Next file', next, size: 32),
        const Spacer(flex: 2),
      ],
      bottomButtonBar: [
        const MaterialPositionIndicator(),
        const Spacer(),
        if (isPhone)
          button(Icons.screen_rotation, 'Rotate', () {
            _rotatedByHand = true;
            _orient(!_landscape);
          }),
        fit,
        // No fullscreen button: this screen is already fullscreen, and media_kit's fullscreen route would lose
        // our subtitle and stats overlays.
      ],
    );
    return Scaffold(
      backgroundColor: Colors.black,
      // Controls, subtitles and overlays stay clear of the notch and rounded corners (landscape especially).
      body: SafeArea(
        child: OwnMenu(
          child: FileDrop(
            extensions: FileEntry.subtitleExts,
            label: (_) => 'Drop to show these subtitles',
            onDrop: (files, _) => _addFiles(files),
            child: CallbackShortcuts(
              bindings: _shortcuts(step),
              child: Focus(
                focusNode: _keys,
                autofocus: true,
                // A click or tap on the video or its controls takes the keyboard focus; take it back, or Escape and the
                // other shortcuts stop working after the first click.
                child: Listener(
                  onPointerDown: (e) => e.buttons == kSecondaryButton ? _playerMenu(e.position) : null,
                  onPointerUp: (e) {
                    // Not from the menu a right click has just opened.
                    if (ModalRoute.of(context)?.isCurrent ?? false) _keys.requestFocus();
                    _doubleClick(e);
                  },
                  child: Transform.translate(
                    offset: Offset(0, _drag),
                    child: Opacity(
                      opacity: (1 - _drag / 500).clamp(0.4, 1.0),
                      child: Stack(
                        children: [
                          MaterialVideoControlsTheme(
                            normal: touch,
                            fullscreen: touch,
                            child: MaterialDesktopVideoControlsTheme(
                              normal: desktop,
                              fullscreen: desktop,
                              child: Video(
                                controller: _video,
                                fit: _fit,
                                controls: isDesktop ? MaterialDesktopVideoControls : MaterialVideoControls,
                                // Hidden: _subtitles draws both lines with their own position and style.
                                subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
                              ),
                            ),
                          ),
                          if (!isDesktop)
                            Positioned.fill(
                              child: Row(
                                children: [
                                  const Spacer(),
                                  Expanded(
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.translucent, // taps still reach the controls
                                      onVerticalDragUpdate: (d) =>
                                          setState(() => _drag = (_drag + d.delta.dy).clamp(0.0, 600.0)),
                                      onVerticalDragEnd: _dragEnd,
                                      onVerticalDragCancel: () => setState(() => _drag = 0),
                                    ),
                                  ),
                                  const Spacer(),
                                ],
                              ),
                            ),
                          // Our two subtitle lines (media_kit's own view is hidden), and the stats overlay. Neither takes taps.
                          IgnorePointer(
                            child: _mpv == null
                                ? StreamBuilder(
                                    stream: _player.stream.position, // about four times a second
                                    builder: (c, _) => _subtitles(_subs.linesAt(_player.state.position)),
                                  )
                                : StreamBuilder<List<String>>(
                                    stream: _player.stream.subtitle,
                                    initialData: _player.state.subtitle,
                                    builder: (c, snap) => _subtitles(snap.data ?? const []),
                                  ),
                          ),
                          if (_stats) Positioned(top: 64, left: 12, child: IgnorePointer(child: _statsBox())),
                          if (_upNext != null)
                            Positioned(
                              right: 16,
                              bottom: 96,
                              width: min(340, MediaQuery.sizeOf(context).width - 32),
                              child: _upNextBox(),
                            ),
                          if (_error.isNotEmpty)
                            Positioned(
                              left: 16,
                              right: 16,
                              bottom: 96,
                              child: Material(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Text(
                                    kIsWeb
                                        ? _error
                                        : "Can't play this: $_error. Try \"Open with\" or the software decoder.",
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _playerMenu(Offset at) => showContextMenu(context, at, [
    MenuAction(
      _player.state.playing ? 'Pause' : 'Play',
      icon: _player.state.playing ? Icons.pause : Icons.play_arrow,
      shortcut: 'Space',
      onTap: _player.playOrPause,
    ),
    MenuAction('Subtitles and audio…', icon: Icons.closed_caption_outlined, shortcut: 'C', onTap: _tracks),
    if (_subs.next != null)
      MenuAction('Next subtitle', icon: Icons.skip_next_outlined, shortcut: 'V', onTap: _nextSubtitle),
    MenuAction('Playback…', icon: Icons.tune, shortcut: 'S', onTap: _quick),
    if (isDesktop) MenuAction('Fullscreen', icon: Icons.fullscreen, shortcut: 'F', onTap: _fullscreen),
  ]);

  // Common player keys (YouTube, VLC, mpv): space/k play-pause, arrows/j/l seek, up/down volume, m mute, f fullscreen,
  // n/p next/previous file, [ ] speed, c tracks, v next subtitle, s settings, Escape back.
  Map<ShortcutActivator, VoidCallback> _shortcuts(int step) {
    double muted = 0;
    void speed(double d) => _player.setRate((_player.state.rate + d).clamp(0.25, 4.0));
    return {
      const SingleActivator(LogicalKeyboardKey.space): _player.playOrPause,
      const SingleActivator(LogicalKeyboardKey.keyK): _player.playOrPause,
      const SingleActivator(LogicalKeyboardKey.mediaPlayPause): _player.playOrPause,
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-step),
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(step),
      const SingleActivator(LogicalKeyboardKey.keyV): _nextSubtitle,
      const SingleActivator(LogicalKeyboardKey.keyJ): () => _seekBy(-step),
      const SingleActivator(LogicalKeyboardKey.keyL): () => _seekBy(step),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _volumeBy(5),
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _volumeBy(-5),
      const SingleActivator(LogicalKeyboardKey.keyM): () {
        final v = _player.state.volume;
        _player.setVolume(v > 0 ? 0 : (muted > 0 ? muted : 100));
        muted = v;
      },
      const SingleActivator(LogicalKeyboardKey.keyN): () => _go(1),
      const SingleActivator(LogicalKeyboardKey.keyP): () => _go(-1),
      const SingleActivator(LogicalKeyboardKey.mediaTrackNext): () => _go(1),
      const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious): () => _go(-1),
      const SingleActivator(LogicalKeyboardKey.bracketLeft): () => speed(-0.25),
      const SingleActivator(LogicalKeyboardKey.bracketRight): () => speed(0.25),
      const SingleActivator(LogicalKeyboardKey.keyF): _fullscreen,
      const SingleActivator(LogicalKeyboardKey.keyC): _tracks,
      const SingleActivator(LogicalKeyboardKey.keyS): _quick,
      const SingleActivator(LogicalKeyboardKey.keyI): _toggleStats,
      const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
    };
  }
}
