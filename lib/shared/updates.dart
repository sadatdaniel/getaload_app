// Updates when the app opens. The web client is part of the server, so opening it lets the server install a newer
// release and then loads the page again, like WhatsApp Web. On Android a notice offers the new app (Android itself
// asks before anything is installed).
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/device.dart';
import 'about_app.dart';
import '../core/api.dart';
import '../core/app_update.dart';
import '../core/settings.dart';

/// Shown above the pages: covers them while the server updates itself, and offers a new Android app.
class UpdateGate extends StatefulWidget {
  final Server server;
  final Widget child;
  const UpdateGate({super.key, required this.server, required this.child});
  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  static final _asked = <String>{}; // servers asked since the page was opened
  String _to = ''; // the version being installed; empty: show the app
  AppRelease? _app;

  @override
  void initState() {
    super.initState();
    if (kIsWeb && _asked.add(widget.server.url)) _server();
    if (selfUpdate && isPhone) _phone();
  }

  Future<void> _server() async {
    final api = Api(widget.server);
    try {
      final r = await api.call('POST', '/v1/update/now');
      if (r['updating'] != true || !mounted) return;
      setState(() => _to = r['to'] ?? '');
      final before = (await api.call('GET', '/v1/health').catchError((_) => <String, dynamic>{}))['version'];
      // The server downloads the release, restarts, and answers with the new version. If that takes too long or it
      // went back to the old one, the page simply opens.
      for (var i = 0; i < 90 && mounted; i++) {
        await Future.delayed(const Duration(seconds: 2));
        try {
          final now = (await api.call('GET', '/v1/health'))['version'];
          if (now != null && before != null && now != before) {
            await launchUrl(Uri.base, webOnlyWindowName: '_self'); // load the new web client
            return;
          }
        } catch (_) {} // restarting
      }
    } catch (_) {
      // an older server, or signed out: nothing to do here
    } finally {
      api.close();
      if (mounted) setState(() => _to = '');
    }
  }

  // At most once a day, and not again for a version the person has put off.
  Future<void> _phone() async {
    final s = AppSettings.instance, now = DateTime.now();
    if (now.difference(s.appUpdateChecked) < const Duration(hours: 24)) return;
    try {
      final r = await latestRelease();
      s.appUpdateChecked = now;
      if (r != null && isNewer(r.version, appVersion) && appVersion != 'dev' && r.version != s.appUpdateSkipped) {
        if (mounted) setState(() => _app = r);
      }
    } catch (_) {} // offline: next time
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_to.isNotEmpty) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.downloading, size: 48, color: cs.primary),
                const SizedBox(height: 20),
                Text('Updating GetALoad to $_to', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  'This takes about a minute. The page opens by itself.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 20),
                const SizedBox(width: 240, child: LinearProgressIndicator()),
              ],
            ),
          ),
        ),
      );
    }
    final app = _app;
    if (app == null) return widget.child;
    return Column(
      children: [
        Expanded(child: widget.child),
        Material(
          color: cs.primaryContainer,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'GetALoad ${app.version} is available.',
                      style: TextStyle(color: cs.onPrimaryContainer),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      AppSettings.instance.appUpdateSkipped = app.version;
                      setState(() => _app = null);
                    },
                    child: const Text('Later'),
                  ),
                  FilledButton(
                    onPressed: () {
                      setState(() => _app = null);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => Scaffold(
                            appBar: AppBar(title: const Text('Update')),
                            body: const SingleChildScrollView(child: AboutApp()),
                          ),
                        ),
                      );
                    },
                    child: const Text('Update'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
