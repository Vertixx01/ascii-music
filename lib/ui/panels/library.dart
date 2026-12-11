import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../../art/ascii_view.dart';
import '../../core/models.dart';
import '../../services/files.dart' as files;
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

const _tile = 96.0;

class Album {
  Album(this.artist, this.title);
  final String artist;
  final String title;
  final tracks = <LibraryTrack>[];
  final key = GlobalKey();
  ui.Image? cover;
  String coverTheme = '';
  bool drawing = false;
}

/// Albums in the music folder, grouped by artist, each cover a small ASCII picture.
class Library extends PanelModel {
  Library(this.app);
  final AppController app;

  List<Album> albums = [];
  List<Album> shown = [];
  int selected = 0;
  int _scanToken = 0;
  bool scanning = false;
  String status = '';
  final input = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();

  final _waiting = <Album>[];
  bool _drawing = false;
  double dpr = 1;

  bool get hasFolder => app.folders.music.isNotEmpty;

  @override
  void onOpen() {
    input.clear();
    _filter();
    // On touch screens the keyboard would cover the albums: the filter waits for a tap.
    if (!Ui.touch) WidgetsBinding.instance.addPostFrameCallback((_) => focus.requestFocus());
    unawaited(scan());
  }

  @override
  void onClose() {
    focus.unfocus();
    _waiting.clear();
    app.rootFocus.requestFocus();
  }

  @override
  void dispose() {
    for (final album in albums) {
      album.cover?.dispose();
    }
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> scan() async {
    final token = ++_scanToken;
    if (!hasFolder) {
      for (final album in albums) {
        album.cover?.dispose();
      }
      albums = [];
      _filter();
      return;
    }
    scanning = albums.isEmpty;
    notifyListeners();
    await app.storageAccess();
    var tracks = <LibraryTrack>[];
    try {
      tracks = await files.scanLibrary();
    } catch (_) {}
    if (token != _scanToken) return;
    scanning = false;

    final old = {for (final album in albums) '${album.artist.toLowerCase()}\n${album.title.toLowerCase()}': album};
    final reusedKeys = <String>{};
    final byKey = <String, Album>{};
    for (final track in tracks) {
      final artist = track.albumArtist.isNotEmpty ? track.albumArtist : (track.artist.isNotEmpty ? track.artist : 'unknown artist');
      final title = track.album.isNotEmpty ? track.album : 'singles';
      final key = '${artist.toLowerCase()}\n${title.toLowerCase()}';
      final album = byKey.putIfAbsent(key, () {
        final kept = old[key];
        final fresh = Album(artist, title);
        if (kept != null) {
          reusedKeys.add(key);
          fresh.cover = kept.cover;
          fresh.coverTheme = kept.coverTheme;
        }
        return fresh;
      });
      album.tracks.add(track);
    }
    // Dispose cover textures for albums that disappeared from disk.
    old.forEach((key, album) {
      if (!reusedKeys.contains(key)) album.cover?.dispose();
    });

    albums = byKey.values.toList()
      ..sort((a, b) {
        final byArtist = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
        return byArtist != 0 ? byArtist : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    for (final album in albums) {
      if (album.tracks.every((track) => track.no > 0)) album.tracks.sort((a, b) => a.no.compareTo(b.no));
    }
    _filter();
  }

  void filterChanged() => _filter();

  void _filter() {
    final filter = input.text.trim().toLowerCase();
    shown = filter.isEmpty ? albums : albums.where((album) => '${album.artist} ${album.title}'.toLowerCase().contains(filter)).toList();
    selected = shown.isEmpty ? 0 : selected.clamp(0, shown.length - 1);
    _waiting.clear();
    final count = shown.fold(0, (total, album) => total + album.tracks.length);
    status = shown.isEmpty ? '' : '${plural(shown.length, 'album')}, ${plural(count, 'track')}';
    notifyListeners();
  }

  String get message {
    if (!hasFolder) return 'No music folder is set. ${Ui.touch ? 'Tap folder…' : 'Press enter or click folder…'} to choose the folder your music is in.';
    if (scanning) return 'Reading the music folder…';
    if (albums.isEmpty) return 'No audio files were found in the music folder.';
    if (shown.isEmpty) return 'No artist or album matches that.';
    return '';
  }

  void want(Album album) {
    if (album.drawing || (album.cover != null && album.coverTheme == app.settings.theme) || _waiting.contains(album)) return;
    _waiting.add(album);
    unawaited(_drawCovers());
  }

  Future<void> _drawCovers() async {
    if (_drawing) return;
    _drawing = true;
    while (_waiting.isNotEmpty) {
      final album = _waiting.removeAt(0);
      album.drawing = true;
      ui.Image? source;
      try {
        final info = await files.readTrack(album.tracks.first.path);
        if (info.cover != null) source = await decodeImage(info.cover!.bytes);
      } catch (_) {}
      source ??= await titleImage(album.title);
      final theme = app.settings.theme;
      final still = await drawStill(source, theme, _tile, dpr);
      source.dispose();
      album.cover?.dispose();
      album.cover = still;
      album.coverTheme = theme;
      album.drawing = false;
      if (isOpen) notifyListeners();
    }
    _drawing = false;
  }

  void select(int index) {
    if (index < 0 || index >= shown.length) return;
    selected = index;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => revealKey(shown[index].key));
  }

  int _vertical(int dir) {
    Offset? at(Album album) {
      final box = album.key.currentContext?.findRenderObject() as RenderBox?;
      return box != null && box.attached ? box.localToGlobal(Offset.zero) : null;
    }

    final from = selected < shown.length ? at(shown[selected]) : null;
    if (from == null) return -1;
    var best = -1;
    var bestRow = double.infinity;
    var bestAcross = double.infinity;
    for (var n = 0; n < shown.length; n++) {
      final rect = at(shown[n]);
      if (rect == null) continue;
      final down = (rect.dy - from.dy) * dir;
      if (down < 4) continue;
      final across = (rect.dx - from.dx).abs();
      if (down < bestRow - 4 || ((down - bestRow).abs() <= 4 && across < bestAcross)) {
        best = n;
        bestRow = down;
        bestAcross = across;
      }
    }
    if (best >= 0) return best;
    final artist = shown[selected].artist;
    if (dir > 0) return shown.indexWhere((album) => album.artist != artist, selected);
    var n = selected;
    while (n > 0 && shown[n].artist == artist) {
      n--;
    }
    return n == selected ? -1 : n;
  }

  void play(bool now) {
    if (selected >= shown.length) return;
    final album = shown[selected];
    unawaited(app.addTracks([for (final track in album.tracks) track.path], now));
    if (now) {
      close();
    } else {
      status = 'Added "${album.title}" to the queue.';
      notifyListeners();
    }
  }

  void tap(int n, bool shift) {
    selected = n;
    play(!shift);
  }

  void chooseFolder() => unawaited(app.chooseMusicFolder().then((_) => isOpen ? scan() : null));

  @override
  bool handleKey(Keypress key) {
    switch (key.key) {
      case 'Escape':
        close();
      case 'ArrowLeft' || 'ArrowRight':
        if (input.text.isNotEmpty) return false;
        select(selected + (key.key == 'ArrowRight' ? 1 : -1));
      case 'ArrowUp':
        select(_vertical(-1));
      case 'ArrowDown':
        select(_vertical(1));
      case 'Enter':
        if (!hasFolder) {
          chooseFolder();
        } else {
          play(!key.shift);
        }
      default:
        if (!focus.hasFocus) focus.requestFocus();
        return false;
    }
    return true;
  }
}

class LibraryBox extends StatelessWidget {
  const LibraryBox(this.library, {super.key});
  final Library library;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    library.dpr = MediaQuery.devicePixelRatioOf(context);
    final message = library.message;

    final shelves = <(String, List<int>)>[];
    for (var n = 0; n < library.shown.length; n++) {
      final artist = library.shown[n].artist;
      if (shelves.isEmpty || shelves.last.$1 != artist) shelves.add((artist, []));
      shelves.last.$2.add(n);
    }

    return BoxFrame(title: 'library', full: true, children: [
      SearchRow(
        prompt: '/',
        focusNode: library.focus,
        field: MonoField(
          controller: library.input,
          focusNode: library.focus,
          placeholder: 'type to filter by artist or album',
          onChanged: (_) => library.filterChanged(),
          onSubmitted: (_) => library.play(true),
        ),
      ),
      Expanded(
        child: message.isNotEmpty
            ? Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 9, horizontal: 2 * Ui.ch),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    ConstrainedBox(constraints: BoxConstraints(maxWidth: 60 * Ui.ch), child: Txt(message, color: c.dim, ellipsis: false)),
                    if (!library.hasFolder) ...[
                      const SizedBox(height: 12),
                      ActionButton('choose music folder', primary: true, onTap: library.chooseFolder),
                    ],
                  ]),
                ),
              )
            : ListView.builder(
                controller: library.scroll,
                padding: const EdgeInsets.only(bottom: 9),
                cacheExtent: 400,
                itemCount: shelves.length,
                itemBuilder: (context, s) {
                  final (artist, indexes) = shelves[s];
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Section(artist),
                    Padding(
                      padding: EdgeInsets.fromLTRB(2 * Ui.ch, 6, 2 * Ui.ch, 3),
                      child: Wrap(
                        spacing: Ui.ch,
                        runSpacing: 6,
                        children: [for (final n in indexes) _Tile(library, n)],
                      ),
                    ),
                  ]);
                },
              ),
      ),
      if (library.status.isNotEmpty)
        Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, 6, 2 * Ui.ch, 6),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.rule))),
          child: Txt(library.status, color: palette.accent),
        ),
      ActionBar([
        ActionButton('play album', keyName: 'enter', primary: true, enabled: library.shown.isNotEmpty, onTap: () => library.play(true)),
        ActionButton('add to queue', keyName: 'shift+enter', enabled: library.shown.isNotEmpty, onTap: () => library.play(false)),
        ActionButton('folder…', onTap: library.chooseFolder),
        ActionButton('close', keyName: 'esc', onTap: library.close),
      ]),
    ]);
  }
}

class _Tile extends StatefulWidget {
  _Tile(this.library, this.index) : super(key: library.shown[index].key);
  final Library library;
  final int index;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final album = library.shown[widget.index];
    library.want(album);
    final palette = Palette.of(context);
    final c = palette.colors;
    final selected = widget.index == library.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () => library.tap(widget.index, Keypress.shiftHeld),
        // On touch screens a long press selects, for "add to queue".
        onLongPress: Ui.touch ? () => library.select(widget.index) : null,
        child: Container(
          width: _tile + 2 * Ui.ch,
          padding: EdgeInsets.fromLTRB(Ui.ch, 6, Ui.ch, 3),
          color: selected ? palette.tint : (_hovered ? c.hover : null),
          foregroundDecoration: selected ? BoxDecoration(border: Border.all(color: palette.accent)) : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: _tile,
              height: _tile,
              margin: const EdgeInsets.only(bottom: 3),
              color: c.hover,
              child: album.cover == null ? null : RawImage(image: album.cover, width: _tile, height: _tile, fit: BoxFit.fill),
            ),
            Txt(album.title, color: selected ? c.bright : c.fg),
            Txt(plural(album.tracks.length, 'track'), color: c.dim),
          ]),
        ),
      ),
    );
  }
}
