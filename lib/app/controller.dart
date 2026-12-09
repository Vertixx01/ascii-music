import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../art/ascii_view.dart';
import '../audio/player.dart';
import '../core/lyrics.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../services/dialogs.dart' as dialogs;
import '../services/files.dart' as files;
import '../services/online.dart' as online;
import '../services/paths.dart';
import '../services/recorder.dart';
import '../services/tools.dart' as tools;
import '../services/updater.dart' as updater;
import '../ui/keys.dart';
import '../ui/panels/about.dart';
import '../ui/panels/equalizer.dart';
import '../ui/panels/help.dart';
import '../ui/panels/library.dart';
import '../ui/panels/menu.dart';
import '../ui/panels/online.dart';
import '../ui/panels/playlists.dart';
import '../ui/panels/tour.dart';
import '../ui/widgets.dart' show clockTime;
import 'window.dart';

const _sleeps = <Object>['off', 15, 30, 45, 60, 'track'];
const _sleepFadeSeconds = 10.0;
const _skipFade = 0.3;

/// Queue thumbnails are tiny on purpose: shown at twice their size, they stay blocky like the art.
const _thumbPx = 18;

String onOff(bool on) => on ? 'on' : 'off';

/// The player: queue, playback, views and every action a key, button or menu can take.
class AppController extends ChangeNotifier {
  AppController(this.store, this.player, this.initialPaths) : settings = store.loadSettings();

  final Store store;
  final Player player;
  final List<String> initialPaths;
  final Settings settings;
  final view = AsciiView();
  final recorder = Recorder();
  final window = WindowOps();

  /// The art's repaint boundary, for saving it as a picture and recording it.
  final artKey = GlobalKey();

  final queue = <QueueItem>[];
  int current = -1;
  QueueItem? currentItem;
  int selected = 0;
  String filter = '';
  Lyrics lyrics = noLyrics;
  int _loadToken = 0;
  bool mini = false;
  bool ambient = false;
  bool cinema = false;
  bool lyricsOpen = false;
  bool queueOpen = false;
  bool pinned = false;
  bool dragOver = false;

  /// The bar shows itself in ambient and cinema views while the pointer moves.
  bool peek = false;
  Timer? _peekTimer;

  /// Cover thumbnails for the queue, keyed by file path.
  final thumbs = <String, ui.Image>{};

  /// Shuffle bookkeeping: what has been played this round, and the path back.
  final _played = <QueueItem>{};
  final _history = <QueueItem>[];

  // What the screen says about the current track.
  String trackTitle = '';
  String artistLine = '';
  bool showEmpty = true;

  String toastText = '';
  Timer? _toastTimer;

  Folders folders = const Folders(music: '', download: '');
  Tools? tools_;

  /// How an install of yt-dlp and ffmpeg is going, or why it failed; '' when there is nothing to say.
  String installNote = '';
  UpdateState update = const UpdateState();

  Object sleepMode = 'off';
  DateTime? _sleepAt;
  String sleepText = '';
  bool _crossfading = false;
  int _resetArmed = 0;
  Timer? _resetTimer;
  Timer? _tick;
  Timer? _persistTimer;

  final queueSearch = TextEditingController();
  final queueSearchFocus = FocusNode();
  final rootFocus = FocusNode();
  final queueKeys = <QueueItem, GlobalKey>{};
  final queueScroll = ScrollController();

  late final Menu menu;
  late final Menu settingsMenu;
  late final HelpPanel help;
  late final Tour tour;
  late final About about;
  late final OnlinePanel onlinePanel;
  late final Equalizer equalizer;
  late final Playlists playlists;
  late final Library library;
  late final List<Panel> panels;

  // ---------- helpers ----------

  void toast(String message) {
    toastText = message;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 1800), () {
      toastText = '';
      notifyListeners();
    });
    notifyListeners();
  }

  void changed() => notifyListeners();

  String folderName(String folder) => folder.isNotEmpty ? (baseName(folder).isNotEmpty ? baseName(folder) : folder) : 'not set';

  bool get toolsReady => tools_?.ytDlp == true && tools_?.ffmpeg == true;

  String found(bool ok) => ok ? 'found' : (installNote.isNotEmpty ? 'installing…' : 'not found');

  // ---------- settings ----------

  /// Pushes the current settings into the view, player, window and buttons, then saves them.
  void applySettings() {
    view.setVisual(settings.visual);
    view.setTheme(settings.theme);
    view.setFontSize(settings.fontPx);
    view.setIntensity(settings.intensity);
    applyGlow();
    player.rate = settings.rate;
    player.setEq(settings.eqGains);
    // A recording needs the solid background: the glass look's backdrop is not part of the art.
    view.setTransparent(settings.look == 'hazy' && !recorder.active);
    // The window answers with its real state, so the marker can't drift from it.
    unawaited(window.setAlwaysOnTop(settings.alwaysOnTop).then((onTop) {
      if (pinned != onTop) {
        pinned = onTop;
        notifyListeners();
      }
    }));
    store.saveSettings(settings);
    menu.refresh();
    settingsMenu.refresh();
    equalizer.refresh();
    notifyListeners();
  }

  void toggleShuffle() {
    settings.shuffle = !settings.shuffle;
    _played.clear();
    _history.clear();
    applySettings();
    toast('shuffle ${onOff(settings.shuffle)}');
  }

  void cycleRepeat([int dir = 1]) {
    settings.repeat = step(repeats, settings.repeat, dir);
    applySettings();
    toast('repeat ${settings.repeat}');
  }

  void cycleVisual([int dir = 1]) {
    settings.visual = step(visuals, settings.visual, dir);
    applySettings();
    toast('visual ${settings.visual}');
  }

  void cycleLook([int dir = 1]) {
    settings.look = step(looks, settings.look, dir);
    applySettings();
    toast('window style ${settings.look}');
  }

  void cycleTheme([int dir = 1]) {
    settings.theme = step(themes.keys.toList(), settings.theme, dir);
    applySettings();
    toast('theme ${settings.theme}');
  }

  void changeFont(int delta) {
    settings.fontPx = (settings.fontPx + delta).clamp(fontMin, fontMax);
    applySettings();
    toast('glyph size ${settings.fontPx}px');
  }

  void toggleInfo() {
    settings.showInfo = !settings.showInfo;
    applySettings();
  }

  void togglePin() {
    settings.alwaysOnTop = !settings.alwaysOnTop;
    applySettings();
    toast('always on top ${onOff(settings.alwaysOnTop)}');
  }

  void toggleMini() {
    mini = !mini;
    if (mini) {
      if (cinema) toggleCinema();
      toggleQueue(false);
      toggleLyrics(false);
      if (ambient) toggleAmbient();
      closePanels();
    }
    // Mini mode is always on top; re-read the window's state once it has switched.
    unawaited(window.setMini(mini).then((_) => applySettings()));
    if (mini) toast('mini mode, press i to exit');
    notifyListeners();
  }

  /// The colour wash is on in ambient mode and behind the lyrics, otherwise it follows the setting.
  void applyGlow() {
    // The hazy look and cinema view have the blurred cover behind the art already.
    view.setGlow(cinema || settings.look == 'hazy' ? 0 : (ambient ? 1 : (lyricsOpen ? 0.8 : (settings.glow ? 0.55 : 0))));
  }

  void toggleGlow() {
    settings.glow = !settings.glow;
    applySettings();
    toast('background glow ${onOff(settings.glow)}');
  }

  void cycleIntensity([int dir = 1]) {
    settings.intensity = step(intensities.keys.toList(), settings.intensity, dir);
    applySettings();
    toast('effects ${settings.intensity}');
  }

  /// Ambient mode: nothing but the art, edge to edge, over a wash of its own colours.
  void toggleAmbient() {
    ambient = !ambient;
    if (ambient) {
      if (cinema) toggleCinema();
      if (mini) toggleMini();
      toggleQueue(false);
      closePanels();
      toast('ambient mode, press b to exit');
    }
    applyGlow();
    notifyListeners();
  }

  /// In ambient mode and cinema view the bar stays out of the way until the pointer moves.
  void pointerMoved() {
    if (!ambient && !cinema) return;
    _peekTimer?.cancel();
    _peekTimer = Timer(const Duration(milliseconds: 2200), () {
      peek = false;
      notifyListeners();
    });
    if (!peek) {
      peek = true;
      notifyListeners();
    }
  }

  // ---------- lyrics ----------

  void _setLyrics(Lyrics next) {
    lyrics = next;
    lyricsVersion++;
    notifyListeners();
  }

  /// Bumped whenever the lyrics are replaced, so the lyrics view rebuilds its lines.
  int lyricsVersion = 0;

  String get lyricsMissing => currentItem == null
      ? 'Nothing is playing.'
      : settings.onlineLyrics
          ? 'No lyrics found for this track.'
          : 'No lyrics for this track. Put a .lrc or .ttml file with the same name next to it, or turn on "find online" in the menu.';

  String get lyricsKindLabel => switch (lyrics.kind) {
        LyricKind.word => 'word-synced',
        LyricKind.line => 'line-synced',
        LyricKind.static => 'not synced',
        LyricKind.none => '',
      };

  /// Cinema view: the cover as a framed square on the left, large lyrics on the right, over the cover's colours.
  void toggleCinema() {
    cinema = !cinema;
    if (cinema) {
      if (mini) toggleMini();
      if (ambient) toggleAmbient();
      toggleQueue(false);
      closePanels();
    }
    toggleLyrics(cinema);
    applyGlow();
    if (cinema) toast('cinema view, press k to exit');
    notifyListeners();
  }

  void toggleLyrics([bool? show]) {
    final next = show ?? !lyricsOpen;
    // Cinema view always shows the lyrics.
    if (next == lyricsOpen || (cinema && !next)) return;
    lyricsOpen = next;
    if (next) toggleQueue(false);
    applyGlow();
    notifyListeners();
  }

  void changeOffset(int dir) {
    settings.lyricOffset = ((settings.lyricOffset + dir * 0.1) * 10).round().clamp(-100, 100) / 10;
    applySettings();
  }

  void clearLyricsCache() => unawaited(files.clearLyricsCache().then((_) => toast('online lyrics cache cleared')));

  void toggleOnlineLyrics() {
    settings.onlineLyrics = !settings.onlineLyrics;
    applySettings();
    toast('online lyrics ${onOff(settings.onlineLyrics)}');
    if (settings.onlineLyrics && currentItem != null && lyrics.kind == LyricKind.none) _lookUpLyrics(currentItem!, _loadToken);
  }

  // ---------- queue ----------

  bool matches(QueueItem item) =>
      filter.isEmpty || '${item.title} ${item.artist} ${baseName(item.path)}'.toLowerCase().contains(filter);

  GlobalKey queueKey(QueueItem item) => queueKeys.putIfAbsent(item, GlobalKey.new);

  /// Moves the selection to the nearest visible row at or after `index`, searching in `dir`.
  void select(int index, [int dir = 1]) {
    if (queue.isEmpty) return;
    var target = index.clamp(0, queue.length - 1);
    while (target >= 0 && target < queue.length && !matches(queue[target])) {
      target += dir;
    }
    if (target < 0 || target >= queue.length) return;
    selected = target;
    notifyListeners();
    final key = queueKey(queue[target]);
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealQueueRow(target, key));
  }

  void _revealQueueRow(int index, GlobalKey key) {
    if (key.currentContext != null) {
      Scrollable.ensureVisible(key.currentContext!, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(key.currentContext!, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    } else if (queueScroll.hasClients) {
      // Not built yet (far off screen in the lazy list): jump near it first.
      final shownBefore = queue.take(index).where(matches).length;
      queueScroll.jumpTo((shownBefore * queueRowHeight).clamp(0, queueScroll.position.maxScrollExtent));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (key.currentContext != null) _revealQueueRow(index, key);
      });
    }
  }

  static const queueRowHeight = 18.0 * 2 + 6 + 1;

  void setFilter(String text) {
    filter = text.trim().toLowerCase();
    notifyListeners();
    if (filter.isNotEmpty) select(0);
  }

  void moveItem(int from, int to) {
    if (from < 0 || from >= queue.length || to < 0 || to >= queue.length || from == to) return;
    final item = queue.removeAt(from);
    queue.insert(to, item);
    current = currentItem != null ? queue.indexOf(currentItem!) : -1;
    selected = to;
    notifyListeners();
    persist();
  }

  void removeAt(int index) {
    if (index < 0 || index >= queue.length) return;
    final item = queue[index];
    final wasCurrent = item == currentItem;
    final wasPlaying = player.playing;
    queue.removeAt(index);
    _played.remove(item);
    queueKeys.remove(item);
    thumbs.remove(item.path)?.dispose();
    selected = math.min(index, queue.length - 1);
    if (!wasCurrent) {
      current = currentItem != null ? queue.indexOf(currentItem!) : -1;
    } else if (queue.isNotEmpty) {
      current = -1;
      currentItem = null;
      unawaited(playIndex(selected, autoplay: wasPlaying));
    } else {
      stop();
    }
    notifyListeners();
    persist();
  }

  void clearQueue() {
    queue.clear();
    for (final image in thumbs.values) {
      image.dispose();
    }
    thumbs.clear();
    stop();
    notifyListeners();
    persist();
    toast('queue cleared');
  }

  /// Unloads the current track and returns to the empty screen.
  void stop() {
    _loadToken++;
    unawaited(player.unload());
    current = -1;
    currentItem = null;
    _setLyrics(noLyrics);
    _played.clear();
    _history.clear();
    unawaited(showWordmark());
    showEmpty = true;
    trackTitle = '';
    artistLine = '';
    notifyListeners();
  }

  /// The empty screen's art: the app's name, drawn by the same renderer as the covers.
  Future<void> showWordmark() async {
    final token = _loadToken;
    final wordmark = await titleImage('ascii music');
    if (token == _loadToken && currentItem == null) {
      view.setImage(wordmark, contain: true);
    } else {
      wordmark.dispose();
    }
  }

  void _applyTags(QueueItem item, TrackInfo info) {
    item.title = info.title;
    item.artist = info.artist;
    if (info.duration > 0) item.duration = info.duration;
  }

  /// Reads tags for newly added tracks so the queue shows real titles and lengths.
  Future<void> _fillTags(List<QueueItem> items) async {
    for (final item in items) {
      try {
        final info = await files.readTrack(item.path);
        _applyTags(item, info);
        await _makeThumb(info);
        notifyListeners();
      } catch (_) {
        // Keep the filename.
      }
    }
  }

  /// [play] starts the first new track when nothing is playing.
  Future<void> addPaths(List<String> paths, {bool play = true}) async {
    final known = queue.map((item) => item.path).toSet();
    final added = <QueueItem>[];
    for (final path in paths) {
      if (!known.add(path)) continue;
      added.add(QueueItem(path: path, title: stem(path)));
    }
    if (added.isEmpty) return;
    final first = queue.length;
    queue.addAll(added);
    notifyListeners();
    persist();
    unawaited(_fillTags(added).then((_) => persist()));
    if (paths.length > 1 || queue.length > added.length) toast('added ${added.length} track${added.length == 1 ? '' : 's'}');
    if (play && (current < 0 || _ended)) await playIndex(first);
  }

  bool _ended = false;

  // ---------- folders: where music is played from, where fetched tracks are saved ----------

  Future<bool> _storageAccess() async {
    if (!Platform.isAndroid) return true;
    final audio = await Permission.audio.request();
    if (audio.isGranted) return true;
    final storage = await Permission.storage.request();
    return storage.isGranted;
  }

  Future<String?> _pickFolder(String title, String initial) async {
    await _storageAccess();
    return dialogs.pickFolder(title, initial);
  }

  /// Sets the folder the player loads at startup, and loads it now.
  Future<void> chooseMusicFolder() async {
    final chosen = await _pickFolder('Choose the folder to play music from', folders.music);
    if (chosen == null) return;
    folders = await files.writeFolder('music', chosen);
    menu.refresh();
    settingsMenu.refresh();
    tour.refresh();
    final found = await files.expandPaths([folders.music]);
    if (found.isEmpty) {
      toast('no audio files in ${folderName(folders.music)}');
    } else {
      await addPaths(found);
    }
  }

  Future<void> chooseDownloadFolder() async {
    final chosen = await _pickFolder('Choose where fetched tracks are saved', folders.download);
    if (chosen == null) return;
    folders = await files.writeFolder('download', chosen);
    menu.refresh();
    settingsMenu.refresh();
    tour.refresh();
    toast('fetched tracks go to ${folderName(folders.download)}');
  }

  /// Swaps the whole queue for another list and starts its first track.
  void replaceQueue(List<QueueItem> items) {
    queue.clear();
    stop();
    queue.addAll(items);
    selected = 0;
    notifyListeners();
    persist();
    unawaited(_fillTags(items).then((_) => persist()));
    unawaited(playIndex(0));
  }

  /// Adds saved items to the end of the queue, skipping tracks that are already in it.
  void appendQueue(List<QueueItem> items) {
    final known = queue.map((item) => item.path).toSet();
    final added = items.where((item) => !known.contains(item.path)).toList();
    if (added.isEmpty) return;
    queue.addAll(added);
    notifyListeners();
    persist();
    unawaited(_fillTags(added).then((_) => persist()));
  }

  /// Queues tracks from the library; with [play], starts the first of them.
  Future<void> addTracks(List<String> paths, bool play) async {
    await addPaths(paths, play: false);
    final index = queue.indexWhere((item) => item.path == paths.first);
    if (play && index >= 0) await playIndex(index);
  }

  void persist() => store.saveSession(queue, current, player.time);

  // ---------- playback ----------

  Future<void> _showArt(TrackInfo info) async {
    ui.Image? next;
    if (info.cover != null) next = await decodeImage(info.cover!.bytes);
    if (next != null) {
      view.setImage(next);
    } else {
      view.setImage(await titleImage(info.title), contain: true);
    }
  }

  /// Shrinks a track's cover to a queue thumbnail.
  Future<void> _makeThumb(TrackInfo info) async {
    if (info.cover == null || thumbs.containsKey(info.path)) return;
    final cover = await decodeImage(info.cover!.bytes);
    if (cover == null) return;
    final small = await thumbnail(cover, _thumbPx);
    cover.dispose();
    if (small != null) thumbs[info.path] = small;
  }

  void _lookUpLyrics(QueueItem item, int token) {
    unawaited(files.fetchLyrics(path: item.path, title: item.title, artist: item.artist, duration: item.duration).then((lrc) {
      if (token == _loadToken && lrc != null) _setLyrics(parseLyrics(lrc));
    }).catchError((_) {}));
  }

  Future<void> playIndex(int index, {bool autoplay = true, double position = 0, bool back = false, double? fade}) async {
    if (index < 0 || index >= queue.length) return;
    final item = queue[index];
    final token = ++_loadToken;
    if (currentItem != null && currentItem != item && !back) _history.add(currentItem!);
    _played.add(item);
    current = selected = index;
    currentItem = item;
    _ended = false;
    notifyListeners();

    try {
      final info = await files.readTrack(item.path);
      if (token != _loadToken) return; // another track was chosen meanwhile
      _applyTags(item, info);
      unawaited(_makeThumb(info).then((_) => notifyListeners()));
      // A word-timed .ttml file wins over .lrc or embedded lyrics.
      final timed = parseTtml(info.ttml);
      _setLyrics(timed.kind == LyricKind.none ? parseLyrics(info.lrc) : timed);
      await player.load(item.path, fade: autoplay ? (fade ?? _skipFade) : 0);
      if (token != _loadToken) return;
      if (info.duration <= 0 && player.duration > 0) item.duration = player.duration;
      if (position > 0) player.seek(position);
      await _showArt(info);
      if (token != _loadToken) return;

      trackTitle = info.title;
      artistLine = [info.artist, info.album].where((part) => part.isNotEmpty).join(' — ');
      showEmpty = false;
      if (lyrics.kind == LyricKind.none && settings.onlineLyrics) _lookUpLyrics(item, token);
      persist();
      if (autoplay) await player.play();
      notifyListeners();
    } catch (error) {
      if (token != _loadToken) return;
      debugPrint('cannot play ${item.path}: $error');
      _setLyrics(noLyrics);
      showEmpty = false;
      trackTitle = '! cannot play ${item.title}';
      artistLine = errorText(error);
      notifyListeners();
    }
  }

  /// Index of the track that follows the current one, or -1 at the end of the queue.
  int pickNext() {
    if (queue.isEmpty) return -1;
    final wrap = settings.repeat == 'all';
    if (settings.shuffle) {
      var pool = queue.where((item) => !_played.contains(item)).toList();
      if (pool.isEmpty) {
        if (!wrap) return -1;
        _played.clear();
        pool = queue.length > 1 ? queue.where((item) => item != currentItem).toList() : [...queue];
      }
      return queue.indexOf(pool[math.Random().nextInt(pool.length)]);
    }
    if (current + 1 < queue.length) return current + 1;
    return wrap ? 0 : -1;
  }

  void next() {
    final index = pickNext();
    if (index >= 0) unawaited(playIndex(index));
  }

  void previous() {
    if (player.time > 3) {
      player.seek(0);
    } else if (settings.shuffle && _history.isNotEmpty) {
      unawaited(playIndex(queue.indexOf(_history.removeLast()), back: true));
    } else if (!settings.shuffle && current > 0) {
      unawaited(playIndex(current - 1));
    } else {
      player.seek(0);
    }
  }

  void _onEnded() {
    // A crossfade already has the next track on its way.
    if (_crossfading) return;
    _ended = true;
    if (sleepMode == 'track') {
      setSleep('off');
      toast('sleep timer: stopped after the track');
    } else if (settings.repeat == 'one') {
      player.seek(0);
      unawaited(player.play());
    } else {
      next();
    }
    notifyListeners();
  }

  void togglePlay() {
    if (_ended && player.loaded) _ended = false;
    player.toggle();
    notifyListeners();
  }

  // ---------- crossfade and sleep timer ----------

  /// Starts the next track early, under the end of this one, when crossfade is on.
  void _crossfade() {
    final seconds = settings.crossfade;
    if (seconds == 0 || _crossfading || player.paused || settings.repeat == 'one' || sleepMode == 'track') return;
    final left = player.duration - player.time;
    // Too short a track would be all fade.
    if (player.duration < seconds * 3 || left > seconds || left < 0.2) return;
    final index = pickNext();
    if (index < 0 || queue[index] == currentItem) return;
    _crossfading = true;
    unawaited(playIndex(index, fade: seconds.toDouble()).whenComplete(() => _crossfading = false));
  }

  String get sleepLabel => sleepMode == 'off' ? 'off' : (sleepMode == 'track' ? 'end of track' : '$sleepMode min');

  void setSleep(Object mode) {
    sleepMode = mode;
    _sleepAt = mode is int ? DateTime.now().add(Duration(minutes: mode)) : null;
    menu.refresh();
    settingsMenu.refresh();
    _updateSleep();
  }

  void cycleSleep([int dir = 1]) {
    setSleep(step(_sleeps, sleepMode, dir));
    toast('sleep timer $sleepLabel');
  }

  void _updateSleep() {
    var text = '';
    if (sleepMode == 'track') {
      text = 'sleep after track';
    } else if (sleepMode != 'off' && _sleepAt != null) {
      final left = _sleepAt!.difference(DateTime.now()).inMilliseconds / 1000;
      if (left <= 0) {
        setSleep('off');
        toast('sleep timer: fading out');
        unawaited(player.fadeOutAndPause(_sleepFadeSeconds).then((_) => notifyListeners()));
        return;
      }
      text = 'sleep ${clockTime(left)}';
    }
    if (text != sleepText) {
      sleepText = text;
      notifyListeners();
    }
  }

  // ---------- export ----------

  RenderRepaintBoundary? get _artBoundary => artKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;

  Future<String?> _saveBytes(Uint8List bytes, String name, String extension, String folder) => dialogs.saveBytes(
        title: 'Save as',
        fileName: '${files.fileSafe(name, 'ascii-art')}.$extension',
        bytes: bytes,
        extensions: [extension],
        initialDirectory: folder,
      );

  Future<void> exportPng() async {
    final item = currentItem;
    final boundary = _artBoundary;
    if (item == null || boundary == null) return;
    try {
      final image = await boundary.toImage(pixelRatio: ui.PlatformDispatcher.instance.views.first.devicePixelRatio);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) return;
      final saved = await _saveBytes(data.buffer.asUint8List(), item.title, 'png', await picturesDir());
      if (saved != null) toast('saved ${baseName(saved)}');
    } catch (_) {
      toast('! could not save the image');
    }
  }

  /// Records the moving art, with the music, for a few seconds, then asks where to save the clip.
  Future<void> toggleRecord() async {
    if (recorder.active) {
      recorder.stop();
      return;
    }
    final item = currentItem;
    final boundary = _artBoundary;
    if (item == null || boundary == null || !player.loaded) {
      toast('play a track to record its art');
      return;
    }
    if (!isDesktop) {
      toast('! recording needs ffmpeg, which runs on Windows, macOS and Linux');
      return;
    }
    if (!await tools.hasTool(tools.ToolName.ffmpeg)) {
      toast('recording needs ffmpeg: installing it…');
      if (!await installTools()) return;
    }
    final Future<String> clip;
    try {
      clip = recorder.start(
        boundary: boundary,
        seconds: settings.clipSeconds.toDouble(),
        audioFile: player.playedFile,
        audioStart: player.time,
        rate: settings.rate,
        pixelRatio: ui.PlatformDispatcher.instance.views.first.devicePixelRatio,
      );
    } catch (error) {
      toast('! ${errorText(error)}');
      return;
    }
    applySettings();
    toast('recording ${settings.clipSeconds}s, press . to stop early');
    try {
      final recorded = await clip;
      applySettings();
      toast('choose where to save the clip');
      final saved = await _saveClip(recorded, item.title);
      if (saved != null) toast('saved ${baseName(saved)}');
    } catch (error) {
      toast('! ${errorText(error).isEmpty ? 'could not save the clip' : errorText(error)}');
    } finally {
      applySettings();
    }
  }

  /// A clip: WebM as recorded, or a GIF when the chosen name ends in .gif.
  Future<String?> _saveClip(String recorded, String name) async {
    try {
      final target = await dialogs.saveBytes(
        title: 'Save the clip (.webm with sound, or .gif without)',
        fileName: '${files.fileSafe(name, 'ascii-art')}.webm',
        bytes: await File(recorded).readAsBytes(),
        extensions: ['webm', 'gif'],
        initialDirectory: await videosDir(),
      );
      if (target == null) return null;
      if (p.extension(target).toLowerCase() == '.gif') {
        await tools.tool(tools.ToolName.ffmpeg, ['-y', '-loglevel', 'error', '-i', recorded, '-an', '-filter_complex', gifFilters, target], const Duration(minutes: 3));
      }
      return target;
    } finally {
      try {
        await File(recorded).parent.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> copyText() async {
    if (currentItem == null) return;
    final text = view.toText();
    await Clipboard.setData(ClipboardData(text: text));
    toast('copied ${text.split('\n').length} lines of ascii');
  }

  // ---------- panels: whatever is open over the player takes the keyboard ----------

  void closePanels() {
    for (final panel in panels) {
      if (panel.isOpen) panel.close();
    }
    rootFocus.requestFocus();
  }

  /// Opens one panel in place of whatever else is open.
  void show(void Function() open) {
    closePanels();
    open();
    notifyListeners();
  }

  bool get anyPanelOpen => panels.any((panel) => panel.isOpen);

  // ---------- yt-dlp and ffmpeg ----------

  void _toolsProgress(String text) {
    installNote = text;
    if (text.isNotEmpty) toast(text);
    onlinePanel.note(text);
    playlists.note(text);
    tour.refresh();
  }

  /// Gets yt-dlp and ffmpeg for the app when this computer has none. Resolves to whether both are there.
  Future<bool> installTools({bool update = false}) async {
    try {
      await tools.installTools(_toolsProgress, update: update);
      tools_ = await tools.checkTools();
      installNote = '';
      toast(toolsReady ? 'yt-dlp and ffmpeg are ready' : '! yt-dlp or ffmpeg is still missing');
    } catch (error) {
      tools_ = await tools.checkTools();
      installNote = errorText(error);
      toast('! $installNote');
    }
    tour.refresh();
    settingsMenu.refresh();
    return toolsReady;
  }

  /// Runs something that needs yt-dlp or ffmpeg; if one is missing, installs them and tries once more.
  Future<T> withTools<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on FriendlyError catch (error) {
      if (error.code != 'MISSING' || !await installTools()) rethrow;
      return work();
    }
  }

  Future<String> fetchTrack(OnlineTrack track, [String folder = '']) => withTools(
        () => online.downloadOnline(track, folders.download, withLyrics: settings.fetchLyrics, folder: folder),
      );

  // ---------- updates ----------

  /// Asks whether a newer version is out. When the listener asked, says what came of it.
  Future<void> checkForUpdates(bool asked) async {
    if (asked) toast('checking for updates…');
    update = const UpdateState(phase: UpdatePhase.checking);
    about.refresh();
    settingsMenu.refresh();
    final before = update.phase;
    update = await updater.checkForUpdates();
    about.refresh();
    settingsMenu.refresh();
    if (update.phase == UpdatePhase.available && before != UpdatePhase.available) toast('version ${update.version} is out');
    if (!asked) return;
    if (update.phase == UpdatePhase.none) {
      toast('this is the newest version');
    } else if (update.phase == UpdatePhase.error || update.phase == UpdatePhase.unavailable) {
      toast('! ${update.note}');
    }
  }

  void openRelease() => unawaited(launchUrl(Uri.parse(update.url.isNotEmpty ? update.url : updater.releasesPage)));

  void toggleAutoUpdate() {
    settings.autoUpdate = !settings.autoUpdate;
    applySettings();
    toast('check for updates on launch ${onOff(settings.autoUpdate)}');
  }

  void openTour() {
    show(tour.open);
    unawaited(tools.checkTools().then((result) {
      tools_ = result;
      tour.refresh();
      settingsMenu.refresh();
      // First launch: get the programs online search needs, so it works without any setting up.
      if (!settings.setupDone && !toolsReady && isDesktop) unawaited(installTools());
    }));
  }

  // ---------- menus ----------

  Future<void> openFiles() async {
    await _storageAccess();
    final mobile = Platform.isIOS || Platform.isAndroid;
    final paths = await dialogs.pickFilePaths(
      title: 'Open music',
      type: mobile ? FileType.audio : FileType.custom,
      extensions: mobile ? null : files.audioExtensions,
    );
    if (paths.isNotEmpty) await addPaths(await files.expandPaths(paths));
  }

  Future<void> openFolder() async {
    final chosen = await _pickFolder('Open a folder', '');
    if (chosen != null) await addPaths(await files.expandPaths([chosen]));
  }

  /// Back to how the app first started. Asks twice, since it cannot be undone.
  void resetSettings() {
    _resetTimer?.cancel();
    if (_resetArmed == 0) {
      _resetArmed = 1;
      _resetTimer = Timer(const Duration(seconds: 4), () {
        _resetArmed = 0;
        settingsMenu.refresh();
      });
      return;
    }
    _resetArmed = 0;
    settings.resetTo(Settings()..setupDone = true);
    setSleep('off');
    applySettings();
    toast('settings reset');
  }

  void _buildMenus() {
    menu = Menu('menu', [
      MenuSection('music', [
        MenuItem(label: 'open files…', key: 'o', run: (_) => unawaited(openFiles()), close: true),
        MenuItem(label: 'open folder…', key: 'f', run: (_) => unawaited(openFolder()), close: true),
        MenuItem(label: 'search online…', key: 'd', run: (_) => onlinePanel.toggle(true), close: true),
        MenuItem(label: 'library…', key: 'j', run: (_) => show(library.open), close: true),
        MenuItem(label: 'playlists…', key: 'u', value: () => playlists.count > 0 ? '${playlists.count}' : '', run: (_) => show(playlists.open), close: true),
        MenuItem(label: 'show queue', key: 'l', run: (_) => toggleQueue(true), close: true),
        MenuItem(label: 'clear queue', run: (_) => clearQueue()),
      ]),
      MenuSection('playback', [
        MenuItem(label: 'shuffle', key: 's', value: () => onOff(settings.shuffle), run: (_) => toggleShuffle()),
        MenuItem(label: 'repeat', key: 'r', value: () => settings.repeat, run: cycleRepeat),
        MenuItem(label: 'equalizer…', key: 'q', value: () => settings.eqPreset, run: (_) => show(equalizer.open), close: true),
        MenuItem(label: 'sleep timer', key: 'z', value: () => sleepLabel, run: cycleSleep),
      ]),
      MenuSection('view', [
        MenuItem(label: 'visual mode', key: 'v', value: () => settings.visual, run: cycleVisual),
        MenuItem(label: 'colour theme', key: 't', value: () => settings.theme, run: cycleTheme),
        MenuItem(label: 'lyrics view', key: 'y', run: (_) => toggleLyrics(), close: true),
        MenuItem(label: 'cinema view', key: 'k', run: (_) => toggleCinema(), close: true),
        MenuItem(label: 'ambient mode', key: 'b', run: (_) => toggleAmbient(), close: true),
        MenuItem(label: 'mini mode', key: 'i', run: (_) => toggleMini(), close: true),
      ]),
      MenuSection('export', [
        MenuItem(label: 'save art as png…', key: 'e', run: (_) => unawaited(exportPng()), close: true),
        MenuItem(label: 'copy art as text', key: 'c', run: (_) => unawaited(copyText()), close: true),
        MenuItem(label: 'record a clip', key: '.', value: () => '${settings.clipSeconds}s', run: (_) => unawaited(toggleRecord()), close: true),
      ]),
      MenuSection('app', [
        MenuItem(label: 'settings…', key: ',', run: (_) => show(settingsMenu.open), close: true),
        MenuItem(label: 'setup guide…', run: (_) => openTour(), close: true),
        MenuItem(label: 'keyboard shortcuts', key: '?', run: (_) => show(help.open), close: true),
        MenuItem(label: 'about…', run: (_) => show(about.open), close: true),
      ]),
    ]);

    settingsMenu = Menu('settings', [
      MenuSection('appearance', [
        MenuItem(label: 'window style', key: 'w', value: () => settings.look, run: cycleLook),
        MenuItem(label: 'colour theme', key: 't', value: () => settings.theme, run: cycleTheme),
        MenuItem(label: 'visual mode', key: 'v', value: () => settings.visual, run: cycleVisual),
        MenuItem(label: 'effect strength', key: 'x', value: () => settings.intensity, run: cycleIntensity),
        MenuItem(label: 'background glow', key: 'g', value: () => onOff(settings.glow), run: (_) => toggleGlow()),
        MenuItem(label: 'glyph size', value: () => '${settings.fontPx}px', run: changeFont, stepper: true),
        MenuItem(label: 'track info over the art', key: 'h', value: () => onOff(settings.showInfo), run: (_) => toggleInfo()),
        if (isDesktop) MenuItem(label: 'always on top', key: 'a', value: () => onOff(settings.alwaysOnTop), run: (_) => togglePin()),
      ]),
      MenuSection('playback', [
        MenuItem(
          label: 'speed',
          value: () => '${_trim(settings.rate)}x',
          run: (dir) {
            settings.rate = step(rates, settings.rate, dir);
            applySettings();
          },
        ),
        MenuItem(label: 'shuffle', key: 's', value: () => onOff(settings.shuffle), run: (_) => toggleShuffle()),
        MenuItem(label: 'repeat', key: 'r', value: () => settings.repeat, run: cycleRepeat),
        MenuItem(
          label: 'crossfade',
          value: () => settings.crossfade > 0 ? '${settings.crossfade}s' : 'off',
          run: (dir) {
            settings.crossfade = step(crossfades, settings.crossfade, dir);
            applySettings();
          },
        ),
        MenuItem(label: 'sleep timer', key: 'z', value: () => sleepLabel, run: cycleSleep),
        MenuItem(
          label: 'equalizer preset',
          value: () => settings.eqPreset,
          run: (dir) {
            stepPreset(settings, dir);
            applySettings();
          },
        ),
        MenuItem(
          label: 'resume last track on launch',
          value: () => onOff(settings.resumeOnLaunch),
          run: (_) {
            settings.resumeOnLaunch = !settings.resumeOnLaunch;
            applySettings();
          },
        ),
      ]),
      MenuSection('lyrics', [
        MenuItem(
          label: 'timing offset',
          value: () => '${settings.lyricOffset > 0 ? '+' : ''}${settings.lyricOffset.toStringAsFixed(1)}s',
          run: changeOffset,
          stepper: true,
        ),
        MenuItem(label: 'find online (lrclib.net)', value: () => onOff(settings.onlineLyrics), run: (_) => toggleOnlineLyrics()),
        MenuItem(
          label: 'save lyrics with fetched tracks',
          value: () => onOff(settings.fetchLyrics),
          run: (_) {
            settings.fetchLyrics = !settings.fetchLyrics;
            applySettings();
          },
        ),
        MenuItem(label: 'clear online lyrics cache', run: (_) => clearLyricsCache()),
      ]),
      MenuSection('folders', [
        MenuItem(label: 'music folder…', value: () => folderName(folders.music), run: (_) => unawaited(chooseMusicFolder())),
        MenuItem(label: 'download folder…', value: () => folderName(folders.download), run: (_) => unawaited(chooseDownloadFolder())),
      ]),
      if (isDesktop)
        MenuSection('online search', [
          MenuItem(
            label: 'yt-dlp and ffmpeg',
            value: () => installNote.isNotEmpty ? 'working…' : (tools_ == null ? '' : (toolsReady ? 'ready, enter updates' : 'missing, enter installs')),
            run: (_) => unawaited(installTools(update: true)),
          ),
        ]),
      MenuSection('updates', [
        MenuItem(label: 'check on launch (github.com)', value: () => onOff(settings.autoUpdate), run: (_) => toggleAutoUpdate()),
        MenuItem(
          label: 'check now',
          value: () => updater.updateText(update),
          run: (_) => update.phase == UpdatePhase.available ? openRelease() : unawaited(checkForUpdates(true)),
        ),
        MenuItem(label: 'about…', run: (_) => show(about.open), close: true),
      ]),
      if (isDesktop)
        MenuSection('recording', [
          MenuItem(
            label: 'clip length',
            value: () => '${settings.clipSeconds}s',
            run: (dir) {
              settings.clipSeconds = step(clipLengths, settings.clipSeconds, dir);
              applySettings();
            },
          ),
        ]),
      MenuSection('reset', [
        MenuItem(label: 'setup guide…', run: (_) => openTour(), close: true),
        MenuItem(label: 'reset all settings', value: () => _resetArmed > 0 ? 'enter again to confirm' : '', run: (_) => resetSettings()),
      ]),
    ]);
  }

  static String _trim(double value) => value == value.roundToDouble() ? '${value.round()}' : '$value';

  // ---------- queue panel ----------

  void toggleQueue([bool? show]) {
    final next = show ?? !queueOpen;
    queueOpen = next;
    if (next) {
      toggleLyrics(false);
      select(current >= 0 ? current : 0);
    } else {
      queueSearchFocus.unfocus();
      rootFocus.requestFocus();
      if (filter.isNotEmpty) {
        queueSearch.clear();
        setFilter('');
      }
    }
    notifyListeners();
  }

  void focusQueueSearch() {
    toggleQueue(true);
    queueSearchFocus.requestFocus();
    queueSearch.selection = TextSelection(baseOffset: 0, extentOffset: queueSearch.text.length);
  }

  /// Keys while typing in the queue search box. Returns true if the key was used.
  bool _searchKey(Keypress key) {
    switch (key.key) {
      case 'Escape':
        if (queueSearch.text.isNotEmpty) {
          queueSearch.clear();
          setFilter('');
        }
        queueSearchFocus.unfocus();
        rootFocus.requestFocus();
        return true;
      case 'Enter':
        if (selected < queue.length && matches(queue[selected])) unawaited(playIndex(selected));
        queueSearchFocus.unfocus();
        rootFocus.requestFocus();
        return true;
      case 'ArrowUp':
        select(selected - 1, -1);
        return true;
      case 'ArrowDown':
        select(selected + 1);
        return true;
      default:
        return false;
    }
  }

  // ---------- keyboard ----------

  /// Handles a key press anywhere in the window. Returns whether it was used.
  bool handleKey(Keypress key) {
    if (Keypress.modified) return false;

    // Media keys work whatever is open.
    switch (key.key) {
      case 'MediaPlayPause':
        togglePlay();
        return true;
      case 'MediaTrackNext':
        next();
        return true;
      case 'MediaTrackPrevious':
        previous();
        return true;
    }

    // The settings panel closes with the key that opened it.
    if (key.key == ',' && settingsMenu.isOpen) {
      settingsMenu.close();
      rootFocus.requestFocus();
      return true;
    }
    for (final panel in panels) {
      if (panel.isOpen) {
        final used = panel.handleKey(key);
        if (!anyPanelOpen && !queueSearchFocus.hasFocus) rootFocus.requestFocus();
        notifyListeners();
        return used;
      }
    }
    if (queueSearchFocus.hasFocus) return _searchKey(key);

    final shift = key.shift;
    switch (key.of) {
      case ' ':
        togglePlay();
      case 'ArrowLeft':
        player.seek(player.time - 5);
      case 'ArrowRight':
        player.seek(player.time + 5);
      case 'ArrowUp':
        if (queueOpen && shift) {
          moveItem(selected, selected - 1);
        } else if (queueOpen) {
          select(selected - 1, -1);
        } else {
          setVolume(player.volume + 0.05);
        }
      case 'ArrowDown':
        if (queueOpen && shift) {
          moveItem(selected, selected + 1);
        } else if (queueOpen) {
          select(selected + 1);
        } else {
          setVolume(player.volume - 0.05);
        }
      case 'Enter':
        if (queueOpen) unawaited(playIndex(selected));
      case 'Delete':
        if (queueOpen) removeAt(selected);
      case 'Escape':
        if (queueOpen) {
          toggleQueue(false);
        } else if (cinema) {
          toggleCinema();
        } else if (lyricsOpen) {
          toggleLyrics(false);
        } else if (ambient) {
          toggleAmbient();
        } else if (mini) {
          toggleMini();
        }
      case 'Tab':
        if (!mini) show(menu.open);
      case ',':
        if (!mini) show(settingsMenu.open);
      case 'q':
        if (!mini) show(equalizer.open);
      case 'u':
        if (!mini) show(playlists.open);
      case 'j':
        if (!mini) show(library.open);
      case 'z':
        cycleSleep();
      case '.':
        unawaited(toggleRecord());
      case 'y':
        if (!mini) toggleLyrics();
      case 'k':
        toggleCinema();
      case 'd':
        if (!mini) onlinePanel.toggle(true);
      case 'b':
        toggleAmbient();
      case 'g':
        toggleGlow();
      case 'x':
        cycleIntensity();
      case '?':
        show(help.open);
      case '/':
        focusQueueSearch();
      case 'n':
        next();
      case 'p':
        previous();
      case 'l':
        if (!mini) toggleQueue();
      case 'm':
        player.toggleMute();
        notifyListeners();
      case 'o':
        unawaited(openFiles());
      case 'f':
        unawaited(openFolder());
      case 's':
        toggleShuffle();
      case 'r':
        cycleRepeat();
      case 'v':
        cycleVisual();
      case 't':
        cycleTheme();
      case 'w':
        cycleLook();
      case '+' || '=':
        changeFont(1);
      case '-' || '_':
        changeFont(-1);
      case 'h':
        toggleInfo();
      case 'a':
        if (isDesktop) togglePin();
      case 'i':
        toggleMini();
      case 'e':
        unawaited(exportPng());
      case 'c':
        unawaited(copyText());
      default:
        return false;
    }
    return true;
  }

  void setVolume(double value) {
    player.volume = value;
    store.saveVolume(player.volume);
    notifyListeners();
  }

  // ---------- startup ----------

  Future<void> start() async {
    _buildMenus();
    help = HelpPanel(this);
    tour = Tour(this);
    about = About(this);
    onlinePanel = OnlinePanel(this);
    equalizer = Equalizer(this);
    playlists = Playlists(this);
    library = Library(this);
    panels = [help, tour, about, onlinePanel, equalizer, playlists, library, settingsMenu, menu];
    for (final panel in panels) {
      (panel as ChangeNotifier).addListener(notifyListeners);
    }

    player.onEnded.listen((_) => _onEnded());
    player.onPause.listen((_) => persist());
    // On a timer, not the frame loop: frames stop while the window is covered or minimised, the music does not.
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      _updateSleep();
      _crossfade();
    });
    _persistTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (player.playing) persist();
    });

    applySettings();

    // Bring back the last session, paused where it left off…
    final session = store.loadSession();
    queue.addAll(session.queue);
    unawaited(_fillTags(session.queue)); // refresh tags and build thumbnails
    notifyListeners();
    // …unless files were passed in ("Open with"): those play straight away.
    final opened = await files.expandPaths(initialPaths);
    await addPaths(opened);
    // Pick up whatever is new in the music folder, without starting playback.
    folders = await files.readFolders();
    if (folders.music.isNotEmpty) {
      await addPaths(await files.expandPaths([folders.music]).catchError((_) => <String>[]), play: false);
    }
    if (current < 0 && session.current >= 0 && session.current < queue.length && settings.resumeOnLaunch) {
      await playIndex(session.current, autoplay: false, position: session.position);
    }
    if (current < 0) await showWordmark();
    if (!settings.setupDone) {
      openTour();
    } else {
      unawaited(tools.checkTools().then((result) {
        tools_ = result;
        settingsMenu.refresh();
      }));
    }
    if (settings.autoUpdate) unawaited(checkForUpdates(false));
  }

  @override
  void dispose() {
    persist();
    _tick?.cancel();
    _persistTimer?.cancel();
    _toastTimer?.cancel();
    _peekTimer?.cancel();
    view.dispose();
    super.dispose();
  }
}
