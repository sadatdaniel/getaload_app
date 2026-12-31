// What stands above a list when it concerns the whole server: it can't be reached, or its disk is nearly full.
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/problem.dart';
import '../state/downloads.dart';
import '../state/files.dart' show parentOf;
import '../state/place.dart';
import 'icons.dart';
import 'middle_text.dart';
import 'ui.dart';

class ServerStrips extends StatelessWidget {
  final Downloads downloads;
  final Place place;
  const ServerStrips({super.key, required this.downloads, required this.place});

  @override
  Widget build(BuildContext context) {
    final at = downloads.heardAt, space = downloads.space;
    return Column(
      children: [
        if (downloads.lost && downloads.list != null)
          _Strip(
            icon: Icons.cloud_off,
            text: [
              "Can't reach your server. Trying again…",
              if (at != null) 'Last update ${TimeOfDay.fromDateTime(at).format(context)}.',
              'Downloads on the server continue without you.',
            ].join(' '),
          )
        else if (space?.low ?? false)
          _Strip(
            icon: Icons.disc_full_outlined,
            text: 'The server is nearly full: ${space!.text}. New downloads wait when there is no room.',
            action: TextButton(
              onPressed: () => showLargest(context, downloads.api, place),
              child: const Text('Largest files'),
            ),
          ),
      ],
    );
  }
}

class _Strip extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;
  const _Strip({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              Icon(icon, color: cs.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(text, style: TextStyle(color: cs.onErrorContainer)),
              ),
              if (action != null)
                TextButtonTheme(
                  data: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: cs.onErrorContainer)),
                  child: action!,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The files that take the most space, wherever they are. A tap shows one in its folder, where it can be deleted.
Future<void> showLargest(BuildContext context, Api api, Place place) {
  final files = api.largest();
  return showPopup(
    context,
    'Largest files',
    (c) => FutureBuilder(
      future: files,
      builder: (_, snap) {
        if (!snap.hasData) {
          final x = snap.error;
          return SizedBox(
            height: 160,
            child: Center(
              child: x == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        // Servers before v0.7 don't know the question.
                        x is ApiError && x.status == 404 ? 'Update your server to see this.' : explain(x).text,
                        textAlign: TextAlign.center,
                      ),
                    ),
            ),
          );
        }
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            for (final e in snap.data!)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: RoundIcon(fileStyle(c, e)),
                title: MiddleText(e.name),
                subtitle: MiddleText(parentOf(e.path) == '/' ? 'Home' : parentOf(e.path).substring(1)),
                trailing: Text(fmtBytes(e.size)),
                onTap: () {
                  Navigator.pop(c);
                  place.find(e.path);
                },
              ),
          ],
        );
      },
    ),
  );
}
