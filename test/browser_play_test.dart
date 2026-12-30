import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/shared/browser_play.dart';

Map<String, dynamic> film(
  String codec,
  String mime,
  List<Map<String, dynamic>> audio, {
  String container = 'mkv',
  bool convert = true,
}) => {
  'container': container,
  'duration': 90,
  'video': {'codec': codec, 'mime': mime},
  'audio': audio,
  'convert': convert,
};
const aac = {'codec': 'aac', 'copy': true}, dolby = {'codec': 'eac3', 'copy': false};

void main() {
  bool can(String t) => !t.contains('ac-3') && !t.contains('avc1.6E');
  List<String> kinds(Map info, {int sound = 0, Set<String> bad = const {}, bool Function(String)? ask}) => [
    for (final s in webSources(info, sound, ask ?? can, bad)) s.kind,
  ];

  test('the cheapest way that works comes first', () {
    expect(kinds(film('h264', 'avc1.640028', [aac])), ['file', 'copy', 'convert']);
    expect(kinds(film('h264', 'avc1.640028', [dolby])), ['copy', 'convert'], reason: 'the file would play silently');
    expect(kinds(film('h264', 'avc1.640028', [aac], container: 'other')), ['copy', 'convert'], reason: 'TS');
    expect(kinds(film('mpeg4', '', [aac], container: 'other')), ['convert']);
    expect(kinds(film('mpeg4', '', [aac], container: 'other', convert: false)), isEmpty);
    expect(
      kinds(
        film('vp8', '', [
          {'codec': 'vorbis'},
        ]),
      ),
      ['file', 'convert'],
    );
    expect(kinds(film('h264', 'avc1.640028', [])), ['file', 'copy', 'convert'], reason: 'no sound at all');
    expect(
      kinds({
        'audio': [aac],
        'container': 'mp4',
      }),
      ['file'],
      reason: 'music',
    );
  });

  test('a codec that failed here is not tried again', () {
    final hevc = film('hevc', 'hvc1.2.4.L120.B0', [aac]);
    expect(kinds(hevc), ['file', 'copy', 'convert']);
    expect(kinds(hevc, bad: {'hevc'}), ['convert']);
    expect(kinds(hevc, ask: (_) => false), ['convert']);
  });

  test('another sound track needs the stream, which names its sound', () {
    final two = film('h264', 'avc1.640028', [
      aac,
      {'codec': 'opus', 'copy': true},
    ]);
    expect(kinds(two, sound: 1), ['copy', 'convert']);
    expect(webSources(two, 1, can, {}).first.type, 'video/mp4; codecs="avc1.640028,opus"');
    expect(
      webSources(film('h264', 'avc1.640028', [dolby]), 0, can, {}).first.type,
      'video/mp4; codecs="avc1.640028,mp4a.40.2"',
    );
  });

  test('picks the preferred language, else the default track', () {
    final s = <Map<String, dynamic>>[
      {'language': 'jpn'},
      {'language': 'eng', 'default': true},
      {'language': 'ger'},
    ];
    expect(pickSound(s, ''), 1);
    expect(pickSound(s, 'de, en'), 2);
    expect(pickSound(s, 'fr'), 1);
    expect(pickSound([], 'en'), 0);
    expect(soundName({'language': 'eng', 'title': 'Commentary', 'channels': 6}, 0), 'English · Commentary · 5.1');
    expect(soundName({}, 1), 'Track 2');
  });

  test('says what helps', () {
    expect(webProblem(film('hevc', '', [], convert: false), ''), contains('HEVC'));
    expect(webProblem(film('hevc', '', [], convert: false), ''), contains('Convert videos for browsers'));
    expect(webProblem(null, ''), contains('Android app'));
    expect(webProblem(film('mpeg4', '', [], convert: false), ''), isNot(contains('Chrome')));
  });
}
