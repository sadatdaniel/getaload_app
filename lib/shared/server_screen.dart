// One server: name, version, Google Drive connection, remove.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/api.dart';
import 'cookies_settings.dart';
import 'discover.dart' show addonsEnabled, p2pNote;
import '../core/net.dart' if (dart.library.js_interop) '../core/net_web.dart';
import '../core/phone_addons.dart';
import '../core/servers.dart';
import 'ui.dart';

class ServerScreen extends StatefulWidget {
  final Servers servers;
  final Server server;
  final String only; // one Settings page: server, network, features, downloads or drive
  const ServerScreen({super.key, required this.servers, required this.server, required this.only});
  @override
  State<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends State<ServerScreen> with Says {
  late final Api _api = Api(widget.server);
  late final Api _admin = Api(widget.server.asAdmin); // server-wide changes take the admin key
  String _version = '';
  Map<String, dynamic>? _drive; // the gdrive provider as /v1/providers reports it
  Map<String, dynamic>? _myDrive; // GET /v1/me/drive: {connected, configured, status, reason}; null on older servers
  String _driveError = '';
  Map<String, dynamic>? _signin; // userCode + verificationUrl while waiting for Google
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _loadPorts();
    _checkUpdate();
    _loadLeftovers();
    _loadAddons();
    _loadSubtitles();
    _loadPlayback();
    _loadLimits();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _api.close();
    _admin.close();
    _addonUrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final h = await _api.call('GET', '/v1/health');
      final ps = (await _api.call('GET', '/v1/providers') as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _version = h['version'] ?? '';
        _drive = ps.where((p) => p['name'] == 'gdrive').firstOrNull;
        _driveError = '';
      });
      try {
        final d = await _api.call('GET', '/v1/me/drive') as Map<String, dynamic>;
        if (mounted) setState(() => _myDrive = d);
      } catch (_) {} // an older server: one Drive for the whole server
      // The server installs a missing tool by itself (e.g. rclone for Drive): look again until it is there.
      if (_drive?['status'] == 'missing-tool' &&
          '${_drive?['reason']}'.contains('installing') &&
          !'${_drive?['reason']}'.contains('failed')) {
        Future.delayed(const Duration(seconds: 5), () => mounted ? _load() : null);
      }
    } catch (e) {
      if (mounted) setState(() => _driveError = e.toString());
    }
  }

  // ---- Google Drive (each user connects their own) ----

  String _driveText(bool admin) {
    final d = _myDrive, status = d?['status'] ?? _drive?['status'];
    if (status == null) return 'Checking…';
    if (status == 'missing-tool') {
      return '${(d?['reason'] ?? _drive?['reason'] ?? '').toString().replaceFirst(RegExp('^i'), 'I')}…';
    }
    if (status == 'disabled') {
      return admin ? 'Off on this server. Connect switches it on.' : 'The owner has switched Google Drive off.';
    }
    if (d != null && d['configured'] != true) {
      return admin
          ? 'Needs the app\'s Google client ID first (Set up).'
          : 'The owner has not set up Google Drive on this server yet.';
    }
    if (d == null) return status == 'ready' ? 'Connected.' : 'Not connected'; // older server: one Drive for all
    return d['connected'] == true
        ? 'Your Drive is connected. Finished downloads can be copied there.'
        : 'Not connected. Connect your own Google account; only your downloads go there.';
  }

  Widget? _driveButton(bool admin) {
    final d = _myDrive, status = d?['status'] ?? _drive?['status'];
    if (status == null || status == 'missing-tool' || (status == 'disabled' && !admin)) return null;
    if (d != null && d['configured'] != true) {
      return admin ? TextButton(onPressed: _setUpDrive, child: const Text('Set up')) : null;
    }
    if (d?['connected'] == true) return TextButton(onPressed: _disconnectDrive, child: const Text('Disconnect'));
    return TextButton(onPressed: _connectDrive, child: const Text('Connect'));
  }

  Future<void> _disconnectDrive() async {
    final ok = await confirm(
      context,
      title: 'Disconnect Google Drive?',
      body: const Text('Copies to your Drive stop. Files already there stay.'),
      action: 'Disconnect',
    );
    if (!ok) return;
    try {
      await _api.call('DELETE', '/v1/me/drive');
    } catch (e) {
      tell(e);
    }
    _load();
  }

  // The owner pastes the app's Google OAuth client (type "TVs and Limited Input devices") once; later releases
  // carry it built in.
  Future<void> _setUpDrive() async {
    final id = TextEditingController(), sec = TextEditingController();
    final ok = await confirm(
      context,
      title: 'Google client for this server',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('From Google Cloud Console, an OAuth client of type "TVs and Limited Input devices".'),
          TextField(
            controller: id,
            decoration: const InputDecoration(labelText: 'Client ID'),
          ),
          TextField(
            controller: sec,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Client secret'),
          ),
        ],
      ),
      action: 'Save',
    );
    if (!ok || id.text.trim().isEmpty) return;
    try {
      await _admin.call('PUT', '/v1/providers/gdrive/settings', {
        'clientId': id.text.trim(),
        'clientSecret': sec.text.trim(),
      });
      tell('Saved. Each person can now connect their own Drive.');
    } catch (e) {
      tell(e);
    }
    _load();
  }

  // Google's device flow: the server asks Google for a code, the user approves it in any browser.
  // Works from the phone because nothing has to redirect back to the server.
  Future<void> _connectDrive() async {
    try {
      final s = widget.server;
      if (_drive?['enabled'] != true && s.admin) {
        await _admin.call('PUT', '/v1/providers/gdrive/enabled', {'enabled': true});
      }
      final si = await _api.call('POST', '/v1/providers/gdrive/signin') as Map<String, dynamic>;
      setState(() => _signin = si);
      await Clipboard.setData(ClipboardData(text: si['userCode']));
      await launchUrl(Uri.parse(si['verificationUrl']), mode: LaunchMode.externalApplication);
      _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
        try {
          final st = await _api.call('GET', '/v1/providers/gdrive/signin');
          if (st['state'] == 'pending') return;
          _poll?.cancel();
          if (!mounted) return;
          setState(() => _signin = null);
          tell(st['state'] == 'done' ? 'Google Drive connected' : 'Sign-in failed: ${st['error'] ?? ''}');
          _load();
        } catch (_) {}
      });
    } catch (e) {
      tell(e);
    }
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: widget.server.name);
    final n = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Name'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (n != null && n.isNotEmpty) await widget.servers.rename(widget.server, n);
  }

  Future<void> _remove() async {
    final ok = await confirm(
      context,
      title: 'Remove ${widget.server.name}?',
      body: const Text('The app forgets this server. Downloads on the server stay. Sign in again to add it back.'),
      action: 'Remove',
      danger: true,
    );
    if (!ok || !mounted) return;
    final nav = Navigator.of(context);
    await widget.servers.remove(widget.server); // the home screen switches to the next server
    nav.popUntil((r) => r.isFirst); // this Settings page belonged to the removed server
  }

  // ---- server software update ----

  Map<String, dynamic>? _update; // {current, latest, available, notes} from GET /v1/update
  bool _updating = false;

  Future<void> _checkUpdate({bool now = false}) async {
    try {
      final c = await _api.call('GET', '/v1/update${now ? '?refresh=true' : ''}') as Map<String, dynamic>;
      if (mounted) setState(() => _update = c);
      if (now && c['available'] != true) tell('The server is up to date (${c['current']})');
      // Asked by a tap and one is there: straight to "Update to ...?", not a second button to find.
      if (now && c['available'] == true && widget.server.admin && mounted) await _applyUpdate();
    } catch (e) {
      if (now) tell(e);
    }
  }

  // The server verifies the signed release, swaps it in and restarts; a version that does not start is rolled
  // back by itself. Here we wait until it answers with the new version.
  Future<void> _setAuto(bool on) async {
    try {
      await _admin.call('PUT', '/v1/update/auto', {'auto': on});
      if (mounted) setState(() => _update = {...?_update, 'auto': on});
    } catch (e) {
      tell(e);
    }
  }

  Future<void> _applyUpdate() async {
    final latest = _update?['latest'] ?? '';
    final notes = (_update?['notes'] ?? '').toString().trim();
    final ok = await confirm(
      context,
      title: 'Update the server to $latest?',
      body: SingleChildScrollView(
        child: Text(
          '${notes.isEmpty ? '' : '$notes\n\n'}'
          'The server restarts once; running downloads pause for a moment and continue by themselves.',
        ),
      ),
      action: 'Update',
    );
    if (!ok) return;
    setState(() => _updating = true);
    try {
      await _admin.call('POST', '/v1/update/apply');
      for (var i = 0; i < 45; i++) {
        await Future.delayed(const Duration(seconds: 2));
        try {
          final h = await _api.call('GET', '/v1/health');
          if (h['version'] == latest) {
            tell('Updated to $latest');
            _load();
            _checkUpdate();
            break;
          }
        } catch (_) {} // restarting
      }
    } catch (e) {
      tell(e);
    }
    if (mounted) setState(() => _updating = false);
  }

  // ---- add-ons ----

  Map<String, dynamic>? _addons;
  final _addonUrl = TextEditingController();

  Future<void> _loadAddons() async {
    try {
      final a = await _api.call('GET', '/v1/addons') as Map<String, dynamic>;
      // Add-ons asked from this phone: the server does not load them, so their manifests come from here.
      for (final x in ((a['addons'] as List?) ?? []).cast<Map<String, dynamic>>().where((x) => x['phone'] == true)) {
        try {
          x['manifest'] = await PhoneAddons.manifest(x['url']);
        } catch (e) {
          x['error'] = e.toString();
        }
      }
      if (!mounted) return;
      setState(() => _addons = a);
      addonsEnabled.value = a['enabled'] == true;
    } catch (_) {} // older server: no add-on support
  }

  bool? _subtitles; // whether people can search for subtitles on this server; null: not known (or an older server)

  Future<void> _loadSubtitles() async {
    try {
      final on = (await _api.call('GET', '/v1/subtitles/settings'))['search'] as bool;
      if (mounted) setState(() => _subtitles = on);
    } catch (_) {}
  }

  bool? _convert; // whether the server converts pictures for browsers; null: not known (or an older server)
  Future<void> _loadPlayback() async {
    try {
      final on = (await _api.call('GET', '/v1/playback'))['convert'] == true;
      if (mounted) setState(() => _convert = on);
    } catch (_) {} // the row stays hidden
  }

  Future<void> _setConvert(bool on) async {
    try {
      await _admin.call('PUT', '/v1/playback', {'convert': on});
    } catch (e) {
      tell(e);
    }
    _loadPlayback();
  }

  Future<void> _setSubtitles(bool on) async {
    try {
      await _admin.call('PUT', '/v1/subtitles/settings', {'search': on});
    } catch (e) {
      tell(e);
    }
    _loadSubtitles();
  }

  Future<void> _setAddons(bool on) async {
    try {
      await _admin.call('PUT', '/v1/addons/enabled', {'enabled': on});
    } catch (e) {
      tell(e); // e.g. this device's token is not admin
    }
    _loadAddons();
  }

  static const _phoneNote =
      'This phone only looks up titles and the list of sources. Playing or downloading a source still happens '
      'on the server: the phone never connects to torrent peers.';

  Future<void> _addAddon(String url) async {
    if (url.trim().isEmpty) return;
    try {
      final a = await _admin.call('POST', '/v1/addons', {'url': url.trim()});
      _addonUrl.clear();
      tell('Added ${a['manifest']?['name'] ?? 'the add-on'}');
    } on ApiError catch (e) {
      // Many add-ons refuse cloud servers; offer to ask them from this phone instead.
      if (e.message.contains('refused this server') && mounted) {
        final ok = await confirm(
          context,
          title: 'This add-on refuses your server',
          body: const Text(
            'Many add-ons block servers in data centres. Ask it from this phone instead?\n\n$_phoneNote',
          ),
          action: 'Ask from this phone',
        );
        if (ok) await _addFromPhone(url.trim());
      } else {
        tell(e);
      }
    }
    _loadAddons();
  }

  Future<void> _addFromPhone(String url) async {
    var base = url.replaceFirst(RegExp(r'^stremio://'), 'https://');
    base = base.replaceFirst(RegExp(r'/manifest\.json$'), '').replaceFirst(RegExp(r'/$'), '');
    try {
      final m = await PhoneAddons.manifest(base); // the phone must reach it, or there is no point
      await _admin.call('POST', '/v1/addons', {'url': base, 'phone': true});
      _addonUrl.clear();
      tell('Added ${m['name']} (asked from this phone)');
    } catch (e) {
      tell('This phone cannot load it either: $e');
    }
  }

  Future<void> _setPhone(String url, bool phone) async {
    try {
      if (phone) await PhoneAddons.manifest(url);
      await _admin.call('PUT', '/v1/addons/phone', {'url': url, 'phone': phone});
    } catch (e) {
      tell(e);
    }
    _loadAddons();
  }

  Future<void> _addonMenu(Map<String, dynamic> a) async {
    final phone = a['phone'] == true;
    final pick = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text((a['manifest']?['name'] ?? a['url']).toString()),
        children: [
          if (a['manifest']?['description'] != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(a['manifest']['description'].toString(), style: const TextStyle(fontSize: 13)),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'phone'),
            child: Text(phone ? 'Let the server ask it' : 'Ask it from this phone (if it blocks the server)'),
          ),
          SimpleDialogOption(onPressed: () => Navigator.pop(c, 'remove'), child: const Text('Remove')),
        ],
      ),
    );
    if (pick == 'phone') await _setPhone(a['url'], !phone);
    if (pick == 'remove') await _removeAddon(a['url']);
  }

  Future<void> _toggleAddon(String url, bool on) async {
    try {
      await _admin.call('PUT', '/v1/addons/state', {'url': url, 'enabled': on});
    } catch (e) {
      tell(e);
    }
    _loadAddons();
  }

  Future<void> _removeAddon(String url) async {
    try {
      await _admin.call('DELETE', '/v1/addons?url=${Uri.encodeQueryComponent(url)}');
    } catch (e) {
      tell(e);
    }
    _loadAddons();
  }

  // ---- storage ----

  Map<String, dynamic>? _leftovers;

  Future<void> _loadLeftovers() async {
    try {
      final l = await _api.call('GET', '/v1/cleanup') as Map<String, dynamic>;
      if (mounted) setState(() => _leftovers = l);
    } catch (_) {
      if (mounted) setState(() => _leftovers = {'files': [], 'bytes': 0}); // older server: nothing to offer
    }
  }

  Future<void> _cleanup() async {
    try {
      final r = await _api.call('POST', '/v1/cleanup') as Map<String, dynamic>;
      tell('Freed ${fmtBytes(r['bytes'] ?? 0)}');
    } catch (e) {
      tell(e);
    }
    _loadLeftovers();
    _loadAddons();
  }

  // ---- speed limits ----

  Map<String, dynamic>? _limits; // bytes per second, 0: none

  Future<void> _loadLimits() async {
    try {
      final l = await _api.call('GET', '/v1/limits') as Map<String, dynamic>;
      if (mounted) setState(() => _limits = l);
    } catch (_) {} // the rows stay hidden
  }

  Widget _limitRow(String key, String title, String what) {
    final now = _limits![key] as num;
    return SettingsRow(
      title: title,
      subtitle: '${now == 0 ? 'No limit' : 'At most ${fmtBytes(now)}/s'}. $what',
      onTap: () async {
        final next = await _askLimit(title, now);
        if (next == null || next == now) return;
        try {
          await _admin.call('PUT', '/v1/limits', {'down': _limits!['down'], 'up': _limits!['up'], key: next});
        } catch (e) {
          tell(e);
        }
        await _loadLimits();
      },
    );
  }

  // Null: cancelled.
  Future<int?> _askLimit(String title, num now) async {
    final c = TextEditingController(text: now == 0 ? '' : '${now / 1e6}'.replaceFirst(RegExp(r'\.0$'), ''));
    int? value() {
      final s = c.text.trim().replaceAll(',', '.');
      final n = s.isEmpty ? 0.0 : double.tryParse(s);
      return n == null || n < 0 || !n.isFinite ? null : (n * 1e6).round();
    }

    var wrong = false;
    return showDialog<int>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) {
          void save() => value() == null ? set(() => wrong = true) : Navigator.pop(d, value());
          return AlertDialog(
            title: Text(title),
            content: TextField(
              controller: c,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                hintText: 'No limit',
                suffixText: 'MB/s',
                helperText: 'Leave it empty for no limit.',
                errorText: wrong ? 'A number, such as 5 or 2.5' : null,
              ),
              onSubmitted: (_) => save(),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
              FilledButton(onPressed: save, child: const Text('Save')),
            ],
          );
        },
      ),
    );
  }

  // ---- ports ----

  Map<String, dynamic>? _ports;
  bool _portsLoaded = false;
  String _probe = '';

  Future<void> _loadPorts() async {
    try {
      final p = await _api.call('GET', '/v1/ports') as Map<String, dynamic>;
      if (mounted) setState(() => _ports = p);
    } catch (_) {
      // older servers have no port check
    } finally {
      if (mounted) setState(() => _portsLoaded = true);
    }
  }

  // The outside view: connect to the torrent port from this device. Only meaningful when this device is not on
  // the server's own network or tunnel (a 127.0.0.1 or LAN address proves nothing about the internet).
  Future<void> _testPort() async {
    final host = Uri.parse(widget.server.url).host;
    final port = _ports?['torrentPort'] as int? ?? 0;
    setState(() => _probe = 'Testing…');
    final ok = await probeTcp(host, port);
    if (!mounted) return;
    final local =
        host == 'localhost' || host.startsWith('127.') || host.startsWith('192.168.') || host.startsWith('10.');
    setState(
      () => _probe = ok
          ? 'Port $port is reachable from this device.'
                '${local ? ' This device is on the same network or tunnel, so it says nothing about the internet.' : ''}'
          : 'Port $port is not reachable from this device. Open TCP and UDP $port in the cloud firewall and on the server.',
    );
  }

  Widget _verdict(String? v) {
    final cs = Theme.of(context).colorScheme;
    final (label, bg, fg) = switch (v) {
      'open' => ('Open', cs.tertiaryContainer, cs.onTertiaryContainer),
      'probably-closed' => ('Probably closed', cs.errorContainer, cs.onErrorContainer),
      'not-running' => ('Not running', cs.surfaceContainerHighest, cs.onSurfaceVariant),
      _ => ('Unknown', cs.surfaceContainerHighest, cs.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(
        label,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.server;
    final admin = s.admin; // add-ons, Drive set-up and updates are server-wide: a device with server control
    final installed = {for (final a in (_addons?['addons'] as List?) ?? []) a['url'] as String};
    final p = _ports;
    final cs = Theme.of(context).colorScheme;
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: cs.onSurfaceVariant);
    final on = widget.only;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (on == 'server')
          SettingsGroup(
            title: 'General',
            children: [
              SettingsRow(title: 'Name', subtitle: s.name, onTap: _rename),
              if (admin && _update?['auto'] != null)
                SettingsRow(
                  title: 'Update automatically',
                  subtitle: 'Installs new versions when the web client opens and nothing is downloading or playing.',
                  trailing: Switch(value: _update!['auto'] == true, onChanged: _setAuto),
                ),
              SettingsRow(
                title: 'Address',
                trailing: SelectableText(s.url, style: mono),
              ),
              if (_version.isNotEmpty)
                SettingsRow(
                  title: 'Software',
                  subtitle: _updating
                      ? 'Updating to ${_update?['latest']}… the server restarts'
                      : _update == null
                      ? 'Version $_version' // this server does not update itself (e.g. Docker: pull the new image)
                      : _update?['available'] == true
                      ? 'Version $_version. Version ${_update!['latest']} is available.'
                      : 'Version $_version. Up to date.',
                  trailing: _updating
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                      : _update?['available'] == true && admin
                      ? TextButton(onPressed: _applyUpdate, child: const Text('Update'))
                      : IconButton(
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Check for updates now',
                          onPressed: () => _checkUpdate(now: true),
                        ),
                ),
              if (s.fp.isNotEmpty)
                SettingsRow(
                  title: 'Certificate',
                  subtitle: 'Pinned SHA-256 fingerprint',
                  below: SelectableText(s.fp, style: mono),
                ),
            ],
          ),
        if (on == 'network' && _limits != null)
          SettingsGroup(
            title: 'Speed limits',
            description:
                'So downloads leave some of the connection to others. Watching and saving to a device keep '
                'their full speed.',
            children: [
              _limitRow('down', 'Downloads', 'Everything the server downloads, together.'),
              _limitRow('up', 'Uploads', 'What torrents send to others.'),
            ],
          ),
        if (on == 'network')
          SettingsGroup(
            title: 'Torrent port',
            description: 'Torrents are faster when other peers can connect to this server.',
            children: [
              if (p == null)
                SettingsRow(
                  title: 'Torrent port',
                  subtitle: _portsLoaded ? 'Update the server to check ports.' : 'Checking…',
                )
              else ...[
                SettingsRow(
                  title: 'Torrent port ${p['torrentPort']}',
                  subtitle: p['hint'],
                  trailing: _verdict(p['verdict']),
                ),
                if (p['torrentRunning'] == true)
                  SettingsRow(title: 'Peers', trailing: Text('${p['peers']} connected, ${p['incoming']} came to us')),
                if (Api.canDownload)
                  SettingsRow(
                    title: 'Test from this device',
                    subtitle: _probe.isEmpty ? 'Connects to the port from this phone, e.g. over mobile data.' : _probe,
                    trailing: OutlinedButton(onPressed: _testPort, child: const Text('Test')),
                  ),
                SettingsRow(
                  title: 'Check again',
                  trailing: IconButton(onPressed: _loadPorts, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
                ),
              ],
            ],
          ),
        if (on == 'features')
          SettingsGroup(
            title: 'Features',
            children: [
              if (admin && _subtitles != null)
                SettingsRow(
                  title: 'Subtitle search',
                  subtitle: 'The server asks Cinemeta and OpenSubtitles when someone searches.',
                  trailing: Switch(value: _subtitles!, onChanged: _setSubtitles),
                ),
              if (admin && _convert != null)
                SettingsRow(
                  title: 'Convert videos for browsers',
                  subtitle:
                      'For video a browser can\'t show, such as HEVC in Firefox. Keeps the server\'s processor busy '
                      'while someone watches; the apps never need it.',
                  trailing: Switch(value: _convert!, onChanged: _setConvert),
                ),
            ],
          ),
        if (on == 'features')
          SettingsGroup(
            title: 'Add-ons (experimental)',
            description: _addons?['enabled'] == true
                ? 'Stremio add-ons add a Discover tab: catalogs, search and sources to watch. You choose which to add '
                      'and are responsible for what they offer. Tap an add-on for more. $p2pNote'
                : null,
            children: [
              SettingsRow(
                title: 'Use add-ons',
                subtitle: 'Shows the Discover tab.',
                trailing: Switch(value: _addons?['enabled'] == true, onChanged: _setAddons),
              ),
              if (_addons?['enabled'] == true)
                for (final a in ((_addons?['addons'] as List?) ?? []).cast<Map<String, dynamic>>())
                  // One compact row: name, version and tags, the switch; tapping it offers the rest.
                  SettingsRow(
                    title: (a['manifest']?['name'] ?? a['url']).toString(),
                    subtitle:
                        a['error'] ??
                        [
                          'v${a['manifest']?['version'] ?? '?'}',
                          if (a['manifest']?['behaviorHints']?['p2p'] == true) 'torrents',
                          if (a['manifest']?['behaviorHints']?['adult'] == true) 'adult',
                          if (a['phone'] == true) 'asked from this phone',
                        ].join(' · '),
                    onTap: () => _addonMenu(a),
                    trailing: Switch(value: a['enabled'] != false, onChanged: (v) => _toggleAddon(a['url'], v)),
                  ),
              if (_addons?['enabled'] == true)
                SettingsRow(
                  title: 'Add an add-on',
                  subtitle: 'Paste its manifest address (https://…/manifest.json or stremio://…).',
                  below: FieldWithButton(
                    field: TextField(
                      controller: _addonUrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(hintText: 'https://example.com/manifest.json'),
                      onSubmitted: (_) => _addAddon(_addonUrl.text),
                    ),
                    button: FilledButton(onPressed: () => _addAddon(_addonUrl.text), child: const Text('Add')),
                  ),
                ),
              if (_addons?['enabled'] == true)
                SettingsRow(
                  title: 'Suggested',
                  subtitle: 'Official Stremio add-ons for titles, subtitles and links to legal streaming services (no sources to watch).',
                  below: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final (name, url) in const [
                        ('Cinemeta (titles)', 'https://v3-cinemeta.strem.io/manifest.json'),
                        ('OpenSubtitles (subtitles)', 'https://opensubtitles-v3.strem.io/manifest.json'),
                        ('WatchHub (where to watch)', 'https://watchhub.strem.io/manifest.json'),
                      ])
                        // Installed ones show a check and can't be added twice (the server keeps the base URL).
                        if (installed.contains(url.replaceFirst(RegExp(r'/manifest\.json$'), '')))
                          ActionChip(
                            avatar: Icon(Icons.check, size: 16, color: cs.primary),
                            label: Text('$name · added'),
                            onPressed: null,
                          )
                        else
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 16),
                            label: Text(name),
                            onPressed: () => _addAddon(url),
                          ),
                    ],
                  ),
                ),
            ],
          ),
        if (on == 'downloads') CookieSettings(key: ValueKey('ck${s.url}'), server: s),
        if (on == 'downloads')
          SettingsGroup(
            title: 'Storage',
            children: [
              SettingsRow(
                title: 'Leftover partial files',
                subtitle: _leftovers == null
                    ? 'Checking…'
                    : _leftovers!['files'].isEmpty
                    ? 'None. Unfinished downloads that were removed leave nothing behind.'
                    : '${_leftovers!['files'].length} files, ${fmtBytes(_leftovers!['bytes'] ?? 0)}, '
                          'from downloads that no longer exist. They cannot be resumed.',
                trailing: (_leftovers?['files'] as List?)?.isNotEmpty == true
                    ? OutlinedButton(onPressed: _cleanup, child: const Text('Clean up'))
                    : null,
              ),
            ],
          ),
        if (on == 'drive')
          SettingsGroup(
            title: 'Cloud storage',
            children: [
              SettingsRow(
                title: 'Google Drive',
                subtitle: _driveError.isNotEmpty ? _driveError : _driveText(admin),
                trailing: _driveButton(admin),
                below: _signin == null
                    ? null
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Enter this code on the Google page (it is copied):'),
                          const SizedBox(height: 6),
                          SelectableText(_signin!['userCode'] ?? '', style: Theme.of(context).textTheme.headlineSmall),
                          const SizedBox(height: 4),
                          Text('Waiting for approval…', style: TextStyle(color: cs.onSurfaceVariant)),
                        ],
                      ),
              ),
            ],
          ),
        if (on == 'server' && !kIsWeb)
          SettingsGroup(
            children: [
              SettingsRow(
                title: 'Remove this server from the app',
                subtitle: 'Downloads on the server stay. Sign in again to add it back.',
                danger: true,
                onTap: _remove,
              ),
            ],
          ),
      ],
    );
  }
}
