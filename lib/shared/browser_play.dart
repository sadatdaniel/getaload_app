// How a browser gets a video. Browsers play few formats and no Dolby or DTS sound, so the server says what is inside
// (/v1/fs/video) and repackages what the browser can't take as it is (/v1/play). The apps play everything with mpv.
import 'subtitles.dart' show langCode, langName;

class WebSource {
  /// file: the original; copy: repackaged, picture untouched; convert: the picture too (expensive for the server).
  final String kind;

  /// The stream's MIME type with codecs, for MediaSource.
  final String type;
  const WebSource(this.kind, [this.type = '']);
}

List<Map<String, dynamic>> soundsOf(Map info) => (info['audio'] as List? ?? []).cast<Map<String, dynamic>>();

/// The sound track to start with: the first preferred language there is, else the file's default, else the first.
int pickSound(List<Map<String, dynamic>> sounds, String preferred) {
  for (final want in preferred.split(',').map((s) => langCode(s.trim())).where((s) => s.isNotEmpty)) {
    final i = sounds.indexWhere((s) => langCode(s['language'] ?? '') == want);
    if (i >= 0) return i;
  }
  final d = sounds.indexWhere((s) => s['default'] == true);
  return d < 0 ? 0 : d;
}

/// The ways to play this video, cheapest first; the player takes the next one when the browser gives up. [can] asks the
/// browser about a type, but it can be wrong (Firefox says yes to HEVC and then fails), so [undecodable] holds the
/// codecs that already failed here.
List<WebSource> webSources(Map info, int sound, bool Function(String type) can, Set<String> undecodable) {
  final v = info['video'] as Map?, sounds = soundsOf(info);
  if (v == null) return const [WebSource('file')]; // music
  final codec = v['codec'] as String? ?? '', mime = v['mime'] as String? ?? '';
  final s = sound < sounds.length ? sounds[sound] : null;
  final container = info['container'];
  // What the server makes of the sound track: kept when browsers know it, else AAC (always, from odd containers).
  final keep = container != 'other' && s?['copy'] == true;
  final audio = s == null ? '' : (keep && s['codec'] != 'aac' ? ',${s['codec']}' : ',mp4a.40.2');
  final show = mime.isNotEmpty && !undecodable.contains(codec) && can('video/mp4; codecs="$mime"');
  // Browsers play the first track of a file and offer no choice.
  final heard = s == null || sound == 0 && const {'aac', 'opus', 'flac', 'mp3', 'vorbis'}.contains(s['codec']);
  return [
    if (container != 'other' && heard && (show || codec == 'vp8')) const WebSource('file'),
    if (show) WebSource('copy', 'video/mp4; codecs="$mime$audio"'),
    if (info['convert'] == true) WebSource('convert', 'video/mp4; codecs="avc1.640028$audio"'),
  ];
}

const _names = {
  'hevc': 'HEVC (H.265)',
  'h264': 'H.264',
  'mpeg4': 'MPEG-4 (DivX, Xvid)',
  'mpeg2video': 'MPEG-2',
  'av1': 'AV1',
};

/// Why nothing worked, and what helps.
String webProblem(Map? info, String reason) {
  final codec = (info?['video'] as Map?)?['codec'] as String?;
  if (codec == null || info?['convert'] == true) {
    return "This browser can't play this file${reason.isEmpty ? '' : ': $reason'}. Try another browser or the Android app.";
  }
  final name = _names[codec] ?? codec.toUpperCase();
  const convert = "the server's owner can switch on “Convert videos for browsers” in Settings, Server.";
  return codec == 'hevc'
      ? "This browser can't show $name video. Chrome often can, the Android app does, or $convert"
      : "Browsers can't show $name video. The Android app does, or $convert";
}

/// "English · Commentary · 5.1"
String soundName(Map<String, dynamic> s, int i) {
  final n = s['channels'] as int? ?? 0;
  final parts = [
    if ((s['language'] ?? '') != '' && s['language'] != 'und') langName(s['language']) ?? s['language'],
    if ((s['title'] ?? '') != '') s['title'],
    if (n > 2)
      n == 6
          ? '5.1'
          : n == 8
          ? '7.1'
          : '$n channels',
  ];
  return parts.isEmpty ? 'Track ${i + 1}' : parts.join(' · ');
}
