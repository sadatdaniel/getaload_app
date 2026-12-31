import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:getaload/shared/subtitles.dart';

void main() {
  test('reads SubRip, WebVTT and ASS', () {
    final srt = parseSubtitles(
      '1\r\n00:00:01,500 --> 00:00:03,000\r\n<i>Hello</i>\r\nthere\r\n\r\n2\r\n00:01:00,000 --> 00:01:02,000\r\nA &amp; B\r\n',
    );
    expect(srt.map((c) => c.text), ['Hello\nthere', 'A & B']);
    expect(srt.first.start, const Duration(milliseconds: 1500));
    expect(cueText(srt, const Duration(seconds: 2)), 'Hello\nthere');
    expect(cueText(srt, const Duration(seconds: 3)), '');

    final vtt = parseSubtitles('WEBVTT\n\nNOTE x\n\nid\n00:01.000 --> 00:02.000 line:0\nHi\n');
    expect((vtt.single.text, vtt.single.start), ('Hi', const Duration(seconds: 1)));

    final ass = parseSubtitles(
      '[Events]\nFormat: Layer, Start, End, ...\nDialogue: 0,0:00:01.50,0:00:02.00,Default,,0,0,0,,{\\an8}One, two\\Nthree\n',
    );
    expect((ass.single.text, ass.single.start), ('One, two\nthree', const Duration(milliseconds: 1500)));
    expect(parseSubtitles('not a subtitle'), isEmpty);
  });

  test('reads UTF-8, UTF-16 and Latin-1', () {
    expect(decodeSubtitle(Uint8List.fromList([0xC3, 0xA9])), 'é');
    expect(decodeSubtitle(Uint8List.fromList([0xFF, 0xFE, 0xE9, 0])), 'é');
    expect(decodeSubtitle(Uint8List.fromList([0xE9])), 'é');
  });

  test('a subtitle belongs to the video it is named after', () {
    expect(subtitleTag('Film.en.srt', 'Film.mkv'), 'en');
    expect(subtitleTag('film.srt', 'Film.mkv'), '');
    expect(subtitleTag('Film 2.srt', 'Film.mkv'), isNull);
    expect(subtitleTag('Show.S01E10.srt', 'Show.S01E1.mkv'), isNull);
  });

  test('the language in a name, also when there are several of one', () {
    expect(
      [
        for (final n in ['en', 'en.2', 'pt-br.3', 'forced.en', 'English', '2', '', 'My film']) languageOf(n),
      ],
      ['en', 'en', 'pt-br', 'en', 'English', '', '', ''],
    );
  });

  test('one code per language', () {
    for (final c in ['eng', 'EN', 'English']) {
      expect(langCode(c), 'en');
    }
    expect([langName('ger'), langName('pob'), langName('zz')], ['German', 'Portuguese (Brazil)', null]);
  });
}
