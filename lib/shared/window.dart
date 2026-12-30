// How much space there is. It describes the window, not the device: a phone held sideways, half a laptop screen.
import 'package:flutter/widgets.dart';

class WindowSize {
  final double width, height;
  const WindowSize(this.width, this.height);
  factory WindowSize.of(BuildContext context) {
    final s = MediaQuery.sizeOf(context);
    return WindowSize(s.width, s.height);
  }

  /// Phones and small windows: one thing at a time.
  bool get compact => width < 600;

  /// Room for two things side by side.
  bool get expanded => width >= 840;

  /// Phones held sideways: no room for bars above and below.
  bool get low => height < 480;
}
