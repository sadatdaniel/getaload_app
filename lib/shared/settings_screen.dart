// Settings, GNOME style: topics in groups by whom they concern (this device, you, the server), each with its own page.
// Wide windows show the topics in a sidebar and the chosen page beside it; small ones show the list and open a page.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/servers.dart';
import '../core/settings.dart';
import '../state/place.dart';
import 'about_app.dart';
import 'server_screen.dart';
import 'ui.dart';
import 'users.dart';
import 'window.dart';

typedef Topic = ({String id, String title, String sub, IconData icon, String group, Widget Function(Server) page});

/// Whether this server lets people connect a Google Drive. Asked once; until it answers, the topic is shown.
final driveOffered = ValueNotifier<bool>(true);

List<Topic> settingsTopics(Servers servers, Server server) {
  Widget local(Widget Function() f) =>
      ListenableBuilder(listenable: AppSettings.instance, builder: (context, _) => f()); // this device's choices
  Widget srv(Server s, String only) => ServerScreen(servers: servers, server: s, only: only);
  Widget acc(Server s, String only) => AccountSettings(servers: servers, server: s, only: only);
  Widget both(Widget a, Widget b) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, b]);
  Topic topic(String group, String id, String title, String sub, IconData icon, Widget Function(Server) page) =>
      (id: id, title: title, sub: sub, icon: icon, group: group, page: page);
  const device = 'This device', you = 'You', srvGroup = 'Server';
  return [
    topic(
      device,
      'appearance',
      'Appearance',
      'Light or dark, files as grid or list',
      Icons.palette_outlined,
      (_) => local(_appearance),
    ),
    topic(
      device,
      'player',
      'Player',
      'Seek step, subtitles, playing the next file',
      Icons.play_circle_outline,
      (_) => local(_player),
    ),
    if (server.user.isNotEmpty)
      topic(
        you,
        'devices',
        'PIN and devices',
        'Where you are signed in, and your PIN',
        Icons.devices_outlined,
        (s) => acc(s, 'account'),
      ),
    topic(
      you,
      'adding',
      'Adding downloads',
      'What to ask when adding, site sign-ins, leftover files',
      Icons.download_outlined,
      (s) => both(local(_adding), srv(s, 'downloads')),
    ),
    if (driveOffered.value || server.admin)
      topic(
        you,
        'drive',
        'Google Drive',
        'Your own Drive, for copies of your downloads',
        Icons.add_to_drive,
        (s) => srv(s, 'drive'),
      ),
    // Without server control one page is enough: what it is, and how to get control.
    if (!server.admin)
      topic(
        srvGroup,
        'server',
        'Server',
        'Version, address, and getting control of it',
        Icons.dns_outlined,
        (s) => s.user.isEmpty ? srv(s, 'server') : both(srv(s, 'server'), acc(s, 'control')),
      )
    else ...[
      topic(
        srvGroup,
        'server',
        'General',
        'Name, address, version and updates',
        Icons.dns_outlined,
        (s) => srv(s, 'server'),
      ),
      if (server.user.isNotEmpty)
        topic(
          srvGroup,
          'people',
          'People',
          'Who can sign in, and which devices control the server',
          Icons.people_outline,
          (s) => acc(s, 'control'),
        ),
      topic(
        srvGroup,
        'network',
        'Network',
        'Whether peers can reach the torrent port',
        Icons.lan_outlined,
        (s) => srv(s, 'network'),
      ),
      topic(
        srvGroup,
        'features',
        'Features',
        'Subtitle search, converting videos, add-ons',
        Icons.extension_outlined,
        (s) => srv(s, 'features'),
      ),
    ],
    topic('About', 'about', 'About this app', 'Version and app updates', Icons.info_outline, (_) => const AboutApp()),
  ];
}

/// One topic's contents, always for the server as saved now: a page sees a new sign-in or admin key without being
/// opened again.
class _TopicBody extends StatelessWidget {
  final Servers servers;
  final Server server;
  final String topic;
  const _TopicBody({required this.servers, required this.server, required this.topic});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: servers,
    builder: (context, _) {
      final s = servers.list.where((x) => x.url == server.url).firstOrNull ?? server;
      final topics = settingsTopics(servers, s);
      final t = topics.where((t) => t.id == topic).firstOrNull ?? topics.first;
      return KeyedSubtree(key: ValueKey('${t.id}${s.token.hashCode}${s.adminKey.hashCode}'), child: t.page(s));
    },
  );
}

/// A topic as a page of its own, with a way back to the list (small windows).
class SettingsPage extends StatelessWidget {
  final Servers servers;
  final Server server;
  final String topic;
  const SettingsPage({super.key, required this.servers, required this.server, required this.topic});

  @override
  Widget build(BuildContext context) {
    final topics = settingsTopics(servers, server);
    return Scaffold(
      appBar: AppBar(title: Text((topics.where((t) => t.id == topic).firstOrNull ?? topics.first).title)),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 32),
          children: [_TopicBody(servers: servers, server: server, topic: topic)],
        ),
      ),
    );
  }
}

class SettingsView extends StatefulWidget {
  final Servers servers;
  final Server server;
  final Place place;
  const SettingsView({super.key, required this.servers, required this.server, required this.place});
  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  @override
  void initState() {
    super.initState();
    _askDrive();
  }

  Future<void> _askDrive() async {
    final api = Api(widget.server);
    try {
      final d = await api.call('GET', '/v1/me/drive');
      driveOffered.value = d['status'] != 'disabled' && d['configured'] == true;
    } catch (_) {
      driveOffered.value = true; // an older server, or no answer: its page says what is wrong
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([driveOffered, widget.place]),
    builder: (context, _) {
      final topics = settingsTopics(widget.servers, widget.server);
      void open(Topic t) => widget.place.go(['settings', t.id]);
      if (!WindowSize.of(context).expanded) {
        return ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 32),
          children: [
            for (final g in {for (final t in topics) t.group})
              SettingsGroup(
                title: g,
                children: [
                  for (final t in topics.where((t) => t.group == g))
                    SettingsRow(title: t.title, subtitle: t.sub, onTap: () => open(t)),
                ],
              ),
          ],
        );
      }
      final id = widget.place.inside('settings').firstOrNull;
      final shown = topics.where((t) => t.id == id).firstOrNull ?? topics.first;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 260, child: _sidebar(topics, shown, open)),
          const VerticalDivider(width: 1),
          Expanded(
            child: ListView(
              key: PageStorageKey(shown.id),
              padding: const EdgeInsets.only(top: 16, bottom: 32),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [_TopicBody(servers: widget.servers, server: widget.server, topic: shown.id)],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );

  // GNOME-like sidebar: icon and title per topic, the chosen one highlighted, under the name of its group.
  Widget _sidebar(List<Topic> topics, Topic shown, void Function(Topic) open) {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surfaceContainerLow,
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          for (final (i, t) in topics.indexed) ...[
            if (i == 0 || topics[i - 1].group != t.group)
              Padding(
                padding: EdgeInsets.fromLTRB(12, i == 0 ? 8 : 16, 12, 4),
                child: Text(
                  t.group,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Semantics(
                container: true,
                link: true,
                linkUrl: Place.address(['settings', t.id]),
                selected: t.id == shown.id,
                child: Material(
                  color: t.id == shown.id ? cs.secondaryContainer : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => open(t),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Icon(t.icon, size: 20, color: cs.onSurfaceVariant),
                          const SizedBox(width: 12),
                          Expanded(child: Text(t.title, overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Widget _slider(double v, double min, double max, int div, ValueChanged<double> f) => SizedBox(
  width: 220,
  child: Slider(value: v.clamp(min, max), min: min, max: max, divisions: div, onChanged: f),
);

Widget _appearance() {
  final s = AppSettings.instance;
  return SettingsGroup(
    title: 'Appearance',
    children: [
      SettingsRow(
        title: 'Style',
        trailing: Choice<String>(
          options: const [('light', 'Light'), ('dark', 'Dark'), ('system', 'System')],
          value: s.theme,
          onChanged: (v) => s.theme = v,
        ),
      ),
      SettingsRow(
        title: 'Show files as',
        trailing: Choice<bool>(
          options: const [(true, 'Grid'), (false, 'List')],
          value: s.filesGrid,
          onChanged: (v) => s.filesGrid = v,
        ),
      ),
    ],
  );
}

Widget _player() {
  final s = AppSettings.instance;
  return SettingsGroup(
    title: 'Player',
    description: 'Settings for this device.',
    children: [
      // The browser's own player has no buffer or decoder options; those are mpv's.
      if (!kIsWeb) ...[
        SettingsRow(
          title: 'Buffer',
          subtitle: '${s.bufferMiB} MiB of memory for reading ahead',
          trailing: _slider(s.bufferMiB.toDouble(), 16, 512, 31, (v) => s.bufferMiB = v.round()),
        ),
        SettingsRow(
          title: 'Read ahead',
          subtitle: '${s.readaheadSecs} seconds',
          trailing: _slider(s.readaheadSecs.toDouble(), 10, 300, 29, (v) => s.readaheadSecs = v.round()),
        ),
      ],
      SettingsRow(
        title: 'Seek step',
        trailing: Choice<int>(
          options: const [(5, '5 s'), (10, '10 s'), (15, '15 s'), (30, '30 s')],
          value: s.seekStep,
          onChanged: (v) => s.seekStep = v,
        ),
      ),
      if (!kIsWeb)
        SettingsRow(
          title: 'Decoder',
          subtitle:
              'Hardware saves battery. Compatible also uses the hardware but works around a green, black '
              'or broken picture on some phones. Software plays everything, using more battery.',
          trailing: Choice<String>(
            options: const [('auto-safe', 'Hardware'), ('auto-copy', 'Compatible'), ('no', 'Software')],
            value: s.hwdec,
            onChanged: (v) => s.hwdec = v,
          ),
        ),
      SettingsRow(
        title: 'Subtitle size',
        subtitle: '${(s.subtitleScale * 100).round()}%',
        trailing: _slider(s.subtitleScale, 0.5, 3, 25, (v) => s.subtitleScale = v),
      ),
      SettingsRow(
        title: 'Play the next file in the folder',
        subtitle: 'When a video ends, continue with the next one.',
        trailing: Switch(value: s.autoplayNext, onChanged: (v) => s.autoplayNext = v),
      ),
    ],
  );
}

Widget _adding() {
  final s = AppSettings.instance;
  return SettingsGroup(
    title: 'Adding downloads',
    children: [
      SettingsRow(
        title: 'Ask for video options',
        subtitle: 'Video or audio, quality, format and subtitles when a video page is added.',
        trailing: Switch(value: s.videoAsk, onChanged: (v) => s.videoAsk = v),
      ),
      SettingsRow(
        title: 'Ask for torrent options',
        subtitle: 'Stream, unpack and Drive options when torrents are added.',
        trailing: Switch(value: s.torrentAsk, onChanged: (v) => s.torrentAsk = v),
      ),
    ],
  );
}
