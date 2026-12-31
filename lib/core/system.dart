// What only Android can do for the app: keep it running while it saves files, show notifications, open a file in another
// app. Everywhere else these do nothing. The other end is in android/app/src/main/kotlin.
import 'package:flutter/services.dart';

import 'device.dart' show isPhone;

const _channel = MethodChannel('getaload/system');

Future<T?> _ask<T>(String what, [Map<String, Object?>? how]) async {
  if (!isPhone) return null;
  try {
    return await _channel.invokeMethod<T>(what, how);
  } on MissingPluginException {
    return null; // not Android
  }
}

/// Keeps the app running, also when it is closed, and shows this as a notification. [percent]: -1 when it can't be told.
Future<void> keepRunning(String title, String text, int percent) =>
    _ask('work', {'title': title, 'text': text, 'percent': percent});

/// Nothing more to do: the notification goes, and the app may be stopped.
Future<void> rest() => _ask('rest');

/// A notification. A tap on it comes back as [open] (see incoming.dart); the same [id] replaces the one before.
Future<void> notify(String id, String title, String text, {required String open}) =>
    _ask('notify', {'id': id.hashCode & 0x7fffffff, 'title': title, 'text': text, 'open': open});

/// Android asks the person whether the app may show notifications: once, when there is something to show.
Future<void> askToNotify() => _ask('askToNotify');

/// False when no app on this phone opens this kind of file.
Future<bool> openInOtherApp(String path) async => await _ask<bool>('openFile', {'path': path}) ?? false;
