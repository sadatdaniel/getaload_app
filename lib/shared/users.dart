// Settings for the signed-in user (PIN, devices, sign out), server control on this device (an admin key from a
// `getaload admin` code), and, with server control, the household's users.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/device.dart';
import '../core/servers.dart';
import 'ui.dart';

class AccountSettings extends StatefulWidget {
  final Servers servers;
  final Server server;
  final String only; // one Settings page: account or control
  const AccountSettings({super.key, required this.servers, required this.server, required this.only});
  @override
  State<AccountSettings> createState() => _AccountSettingsState();
}

class _AccountSettingsState extends State<AccountSettings> {
  late final Api _api = Api(widget.server);
  late final Api _admin = Api(widget.server.asAdmin); // adding and removing people, other people's PINs
  String _me = ''; // my user id
  List<Map<String, dynamic>> _devices = [], _users = [], _adminDevices = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _api.close();
    _admin.close();
    super.dispose();
  }

  List<Map<String, dynamic>> _list(dynamic v) => (v as List? ?? []).cast<Map<String, dynamic>>();

  Future<void> _load() async {
    try {
      final me = await _api.call('GET', '/v1/me');
      final ds = _list(await _api.call('GET', '/v1/devices'));
      int rank(Map d) => d['current'] == true ? 1 << 40 : d['used'] ?? 0; // this device, then the last used
      ds.sort((a, b) => rank(b).compareTo(rank(a)));
      final admin = widget.server.adminKey.isNotEmpty;
      final us = admin ? _list(await _api.call('GET', '/v1/users')) : <Map<String, dynamic>>[];
      var ads = <Map<String, dynamic>>[];
      if (admin) {
        try {
          ads = _list(await _admin.call('GET', '/v1/admin/devices'));
        } catch (_) {
          // The key was taken away (another device or the command line): offer to forget it here.
          ads = [
            {'name': 'This device (no longer accepted)', 'current': true},
          ];
        }
      }
      if (mounted) {
        setState(() {
          _me = me['id'];
          _devices = ds;
          _users = us;
          _adminDevices = ads;
        });
      }
    } catch (_) {} // an older server, offline, or a key taken away elsewhere: the rows stay as they were
  }

  // Trades a one-time code from `sudo getaload admin` for this device's admin key.
  Future<void> _getControl() async {
    final code = TextEditingController();
    final ok = await confirm(
      context,
      title: 'Server control',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('On the server, run "sudo getaload admin" and enter the code it shows. It works once.'),
          const SizedBox(height: 12),
          TextField(
            controller: code,
            autofocus: true,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Code', hintText: 'XXXX-XXXX'),
          ),
        ],
      ),
      action: 'Get control',
    );
    if (!ok) return;
    try {
      final out = await _api.call('POST', '/v1/admin/claim', {
        'code': code.text.trim(),
        'device': await widget.servers.deviceName(),
      });
      await widget.servers.add(widget.server.copyWith(adminKey: out['token'])); // settings rebuild with the key
      _toast('This device now controls ${widget.server.name}');
    } catch (e) {
      _toast(e.toString());
    }
  }

  // Takes the admin key from a device; for this one, also forgets it here (even if the server already did).
  Future<void> _removeControl(Map<String, dynamic> d) async {
    final mine = d['current'] == true;
    final ok = await confirm(
      context,
      title: mine ? 'Give up server control here?' : 'Take server control from ${deviceTitle(d['name'])}?',
      body: Text(
        mine ? 'Your downloads and files stay. A new code brings control back.' : 'Use this for a lost device.',
      ),
      action: 'Remove',
      danger: true,
    );
    if (!ok) return;
    try {
      await _admin.call('DELETE', '/v1/admin/devices/${Uri.encodeComponent(d['name'])}');
    } catch (e) {
      if (!mine) return _toast(e.toString());
    }
    if (mine) return widget.servers.add(widget.server.copyWith(adminKey: ''));
    await _load();
  }

  void _toast(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _act(Future<void> Function() f, String done) async {
    try {
      await f();
      _toast(done);
      await _load();
    } catch (e) {
      _toast(e.toString());
    }
  }

  Future<void> _changePin() async {
    final r = await _pinDialog(context, 'Change your PIN', current: true);
    if (r == null) return;
    await _act(() => _api.call('PUT', '/v1/users/$_me/pin', {'pin': r.pin, 'current': r.current}), 'PIN changed');
  }

  Future<void> _signOutDevice(Map<String, dynamic> d) async {
    final mine = d['current'] == true;
    if (mine) return signOutHere(context, widget.servers, widget.server);
    final ok = await confirm(
      context,
      title: 'Sign out ${deviceTitle(d['name'])}?',
      body: const Text('That device needs your PIN to come back.'),
      action: 'Sign out',
    );
    if (!ok) return;
    try {
      await _api.call('DELETE', '/v1/devices/${Uri.encodeComponent(d['name'])}');
    } catch (e) {
      return _toast(e.toString());
    }
    await _load();
  }

  Future<void> _addUser() async {
    final name = TextEditingController();
    final r = await _pinDialog(context, 'Add a person', name: name);
    if (r == null) return;
    final who = name.text.trim();
    try {
      await _admin.call('POST', '/v1/users', {'name': who, 'pin': r.pin});
    } catch (e) {
      return _toast(e.toString());
    }
    _load();
    if (mounted) await _invite(who);
  }

  // Stays until it is closed: this is what the new person needs. Not the PIN: that is better told than sent.
  Future<void> _invite(String who) => showPopup(context, '$who can sign in now', (c) {
    final url = widget.server.url;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('In a browser or in the GetALoad app, with the PIN you just chose. Tell them the PIN yourself.'),
          const SizedBox(height: 16),
          const Text('Address'),
          SelectableText(url, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          const Text('Name'),
          SelectableText(who, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: 'GetALoad: open $url and sign in as $who.'));
              if (c.mounted) Navigator.pop(c);
              _toast('Invitation copied');
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy invitation'),
          ),
        ],
      ),
    );
  });

  Future<void> _resetPin(Map<String, dynamic> u) async {
    if (u['id'] == _me) return _changePin(); // your own always needs the current one
    final r = await _pinDialog(context, 'New PIN for ${u['name']}');
    if (r == null) return;
    await _act(() => _admin.call('PUT', '/v1/admin/users/${u['id']}/pin', {'pin': r.pin}), 'PIN changed');
  }

  Future<void> _removeUser(Map<String, dynamic> u) async {
    var files = false;
    final ok = await confirm(
      context,
      title: 'Remove ${u['name']}?',
      body: StatefulBuilder(
        builder: (c, set) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Their downloads stop and their devices are signed out.'),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: files,
              onChanged: (v) => set(() => files = v ?? false),
              title: const Text('Also delete their files'),
            ),
          ],
        ),
      ),
      action: 'Remove',
      danger: true,
    );
    if (!ok) return;
    await _act(() => _admin.call('DELETE', '/v1/users/${u['id']}?deleteFiles=$files'), '${u['name']} removed');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.only == 'account')
          SettingsGroup(
            title: 'Your devices',
            description: 'Signed in to ${widget.server.name} as ${widget.server.user}.',
            children: [
              SettingsRow(title: 'Change PIN', onTap: _changePin),
              for (final d in _devices)
                SettingsRow(
                  title: deviceTitle(d['name']),
                  subtitle: d['current'] == true
                      ? 'This device'
                      : d['used'] == null
                      ? 'Signed in'
                      : 'Last used ${daysAgo(d['used'], DateTime.now())}',
                  trailing: TextButton(
                    onPressed: () => _signOutDevice(d),
                    child: Text('Sign out', style: TextStyle(color: cs.error)),
                  ),
                ),
            ],
          ),
        if (widget.only == 'control' && widget.server.adminKey.isNotEmpty)
          SettingsGroup(
            title: 'People on this server',
            description:
                'Each person signs in on their own phone or browser with their name and PIN, and sees only their own downloads '
                'and files (not even you see them).',
            children: [
              for (final u in _users)
                SettingsRow(
                  title: u['name'],
                  trailing: PopupMenuButton<String>(
                    tooltip: 'More',
                    onSelected: (v) => v == 'pin' ? _resetPin(u) : _removeUser(u),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'pin', child: Text('Reset PIN')),
                      if (u['id'] != _me)
                        PopupMenuItem(
                          value: 'remove',
                          child: Text('Remove', style: TextStyle(color: cs.error)),
                        ),
                    ],
                  ),
                ),
              SettingsRow(title: 'Add a person', subtitle: 'Choose their name and a starting PIN', onTap: _addUser),
            ],
          ),
        if (widget.only == 'control')
          SettingsGroup(
            title: 'Server control',
            description: widget.server.adminKey.isEmpty
                ? 'Adding people, updates and add-ons need server control. Your own downloads, files and Google Drive '
                      'never do.'
                : 'Devices that can add people, update the server and change its features:',
            children: [
              if (widget.server.adminKey.isEmpty)
                SettingsRow(
                  title: 'Get server control',
                  subtitle: 'With a code from "sudo getaload admin" on the server',
                  onTap: _getControl,
                ),
              for (final d in _adminDevices)
                SettingsRow(
                  title: deviceTitle(d['name']),
                  subtitle: d['current'] == true ? 'This device' : null,
                  trailing: TextButton(
                    onPressed: () => _removeControl(d),
                    child: Text('Remove', style: TextStyle(color: cs.error)),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Leaves nothing of the person on this device; the sign-in page takes the place of the whole app.
Future<void> signOutHere(BuildContext context, Servers servers, Server server) async {
  var control = kIsWeb; // a browser is more likely shared than a phone
  final ok = await confirm(
    context,
    title: 'Sign out of ${server.name}?',
    body: StatefulBuilder(
      builder: (c, set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('You can sign in again with your name and PIN.'),
          if (server.adminKey.isNotEmpty)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: control,
              onChanged: (v) => set(() => control = v ?? false),
              title: const Text('Also give up server control'),
              subtitle: const Text('Otherwise the next person here can add people and reset PINs.'),
            ),
        ],
      ),
    ),
    action: 'Sign out',
  );
  if (!ok) return;
  control = control && server.adminKey.isNotEmpty;
  // Tell the server too, but it may be out of reach; signing out here must work all the same.
  Future<void> leave(Api api, String path) async {
    try {
      final ds = (await api.call('GET', path).timeout(const Duration(seconds: 5)) as List).cast<Map<String, dynamic>>();
      final me = ds.firstWhere((d) => d['current'] == true)['name'];
      await api.call('DELETE', '$path/${Uri.encodeComponent(me)}').timeout(const Duration(seconds: 5));
    } catch (_) {
    } finally {
      api.close();
    }
  }

  if (control) await leave(Api(server.asAdmin), '/v1/admin/devices');
  await leave(Api(server), '/v1/devices');
  await servers.signOut(server.url, control: control);
}

/// Asks for a 4-digit PIN (and the current one, or a name). Null when cancelled.
Future<({String pin, String current})?> _pinDialog(
  BuildContext context,
  String title, {
  bool current = false,
  TextEditingController? name,
}) {
  final cur = TextEditingController(), pin = TextEditingController();
  String err = '';
  Widget field(TextEditingController c, String label) => TextField(
    controller: c,
    obscureText: true,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
    decoration: InputDecoration(labelText: label),
  );
  return showDialog(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (name != null)
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
              if (current) field(cur, 'Current PIN'),
              field(pin, 'New PIN (4 digits)'),
              if (err.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(err, style: TextStyle(color: Theme.of(c).colorScheme.error)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (name != null && name.text.trim().isEmpty) return set(() => err = 'Enter a name.');
              if (pin.text.length != 4 || current && cur.text.length != 4) {
                return set(() => err = 'PINs have 4 digits.');
              }
              Navigator.pop(c, (pin: pin.text, current: cur.text));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
