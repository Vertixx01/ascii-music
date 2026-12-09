import 'package:flutter/foundation.dart';

import '../keys.dart';

/// A panel that opens over the player. Widgets listen to it to rebuild.
abstract class PanelModel extends ChangeNotifier implements Panel {
  bool _open = false;

  @override
  bool get isOpen => _open;

  void open() {
    _open = true;
    onOpen();
    notifyListeners();
  }

  /// Called each time the panel opens.
  @protected
  void onOpen() {}

  @override
  void close() {
    if (!_open) return;
    _open = false;
    onClose();
    notifyListeners();
  }

  @protected
  void onClose() {}

  void toggle([bool? show]) => (show ?? !_open) ? open() : close();

  /// Redraws the panel if it is open.
  void refresh() {
    if (_open) notifyListeners();
  }
}
