import 'dart:ui';

import 'package:window_manager/window_manager.dart';

import '../services/paths.dart';

const _minSize = Size(420, 420);
const _miniSize = Size(300, 330);

/// The window itself: always on top and mini mode. Does nothing on phones and tablets.
class WindowOps {
  Rect? _normalBounds;

  /// The listener's "always on top" choice, and whether mini mode (which is always on top) is on.
  bool _pinned = false;
  bool _mini = false;

  static Future<void> setUp() async {
    if (!isDesktop) return;
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(640, 780),
      minimumSize: _minSize,
      backgroundColor: Color(0xff07070c),
      title: 'ascii-music',
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: true,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setSize(const Size(640, 780));
      await windowManager.center();
      await windowManager.show();
      await windowManager.focus();
    });
  }

  Future<bool> _apply() async {
    if (!isDesktop) return false;
    await windowManager.setAlwaysOnTop(_pinned || _mini);
    return windowManager.isAlwaysOnTop();
  }

  /// Resolves to whether the window is now on top (mini mode keeps it there regardless).
  Future<bool> setAlwaysOnTop(bool on) {
    _pinned = on;
    return _apply();
  }

  Future<void> setMini(bool on) async {
    if (!isDesktop || on == _mini) return;
    _mini = on;
    if (on) {
      final bounds = await windowManager.getBounds();
      _normalBounds = bounds;
      await windowManager.setMinimumSize(const Size(220, 220));
      await windowManager.setBounds(Rect.fromLTWH(bounds.right - _miniSize.width, bounds.top, _miniSize.width, _miniSize.height));
    } else {
      await windowManager.setMinimumSize(_minSize);
      if (_normalBounds != null) await windowManager.setBounds(_normalBounds!);
    }
    await _apply();
  }
}
