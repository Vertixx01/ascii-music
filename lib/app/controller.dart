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
import '../art/recap_card.dart';
import '../audio/player.dart';
import '../core/lyrics.dart';
import '../core/models.dart';
import '../core/plugin_pack.dart';
import '../core/pool.dart';
import '../core/settings.dart';
import '../core/stats.dart';
import '../core/theme_pack.dart';
import '../services/dialogs.dart' as dialogs;
import '../services/discord.dart';
import '../services/files.dart' as files;
import '../services/loudness.dart';
import '../services/marketplace.dart';
import '../services/media_session.dart';
import '../services/online.dart' as online;
import '../services/paths.dart';
import '../services/recorder.dart';
import '../services/scrobble.dart';
import '../services/spotify_plugin.dart';
import '../services/tools.dart' as tools;
import '../services/updater.dart' as updater;
import '../ui/keys.dart';
import '../ui/theme.dart' show Ui;
import '../ui/panels/about.dart';
import '../ui/panels/connections.dart';
import '../ui/panels/equalizer.dart';
import '../ui/panels/help.dart';
import '../ui/panels/library.dart';
import '../ui/panels/menu.dart';
import '../ui/panels/online.dart';
import '../ui/panels/playlists.dart';
import '../ui/panels/plugins.dart';
import '../ui/panels/spotify.dart';
import '../ui/panels/themes.dart';
import '../ui/panels/tour.dart';
import '../ui/widgets.dart' show clockTime;
import 'downloads.dart';
import 'shortcuts.dart';
import 'window.dart';

const _sleeps = <Object>['off', 15, 30, 45, 60, 'track'];
const _sleepFadeSeconds = 10.0;
const _skipFade = 0.3;

/// Queue thumbnails are tiny on purpose: shown at twice their size, they stay blocky like the art.
const _thumbPx = 18;
const _maxThumbs = 80;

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

  /// Cover thumbnails for the queue, keyed by file path (LRU bounded to [_maxThumbs]).
  final thumbs = <String, ui.Image>{};
  final _thumbLoading = <String>{};

  /// Shuffle bookkeeping: what has been played this round, and the path back.
  final _played = <QueueItem>{};
  final _history = <QueueItem>[];

  // What the screen says about the current track.
  String trackTitle = '';
  String artistLine = '';
  bool showEmpty = true;

  /// Scoped toast state so showing/clearing a toast never rebuilds the whole screen.
  final toastNotifier = ValueNotifier<String>('');
  String get toastText => toastNotifier.value;
  Timer? _toastTimer;

  /// Scoped download progress state.
  final downloads = DownloadTracker();
  DownloadProgress? get download => downloads.current;
  bool get downloading => downloads.active;

  /// Notified whenever a lazy queue thumbnail completes.
  final thumbNotifier = ChangeNotifier();

  /// Active mobile WebView login request when on Android/iOS.
  final mobileWebRequest = ValueNotifier<SpotifyMobileWebRequest?>(null);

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
  bool get resetArmed => _resetArmed > 0;
  Timer? _resetTimer;
  Timer? _tick;
  Timer? _persistTimer;

  /// The track on the system's media controls (media keys, lock screen, Now Playing).
  MediaSession? mediaSession;

  final loudness = LoudnessCache();

  /// Play counts and skips, for smart playlists and the monthly recap.
  PlayStats? stats;

  /// Seconds of the current track heard so far, and whether it has been counted as a play.
  double _heard = 0;
  bool _counted = false;

  /// Scrobbling to ListenBrainz and Last.fm; null until started.
  Scrobbler? scrobbler;
  DiscordPresence? _discord;

  /// The playing track's details, and when it started (seconds since the epoch), for Discord/scrobbling.
  TrackInfo? _nowInfo;
  int _nowStarted = 0;
  bool? _discordPlaying;
  String _discordTrackPath = '';
  double _discordRate = 1;
  double _discordLastPos = -1;

  /// Under shuffle, the track picked to come next, so the gapless preload and [next] agree.
  QueueItem? _shuffleNext;
  bool _preparing = false;
  bool _started = false;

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
  late final Connections connections;
  late final ThemesPanel themes;
  late final PluginsPanel pluginsPanel;
  late final SpotifyPanel spotifyPanel;

  /// Installed themes/plugins, and where to find more.
  late final ThemeStore themeStore;
  late final Marketplace marketplace;
  late final PluginStore pluginStore;
  late final PluginMarketplace pluginMarketplace;
  bool pluginStoreReady = false;
  late final List<Panel> panels;

  // ---------- helpers ----------

  void toast(String message) {
    toastNotifier.value = message;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 1800), () {
      toastNotifier.value = '';
    });
  }

  void changed() => notifyListeners();

  // ---------- playlist downloads ----------

  DownloadProgress? startDownload(String name, int total) => downloads.start(name, total);
  void downloadStep(String title, {required bool ok}) => downloads.step(title, ok: ok);
  void finishDownload() => downloads.finish();
  void dismissDownload() => downloads.dismiss();

  String folderName(String folder) => folder.isNotEmpty ? (baseName(folder).isNotEmpty ? baseName(folder) : folder) : 'not set';

  // A phone runs yt-dlp inside the app and needs no ffmpeg.
  bool get toolsReady => tools_?.ytDlp == true && (Platform.isAndroid || tools_?.ffmpeg == true);

  String found(bool ok) => ok ? 'found' : (installNote.isNotEmpty ? 'installing…' : 'not found');

  // ---------- settings ----------

  /// Pushes the current settings into the view, player, window and buttons, then saves them.
  void applySettings() {
    view.setVisual(settings.visual);
    view.setGlyphSet(settings.glyphSet);
    view.setTheme(settings.theme);
    view.setFontSize(settings.fontPx);
    view.setIntensity(settings.intensity);
    applyGlow();
    player.rate = settings.rate;
    player.setEq(settings.eqGains);
    // A recording needs the solid background: the glass look's backdrop is not part of the art.
    view.setTransparent(settings.look == 'hazy' && !recorder.active);
    // The window answers with its real state, so the marker can't drift from it.
    unawaited(
      window.setAlwaysOnTop(settings.alwaysOnTop).then((onTop) {
        if (pinned != onTop) {
          pinned = onTop;
          notifyListeners();
        }
      }),
    );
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
    _shuffleNext = null;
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

  void cycleGlyphs([int dir = 1]) {
    settings.glyphSet = step(glyphSets, settings.glyphSet, dir);
    applySettings();
    toast('drawn with ${settings.glyphSet}');
  }

  void cycleLook([int dir = 1]) {
    settings.look = step(looks, settings.look, dir);
    applySettings();
    toast('window style ${settings.look}');
  }

  /// Switches to a theme by id: a built-in one or one installed from the marketplace.
  void setTheme(String id) {
    settings.theme = ThemeRegistry.has(id) ? id : 'cover';
    applySettings();
  }

  void cycleTheme([int dir = 1]) {
    settings.theme = step([for (final pack in ThemeRegistry.all) pack.id], settings.theme, dir);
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
    unawaited(window.setMini(mini).then((_) => applySettings()));
    if (mini) toast('mini mode, ${_exitHint('i')}');
    notifyListeners();
  }

  /// The colour wash is on in ambient mode and behind the lyrics, otherwise it follows the setting.
  void applyGlow() {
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
      toast('ambient mode, ${_exitHint('b', 'amb')}');
    }
    applyGlow();
    notifyListeners();
  }

  /// In ambient mode and cinema view the bar stays out of the way until the pointer moves.
  /// How to leave a mode: its key, or on touch screens its button (or the back gesture).
  String _exitHint(String key, [String button = '']) => Ui.touch ? (button.isEmpty ? 'go back to exit' : 'tap $button again to exit') : 'press $key to exit';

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
    if (cinema) toast('cinema view, ${_exitHint('k', 'cin')}');
    notifyListeners();
  }

  void toggleLyrics([bool? show]) {
    final next = show ?? !lyricsOpen;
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

  // ---------- queue & thumbnails ----------

  bool matches(QueueItem item) => filter.isEmpty || '${item.title} ${item.artist} ${baseName(item.path)}'.toLowerCase().contains(filter);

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

  void _disposeThumbs() {
    for (final image in thumbs.values) {
      image.dispose();
    }
    thumbs.clear();
  }

  void _storeThumb(String path, ui.Image image) {
    // Refresh insertion order for LRU eviction. Two loads of the same file can race here: keep the
    // first thumbnail, which rows on screen may already be drawing, and drop the new one.
    final had = thumbs.remove(path);
    if (had != null) {
      image.dispose();
      thumbs[path] = had;
    } else {
      thumbs[path] = image;
    }
    while (thumbs.length > _maxThumbs) {
      final oldestKey = thumbs.keys.first;
      // Keep the active track's thumbnail so hazy/cinema backdrop stays sharp.
      if (oldestKey == currentItem?.path && thumbs.length > 1) {
        final keep = thumbs.remove(oldestKey)!;
        thumbs[oldestKey] = keep;
        continue;
      }
      thumbs.remove(oldestKey)?.dispose();
    }
    (thumbNotifier as _Signal).ping();
  }

  /// Lazily decodes a cover thumbnail for a queue row when visible.
  void requestThumb(String path) {
    if (thumbs.containsKey(path) || !_thumbLoading.add(path)) return;
    unawaited(() async {
      try {
        final info = await files.readTrack(path);
        await _makeThumb(info);
      } catch (_) {
      } finally {
        _thumbLoading.remove(path);
      }
    }());
  }

  void removeAt(int index) {
    if (index < 0 || index >= queue.length) return;
    final item = queue[index];
    final wasCurrent = item == currentItem;
    final wasPlaying = player.playing;
    queue.removeAt(index);
    _played.remove(item);
    _history.removeWhere((h) => h == item);
    if (_shuffleNext == item) _shuffleNext = null;
    queueKeys.remove(item);
    // Another entry for the same file still shows this thumbnail.
    if (!queue.any((other) => other.path == item.path)) thumbs.remove(item.path)?.dispose();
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
    queueKeys.clear();
    _disposeThumbs();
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
    _nowInfo = null;
    _shuffleNext = null;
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

  /// Hydrates tags for newly added items (skipping thumbnails until visible or playing).
  Future<void> _fillTags(List<QueueItem> items, {Map<String, LibraryTrack>? cached}) async {
    var updated = false;
    for (final item in items) {
      final hit = cached?[item.path];
      if (hit != null) {
        item.title = hit.title;
        item.artist = hit.artist;
        if (hit.duration > 0) item.duration = hit.duration;
        updated = true;
        continue;
      }
      try {
        final info = await files.readTrack(item.path);
        _applyTags(item, info);
        updated = true;
      } catch (_) {
        // Keep the filename.
      }
    }
    if (updated) notifyListeners();
  }

  /// [play] starts the first new track when nothing is playing; [playExisting] jumps to the
  /// first passed track if it was already queued (used for explicit Open / Open With / drop).
  Future<void> addPaths(List<String> paths, {bool play = true, bool quiet = false, bool playExisting = false}) async {
    if (paths.isEmpty) return;
    final known = queue.map((item) => item.path).toSet();
    final added = <QueueItem>[];
    for (final path in paths) {
      if (!known.add(path)) continue;
      added.add(QueueItem(path: path, title: stem(path)));
    }
    if (added.isEmpty) {
      if (play && playExisting) {
        final index = queue.indexWhere((item) => item.path == paths.first);
        if (index >= 0) await playIndex(index);
      }
      return;
    }
    final first = queue.length;
    queue.addAll(added);
    notifyListeners();
    persist();
    unawaited(_fillTags(added).then((_) => persist()));
    if (!quiet && (paths.length > 1 || queue.length > added.length)) toast('added ${added.length} track${added.length == 1 ? '' : 's'}');
    if (play && (current < 0 || _ended || playExisting)) await playIndex(first);
  }

  bool _ended = false;

  // ---------- folders: where music is played from, where fetched tracks are saved ----------

  /// Asks for leave to read the phone's music, where the system wants that asked. True when allowed.
  Future<bool> storageAccess() async {
    if (!Platform.isAndroid) return true;
    final audio = await Permission.audio.request();
    if (audio.isGranted) return true;
    final storage = await Permission.storage.request();
    return storage.isGranted;
  }

  Future<String?> _pickFolder(String title, String initial) async {
    await storageAccess();
    return dialogs.pickFolder(title, initial);
  }

  /// Sets the folder the player loads at startup, then looks for the songs already in it.
  Future<void> chooseMusicFolder() async {
    final previous = folders.music;
    final chosen = await _pickFolder('Choose the folder to play music from', folders.music);
    if (chosen == null) return;
    folders = await files.writeFolder('music', chosen);
    menu.refresh();
    settingsMenu.refresh();
    tour.refresh();
    if (previous.isNotEmpty && !p.equals(previous, chosen)) _dropFolder(previous, keep: chosen);
    await scanMusicFolder(play: !tour.isOpen);
  }

  Future<void> scanMusicFolder({bool play = false}) async {
    final name = folderName(folders.music);
    toast('looking for songs in $name…');
    final found = await files.expandPaths([folders.music]);
    if (found.isEmpty) {
      toast('no audio files in $name');
      return;
    }
    final before = queue.length;
    await addPaths(found, play: play, quiet: true);
    final added = queue.length - before;
    final songs = '${found.length} song${found.length == 1 ? '' : 's'}';
    toast(added == found.length ? 'found $songs in $name' : 'found $songs in $name, $added new to the queue');
    unawaited(
      files.scanLibrary().then((_) {
        if (library.isOpen) unawaited(library.scan());
      }).catchError((_) {}),
    );
  }

  void _dropFolder(String folder, {required String keep}) {
    final gone = queue
        .where((item) => item != currentItem && p.isWithin(folder, item.path) && !p.isWithin(keep, item.path))
        .toSet();
    if (gone.isEmpty) return;
    queue.removeWhere(gone.contains);
    _history.removeWhere(gone.contains);
    if (_shuffleNext != null && gone.contains(_shuffleNext)) _shuffleNext = null;
    final still = queue.map((item) => item.path).toSet();
    for (final item in gone) {
      _played.remove(item);
      queueKeys.remove(item);
      if (!still.contains(item.path)) thumbs.remove(item.path)?.dispose();
    }
    current = currentItem != null ? queue.indexOf(currentItem!) : -1;
    selected = math.max(0, math.min(selected, queue.length - 1));
    notifyListeners();
    persist();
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
    queueKeys.clear();
    _disposeThumbs();
    stop();
    queue.addAll(items);
    selected = 0;
    notifyListeners();
    persist();
    unawaited(_fillTags(items).then((_) => persist()));
    if (items.isNotEmpty) unawaited(playIndex(0));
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
    if (paths.isEmpty) return;
    await addPaths(paths, play: false);
    final index = queue.indexWhere((item) => item.path == paths.first);
    if (play && index >= 0) await playIndex(index);
  }

  void persist() => store.saveSession(queue, current, player.time);

  // ---------- playback ----------

  /// What is playing, as the phone's media controls show it: tags and cover of the current track.
  TrackInfo? nowPlaying;

  Future<void> _showArt(TrackInfo info) async {
    nowPlaying = info;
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
    if (small != null) _storeThumb(info.path, small);
  }

  void _lookUpLyrics(QueueItem item, int token) {
    unawaited(
      files
          .fetchLyrics(path: item.path, title: item.title, artist: item.artist, duration: item.duration)
          .then((lrc) {
            if (token == _loadToken && lrc != null) _setLyrics(parseLyrics(lrc));
          })
          .catchError((_) {}),
    );
  }

  Future<double?> _levelFor(String path, TrackInfo info) async {
    if (settings.levelling == 'off') return 1;
    final tag = settings.levelling == 'album' ? (info.albumGain ?? info.trackGain) : info.trackGain;
    if (tag != null) return linear(gainForReplayGain(tag));
    final lufs = await loudness.known(path);
    return lufs == null ? null : linear(gainForLufs(lufs));
  }

  void _measureLater(String path) {
    unawaited(loudness.measure(path).then((lufs) {
      if (lufs == null || settings.levelling == 'off' || currentItem?.path != path) return;
      if (player.time < 20) player.setLevel(linear(gainForLufs(lufs)));
    }));
  }

  /// Puts the levelling setting into effect on the playing track without re-reading tags from disk.
  Future<void> _applyLevel() async {
    final item = currentItem;
    if (item == null || !player.loaded) return;
    final info = (_nowInfo != null && _nowInfo!.path == item.path) ? _nowInfo! : await files.readTrack(item.path);
    if (currentItem != item) return;
    final level = await _levelFor(item.path, info);
    if (level != null) {
      player.setLevel(level, fade: 0.5);
    } else {
      _measureLater(item.path);
    }
  }

  void cycleLevelling([int dir = 1]) {
    settings.levelling = step(levellings, settings.levelling, dir);
    applySettings();
    unawaited(_applyLevel());
    toast('volume levelling ${settings.levelling}');
  }

  /// [preloaded]: the player already started this track gaplessly; only the rest catches up.
  Future<void> playIndex(int index, {bool autoplay = true, double position = 0, bool back = false, double? fade, bool preloaded = false}) async {
    if (index < 0 || index >= queue.length) return;
    final item = queue[index];
    final token = ++_loadToken;
    _shuffleNext = null;
    _endListen(item, natural: _ended || preloaded || _crossfading);
    if (currentItem != null && currentItem != item && !back) _history.add(currentItem!);
    _played.add(item);
    current = selected = index;
    currentItem = item;
    _ended = false;
    notifyListeners();

    try {
      final info = await files.readTrack(item.path);
      if (token != _loadToken) return;
      _applyTags(item, info);
      unawaited(_makeThumb(info));
      final timed = parseTtml(info.ttml);
      _setLyrics(timed.kind == LyricKind.none ? parseLyrics(info.lrc) : timed);
      final level = await _levelFor(item.path, info);
      if (token != _loadToken) return;
      if (!preloaded) await player.load(item.path, fade: autoplay ? (fade ?? _skipFade) : 0, level: level ?? 1);
      if (token != _loadToken) return;
      if (level == null) _measureLater(item.path);
      if (info.duration <= 0 && player.duration > 0) item.duration = player.duration;
      if (position > 0) player.seek(position);
      await _showArt(info);
      if (token != _loadToken) return;
      unawaited(mediaSession?.setTrack(info, duration: item.duration > 0 ? item.duration : player.duration));
      _nowInfo = info;
      _nowStarted = DateTime.now().millisecondsSinceEpoch ~/ 1000 - position.round();
      _discordTrackPath = ''; // force sync on next check
      final listen = _listenFor(item);
      if (listen != null && autoplay) unawaited(scrobbler?.nowPlaying(listen));

      trackTitle = info.title;
      artistLine = [info.artist, info.album].where((part) => part.isNotEmpty).join(' — ');
      showEmpty = false;
      if (lyrics.kind == LyricKind.none && settings.onlineLyrics) _lookUpLyrics(item, token);
      persist();
      if (autoplay && !preloaded) await player.play();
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
      final chosen = _shuffleNext;
      if (chosen != null && pool.contains(chosen)) return queue.indexOf(chosen);
      final pick = pool[math.Random().nextInt(pool.length)];
      _shuffleNext = pick;
      return queue.indexOf(pick);
    }
    if (current + 1 < queue.length) return current + 1;
    return wrap ? 0 : -1;
  }

  void next() {
    final index = pickNext();
    if (index >= 0) unawaited(playIndex(index));
  }

  /// Goes to the track before this one (with shuffle on, the one heard before it). Only the first
  /// track, with nothing before it, starts over instead.
  void previous() {
    if (settings.shuffle) {
      while (_history.isNotEmpty) {
        final idx = queue.indexOf(_history.removeLast());
        if (idx >= 0) {
          unawaited(playIndex(idx, back: true));
          return;
        }
      }
      player.seek(0);
    } else if (current > 0) {
      unawaited(playIndex(current - 1));
    } else {
      player.seek(0);
    }
  }

  void _endListen(QueueItem next, {required bool natural}) {
    final leaving = currentItem;
    if (leaving != null && leaving != next && !_counted && !natural && _heard >= 2) {
      stats?.skipped(leaving);
      unawaited(stats?.save());
    }
    _heard = 0;
    _counted = false;
  }

  void _listen(double seconds) {
    final item = currentItem;
    if (item == null || player.paused || _counted) return;
    _heard += seconds * settings.rate;
    if (_heard < secondsToCount(player.duration)) return;
    _counted = true;
    stats?.played(item);
    unawaited(stats?.save());
    final listen = _listenFor(item);
    if (listen != null && (player.duration <= 0 || player.duration >= 30)) unawaited(scrobbler?.scrobble(listen));
  }

  Listen? _listenFor(QueueItem item) {
    final info = _nowInfo;
    if (info == null || info.path != item.path || info.artist.isEmpty) return null;
    return Listen(artist: info.artist, title: info.title, album: info.album, duration: player.duration, at: _nowStarted);
  }

  void applyConnections() {
    final s = settings;
    store.saveSettings(s);
    final wantDiscord = s.discord && s.discordAppId.isNotEmpty && isDesktop;
    if (!wantDiscord || _discord?.appId != s.discordAppId) {
      unawaited(_discord?.close());
      _discord = wantDiscord ? DiscordPresence(s.discordAppId) : null;
      _discordPlaying = null;
      _discordTrackPath = '';
    }
    final sc = scrobbler;
    if (sc != null) {
      sc.listenBrainzToken = s.listenBrainzToken;
      sc.lastFm = s.lastFmKey.isNotEmpty && s.lastFmSecret.isNotEmpty ? LastFm(s.lastFmKey, s.lastFmSecret) : null;
      sc.lastFmSession = s.lastFmSession;
      if (sc.enabled) unawaited(sc.flush());
    }
    connections.refresh();
  }

  /// Keeps Discord status synced across play/pause, track switches, seeks, and rate changes.
  void _syncDiscord() {
    final discord = _discord;
    final info = _nowInfo;
    if (discord == null) return;
    final playing = info != null && player.loaded && !player.paused;
    final pos = player.time;
    final path = info?.path ?? '';
    final jumped = playing && _discordLastPos >= 0 && (pos - (_discordLastPos + 0.25 * settings.rate)).abs() > 2.0;
    final unchanged = playing == _discordPlaying &&
        (!playing || (path == _discordTrackPath && settings.rate == _discordRate && !jumped));
    if (unchanged) {
      if (playing) _discordLastPos = pos;
      return;
    }
    _discordPlaying = playing;
    _discordTrackPath = path;
    _discordRate = settings.rate;
    _discordLastPos = playing ? pos : -1;
    unawaited(discord.set(playing
        ? listeningActivity(title: info.title, artist: info.artist, album: info.album, position: pos, duration: player.duration)
        : null));
  }

  Future<void> exportRecap() async {
    final history = stats;
    if (history == null) return;
    final now = DateTime.now();
    var recap = recapFor(history, monthKey(now));
    recap ??= recapFor(history, monthKey(DateTime(now.year, now.month - 1)));
    if (recap == null) {
      toast('nothing played yet: a play counts after half a track');
      return;
    }
    try {
      ui.Image? cover;
      if (recap.top.isNotEmpty) {
        final info = await files.readTrack(recap.top.first.$1).catchError((_) => TrackInfo(path: '', title: ''));
        if (info.cover != null) cover = await decodeImage(info.cover!.bytes);
      }
      final accent = Ui.accentFor(settings.theme);
      final bytes = await drawRecap(recap, cover, theme: settings.theme, accent: accent);
      cover?.dispose();
      final saved = await _saveBytes(bytes, 'ascii-music ${recap.month}', 'png', await picturesDir());
      if (saved != null) toast('saved ${baseName(saved)}');
    } catch (_) {
      toast('! could not make the recap');
    }
  }

  void _prepareGapless() {
    final wanted = settings.crossfade == 0 && settings.repeat != 'one' && sleepMode != 'track' && !player.paused;
    final index = wanted ? pickNext() : -1;
    final path = index >= 0 && queue[index] != currentItem ? queue[index].path : '';
    if (player.preparedNext.isNotEmpty && player.preparedNext != path) player.cancelNext();
    if (path.isEmpty || _preparing || player.preparedNext == path) return;
    final left = player.duration - player.time;
    if (left > 8 || left < 1) return;
    _preparing = true;
    unawaited(() async {
      final info = await files.readTrack(path);
      var level = await _levelFor(path, info);
      if (level == null) {
        final lufs = await loudness.measure(path);
        level = lufs == null ? 1 : linear(gainForLufs(lufs));
      }
      await player.prepareNext(path, level: level);
    }()
        .catchError((_) {})
        .whenComplete(() => _preparing = false));
  }

  void _onAdvanced(String path) {
    final index = queue.indexWhere((item) => item.path == path);
    if (index >= 0) unawaited(playIndex(index, preloaded: true));
  }

  void _onEnded() {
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

  String get connectionsSummary => [
        if (_discord != null) 'discord',
        if (settings.listenBrainzToken.isNotEmpty) 'listenbrainz',
        if (settings.lastFmSession.isNotEmpty) 'last.fm',
      ].join(', ');

  void _syncMedia() {
    final session = mediaSession;
    if (session == null) return;
    if (!player.loaded) {
      session.clear();
      return;
    }
    session.setState(playing: !player.paused, position: player.time, hasNext: pickNext() >= 0, rate: settings.rate);
  }

  void togglePlay() {
    // Play with nothing loaded starts the queue; play at the very end starts the track again.
    if (!player.loaded) {
      if (queue.isNotEmpty) unawaited(playIndex(current >= 0 && current < queue.length ? current : 0));
      return;
    }
    if (player.paused && player.duration > 0 && player.time >= player.duration - 0.3) player.seek(0);
    if (_ended) _ended = false;
    player.toggle();
    notifyListeners();
  }

  // ---------- crossfade and sleep timer ----------

  void _crossfade() {
    final seconds = settings.crossfade;
    if (seconds == 0 || _crossfading || player.paused || settings.repeat == 'one' || sleepMode == 'track') return;
    final left = player.duration - player.time;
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

  Future<String?> _saveBytes(Uint8List bytes, String name, String extension, String folder) =>
      dialogs.saveBytes(title: 'Save as', fileName: '${files.fileSafe(name, 'ascii-art')}.$extension', bytes: bytes, extensions: [extension], initialDirectory: folder);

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

  // ---------- panels & plugins ----------

  void closePanels() {
    for (final panel in panels) {
      if (panel.isOpen) panel.close();
    }
    rootFocus.requestFocus();
  }

  void show(void Function() open) {
    // Remember the menu a box was opened from, so the back gesture can return to it.
    final from = [menu, settingsMenu].where((m) => m.isOpen).firstOrNull;
    _backTo = from?.open;
    closePanels();
    open();
    notifyListeners();
  }

  void Function()? _backTo;

  /// The phone's back gesture over an open box: escape it, and return to the menu it came from.
  void backFromPanel() {
    final returnTo = _backTo;
    // In the setup guide back is a step back; only on its first page does it leave.
    handleKey(Keypress(tour.isOpen && tour.step > 0 ? 'Backspace' : 'Escape'));
    if (!anyPanelOpen && returnTo != null) {
      _backTo = null;
      returnTo();
      notifyListeners();
    }
  }

  bool get anyPanelOpen => panels.any((panel) => panel.isOpen);

  void refreshPlugins() {
    final (nextMenu, nextSettings) = buildAppMenus(this);
    menu.replaceSections(nextMenu.sections);
    settingsMenu.replaceSections(nextSettings.sections);
    nextMenu.dispose();
    nextSettings.dispose();
    if (PluginRegistry.activeForCapability('spotify-playlists') != null) {
      unawaited(spotifyPanel.loadSavedSession());
    }
    onlinePanel.refresh();
    playlists.refresh();
    pluginsPanel.refresh();
    notifyListeners();
  }

  /// Opens the in-app WebView on desktop or mobile to log into Spotify / capture live playlist data.
  Future<SpotifySession?> runSpotifyWebView(
    PluginPack plugin,
    SpotifySession current, {
    String? targetUrl,
    String? targetUri,
    bool silent = false,
  }) async {
    if (isDesktop) {
      return runDesktopSpotifyWebView(
        plugin: plugin,
        current: current,
        targetUrl: targetUrl,
        targetUri: targetUri,
        silent: silent,
      );
    }
    final req = SpotifyMobileWebRequest(
      url: targetUrl ?? (plugin.loginUrl.isNotEmpty ? plugin.loginUrl : 'https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F'),
      session: SpotifySession(
        accessToken: current.accessToken,
        clientToken: current.clientToken,
        expiresAtMs: current.expiresAtMs,
        displayName: current.displayName,
        hashes: {...current.hashes},
        playlists: [...current.playlists],
        cachedTracks: {...current.cachedTracks},
      ),
      targetUri: targetUri,
    );
    mobileWebRequest.value = req;
    try {
      return await req.completer.future;
    } finally {
      if (mobileWebRequest.value == req) mobileWebRequest.value = null;
    }
  }

  // ---------- yt-dlp and ffmpeg ----------

  void _toolsProgress(String text) {
    installNote = text;
    if (text.isNotEmpty) toast(text);
    onlinePanel.note(text);
    playlists.note(text);
    tour.refresh();
  }

  Future<bool>? _installing;

  Future<bool> installTools({bool update = false}) => _installing ??= _installTools(update: update).whenComplete(() => _installing = null);

  Future<bool> _installTools({bool update = false}) async {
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

  Future<T> withTools<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on FriendlyError catch (error) {
      if (error.code != 'MISSING' || !await installTools()) rethrow;
      return work();
    }
  }

  Future<String> fetchTrack(OnlineTrack track, {String folder = '', void Function(String)? progress}) =>
      withTools(() => online.downloadOnline(track, folders.download, withLyrics: settings.fetchLyrics, folder: folder, progress: progress));

  /// Whether online search can fetch yet: yt-dlp (and on a computer, ffmpeg) is in place.
  bool get onlineReady => toolsReady;

  /// Sets up online mode from the online box's button: downloads yt-dlp and ffmpeg on a computer;
  /// on a phone asks for storage, makes the download folder, unpacks the online engine and
  /// downloads the latest yt-dlp into it. [report] tells how it goes.
  Future<bool> setUpOnline(void Function(String) report) async {
    if (!Platform.isAndroid) {
      report('Downloading yt-dlp and ffmpeg. This takes a minute…');
      final ok = await installTools();
      report(ok ? 'Online mode is ready. Search for a song.' : '! $installNote');
      return ok;
    }
    try {
      report('Asking for leave to save music…');
      if (!await storageAccess()) {
        report('! Online mode needs leave to save music. Allow it in the phone settings, then try again.');
        return false;
      }
      unawaited(Permission.notification.request().then((_) {}, onError: (_) {}));
      await Directory(folders.download).create(recursive: true);
      await tools.installTools(report, update: false);
      tools_ = await tools.checkTools();
      settingsMenu.refresh();
      if (!toolsReady) {
        report('! Setup did not finish. Try again.');
        return false;
      }
      report('Online mode is ready. Search for a song.');
      return true;
    } catch (error) {
      report('! ${errorText(error)}');
      return false;
    }
  }

  Future<void> fetchMany(
    List<OnlineTrack> tracks,
    String folder, {
    required void Function(int index, String? path, Object? error) onTrack,
    bool Function()? stop,
  }) async {
    await runPool(tracks.length, settings.parallelFetches, stop: stop, (n) async {
      try {
        onTrack(n, await fetchTrack(tracks[n], folder: folder), null);
      } catch (error) {
        onTrack(n, null, error);
      }
    });
  }

  // ---------- updates ----------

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
      if (!settings.setupDone && !toolsReady && isDesktop) unawaited(installTools());
    }));
  }

  // ---------- menus ----------

  Future<void> openFiles() async {
    await storageAccess();
    final mobile = Platform.isIOS || Platform.isAndroid;
    final paths = await dialogs.pickFilePaths(
      title: 'Open music',
      type: mobile ? FileType.audio : FileType.custom,
      extensions: mobile ? null : files.audioExtensions,
    );
    if (paths.isNotEmpty) await addPaths(await files.expandPaths(paths), playExisting: true);
  }

  Future<void> openFolder() async {
    final chosen = await _pickFolder('Open a folder', '');
    if (chosen != null) await addPaths(await files.expandPaths([chosen]), playExisting: true);
  }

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
    final keep = settings;
    settings.resetTo(Settings()
      ..setupDone = true
      ..discordAppId = keep.discordAppId
      ..listenBrainzToken = keep.listenBrainzToken
      ..lastFmKey = keep.lastFmKey
      ..lastFmSecret = keep.lastFmSecret
      ..lastFmSession = keep.lastFmSession
      ..lastFmUser = keep.lastFmUser);
    applyConnections();
    setSleep('off');
    applySettings();
    toast('settings reset');
  }

  void _initPanels() {
    help = HelpPanel(this);
    tour = Tour(this);
    about = About(this);
    onlinePanel = OnlinePanel(this);
    equalizer = Equalizer(this);
    playlists = Playlists(this);
    library = Library(this);
    connections = Connections(this);
    themes = ThemesPanel(this);
    pluginsPanel = PluginsPanel(this);
    spotifyPanel = SpotifyPanel(this);
    final (builtMenu, builtSettings) = buildAppMenus(this);
    menu = builtMenu;
    settingsMenu = builtSettings;
    panels = [
      help,
      tour,
      about,
      onlinePanel,
      equalizer,
      playlists,
      library,
      connections,
      themes,
      pluginsPanel,
      spotifyPanel,
      settingsMenu,
      menu,
    ];
    for (final panel in panels) {
      (panel as ChangeNotifier).addListener(notifyListeners);
    }
  }

  static String trimRate(double value) => value == value.roundToDouble() ? '${value.round()}' : '$value';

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

  bool handleKey(Keypress key) {
    if (handleCtrlShortcut(this, key)) return true;
    if (Keypress.modified) return false;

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
        if (shift) {
          if (!mini) show(pluginsPanel.open);
        } else {
          previous();
        }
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
        if (shift) {
          show(themes.open);
        } else {
          cycleTheme();
        }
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
    _started = true;
    _initPanels();

    final data = await appDataDir();
    final creds = CredentialStore(File(p.join(data, 'credentials.json')));
    await creds.loadInto(settings);
    store.attachCredentials(creds);

    themeStore = ThemeStore(Directory(p.join(data, 'themes')));
    marketplace = Marketplace(File(p.join(data, 'marketplace-cache.json')));
    await themeStore.load();

    pluginStore = PluginStore(Directory(p.join(data, 'plugins')));
    pluginMarketplace = PluginMarketplace(File(p.join(data, 'marketplace-plugins-cache.json')));
    await pluginStore.load();
    pluginStoreReady = true;
    refreshPlugins();

    view.setTheme(settings.theme);
    notifyListeners();
    final history = PlayStats(File(p.join(data, 'stats.json')));
    await history.load();
    stats = history;
    scrobbler = Scrobbler(File(p.join(data, 'scrobbles.json')));
    applyConnections();

    player.onEnded.listen((_) => _onEnded());
    player.onAdvanced.listen(_onAdvanced);
    player.onPause.listen((_) => persist());
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      _updateSleep();
      _crossfade();
      _prepareGapless();
      _listen(0.25);
      _syncDiscord();
      _syncMedia();
    });
    unawaited(MediaSession.start(MediaCommands(
      play: () {
        if (player.paused) togglePlay();
      },
      pause: () {
        if (!player.paused) togglePlay();
      },
      next: next,
      previous: previous,
      seek: (seconds) {
        player.seek(seconds);
        notifyListeners();
      },
      playing: () => player.playing,
    )).then((session) => mediaSession = session));
    _persistTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (player.playing) persist();
    });

    applySettings();

    final session = store.loadSession();
    queue.addAll(session.queue);
    notifyListeners();

    // Pre-hydrate session queue tags from cached library index instead of spawning an isolate per track.
    final cachedLibrary = await files.scanLibrary().catchError((_) => <LibraryTrack>[]);
    final cachedMap = {for (final track in cachedLibrary) track.path: track};
    unawaited(_fillTags(session.queue, cached: cachedMap));

    final opened = await files.expandPaths(initialPaths);
    await addPaths(opened, playExisting: true);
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
      unawaited(
        tools.checkTools().then((result) {
          tools_ = result;
          settingsMenu.refresh();
        }),
      );
    }
    if (settings.autoUpdate) unawaited(checkForUpdates(false));
  }

  /// Minimal initialization for controller unit tests without starting platform services/timers.
  void initForTest() {
    if (_started) return;
    _started = true;
    _initPanels();
  }

  @override
  void dispose() {
    persist();
    _tick?.cancel();
    _persistTimer?.cancel();
    _toastTimer?.cancel();
    _peekTimer?.cancel();
    _resetTimer?.cancel();
    unawaited(_discord?.close());
    recorder.dispose();
    downloads.dispose();
    _disposeThumbs();
    queueSearch.dispose();
    queueSearchFocus.dispose();
    rootFocus.dispose();
    queueScroll.dispose();
    toastNotifier.dispose();
    mobileWebRequest.dispose();
    if (_started) {
      for (final panel in panels) {
        (panel as ChangeNotifier).dispose();
      }
    }
    view.dispose();
    super.dispose();
  }
}

class _Signal extends ChangeNotifier {
  void ping() => notifyListeners();
}
