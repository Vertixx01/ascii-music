import 'dart:async';

import 'package:flutter/foundation.dart';

/// How far a playlist download has got.
class DownloadProgress {
  DownloadProgress(this.name, this.total);
  final String name;
  final int total;
  int done = 0;
  int failed = 0;

  /// The track that finished last.
  String last = '';

  /// The listener asked to stop: no new tracks start.
  bool stopping = false;
  bool finished = false;

  double get fraction => total == 0 ? 1 : done / total;
}

/// Manages active playlist download state independently of the main controller so progress
/// updates only rebuild the download bar rather than the entire screen.
class DownloadTracker extends ChangeNotifier {
  DownloadProgress? current;
  Timer? _hideTimer;

  bool get active => current != null && !current!.finished;

  DownloadProgress? start(String name, int total) {
    if (active) return null;
    _hideTimer?.cancel();
    current = DownloadProgress(name, total);
    notifyListeners();
    return current;
  }

  void step(String title, {required bool ok}) {
    final d = current;
    if (d == null) return;
    d.done++;
    if (!ok) d.failed++;
    d.last = title;
    notifyListeners();
  }

  void finish() {
    final d = current;
    if (d == null) return;
    d.finished = true;
    notifyListeners();
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 8), dismiss);
  }

  void dismiss() {
    final d = current;
    if (d == null) return;
    if (!d.finished) {
      d.stopping = true;
      notifyListeners();
      return;
    }
    _hideTimer?.cancel();
    current = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }
}
