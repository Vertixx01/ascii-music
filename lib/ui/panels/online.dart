import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/plugin_pack.dart';
import '../../services/files.dart' as files;
import '../../services/online.dart' as online;
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

/// Search YouTube Music, or paste a Spotify or YouTube link; fetch a match and play it.
class OnlinePanel extends PanelModel {
  OnlinePanel(this.app);
  final AppController app;

  final input = TextEditingController();
  final focus = FocusNode();
  List<OnlineTrack> results = [];
  int selected = 0;
  String status = '';

  String _query = '';
  String listName = '';
  bool _busy = false;
  bool _gettingAll = false;

  /// Tracks already fetched this session: track link to local file.
  final fetched = <String, String>{};
  final _rowKeys = <int, GlobalKey>{};

  GlobalKey rowKey(int n) => _rowKeys.putIfAbsent(n, GlobalKey.new);

  @override
  void open() {
    app.closePanels();
    super.open();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      focus.requestFocus();
      input.selection = TextSelection(baseOffset: 0, extentOffset: input.text.length);
    });
  }

  @override
  void onClose() {
    focus.unfocus();
    app.rootFocus.requestFocus();
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void note(String text) {
    if (text.isNotEmpty && isOpen) _status(text);
  }

  void _status(String text) {
    status = text;
    notifyListeners();
  }

  void _select(int n) {
    selected = n;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => revealKey(rowKey(n)));
  }

  /// Loads tracks supplied by an external source such as the Spotify Library plugin.
  void loadExternalList(String name, List<OnlineTrack> tracks, {String queryHint = ''}) {
    listName = name;
    results = tracks;
    selected = 0;
    _query = queryHint;
    if (queryHint.isNotEmpty) input.text = queryHint;
    status = '${tracks.length} tracks from "$name". Shift+Enter or Get All downloads them into a folder of that name.';
    notifyListeners();
  }

  Future<void> search() async {
    final query = input.text.trim();
    if (query.isEmpty || _busy || _gettingAll) return;
    _busy = true;
    _status('Searching…');
    try {
      listName = '';
      if (RegExp(r'open\.spotify\.com/(.*/)?(playlist|album)/').hasMatch(query)) {
        final list = await online.listOnline(query);
        results = list.tracks;
        listName = list.tracks.isEmpty ? '' : (list.name.isNotEmpty ? list.name : 'spotify playlist');
      } else {
        results = await online.searchOnline(query);
      }
      status = results.isEmpty
          ? 'Nothing found. Try the title and the artist together.'
          : results.length > 1 && query.startsWith('https:')
              ? '${results.length} tracks${listName.isNotEmpty ? ' from "$listName"' : ''}. Shift+Enter gets them all${listName.isNotEmpty ? ' into a folder of that name' : ''}.'
              : '';
    } catch (error) {
      results = [];
      status = errorText(error);
    }
    _query = query;
    _busy = false;
    _select(0);
  }

  Future<void> get() async {
    if (selected >= results.length || _busy || _gettingAll) return;
    final track = results[selected];
    var file = fetched[track.url];
    if (file == null) {
      _busy = true;
      _status('Getting "${track.title}". This can take a minute…');
      try {
        file = await app.fetchTrack(track, listName);
      } catch (error) {
        _busy = false;
        _status(errorText(error));
        return;
      }
      fetched[track.url] = file;
      _busy = false;
      _status('');
    }
    await app.addPaths([file], playExisting: true);
    close();
  }

  Future<void> getAll() async {
    if (results.isEmpty || _busy || _gettingAll) return;
    final tracks = List<OnlineTrack>.from(results);
    final folder = listName;
    final total = tracks.length;
    final progress = app.startDownload(folder.isNotEmpty ? folder : 'search results', total);
    if (progress == null) {
      _status('A playlist is already downloading; see the top right.');
      return;
    }
    _gettingAll = true;
    try {
      final files_ = List<String?>.filled(total, null);
      final finished = List<bool>.filled(total, false);
      var queued = 0;
      var done = 0;
      var failed = 0;
      final at = app.settings.parallelFetches;
      _status('Getting $total tracks${folder.isNotEmpty ? ' into "$folder"' : ''}, $at at a time. This keeps going if you close the box.');

      Future<void> flush() async {
        while (queued < total && finished[queued]) {
          final file = files_[queued++];
          if (file != null) await app.addPaths([file]);
        }
      }

      var flushing = Future<void>.value();
      await app.fetchMany(
        tracks,
        folder,
        stop: () => progress.stopping,
        onTrack: (n, file, error) {
          done++;
          finished[n] = true;
          if (file != null) {
            files_[n] = file;
            fetched[tracks[n].url] = file;
          } else {
            failed++;
          }
          flushing = flushing.then((_) => flush());
          app.downloadStep(tracks[n].title, ok: file != null);
          _status('Got $done of $total, $at at a time: ${tracks[n].title}');
        },
      );
      await flushing;
      for (var n = queued; n < total; n++) {
        if (files_[n] != null) await app.addPaths([files_[n]!]);
      }

      var where = '';
      final items = [
        for (var n = 0; n < total; n++)
          if (files_[n] != null) QueueItem(path: files_[n]!, title: tracks[n].title, artist: tracks[n].artist, duration: tracks[n].duration),
      ];
      if (folder.isNotEmpty && items.isNotEmpty) {
        app.playlists.keep(folder, items);
        try {
          await files.savePlaylistFile(folder, items);
          where = ' in the folder "$folder", and saved as a playlist';
        } catch (_) {}
      }
      final got = files_.whereType<String>().length;
      final left = total - got - failed;
      _status([
        '${progress.stopping ? 'Stopped' : 'Done'}: $got of $total added to the queue$where.',
        if (failed > 0) '$failed could not be fetched.',
        if (left > 0) '$left not fetched yet; get all again to fetch the rest.',
      ].join(' '));
    } finally {
      _gettingAll = false;
      app.finishDownload();
    }
  }

  void tap(int n) {
    _select(n);
    unawaited(get());
  }

  void submitInput() {
    if (input.text.trim() != _query) {
      unawaited(search());
    } else {
      unawaited(get());
    }
  }

  @override
  bool handleKey(Keypress key) {
    switch (key.key) {
      case 'Escape':
        close();
      case 'ArrowDown' || 'ArrowUp':
        if (results.isNotEmpty) _select((selected + (key.key == 'ArrowDown' ? 1 : -1) + results.length) % results.length);
      case 'Enter':
        if (input.text.trim() != _query) {
          unawaited(search());
        } else if (key.shift) {
          unawaited(getAll());
        } else {
          unawaited(get());
        }
      default:
        if (!focus.hasFocus) focus.requestFocus();
        return false;
    }
    return true;
  }
}

class OnlineBox extends StatelessWidget {
  const OnlineBox(this.panel, {super.key});
  final OnlinePanel panel;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final hasSpotify = PluginRegistry.activeForCapability('spotify-playlists') != null;
    return BoxFrame(title: 'online', widthCh: 88, children: [
      SearchRow(
        prompt: '>',
        focusNode: panel.focus,
        field: MonoField(
          controller: panel.input,
          focusNode: panel.focus,
          placeholder: 'song and artist, or a Spotify or YouTube link',
          onSubmitted: (_) => panel.submitInput(),
        ),
        trailing: ActionButton('search', onTap: () => unawaited(panel.search())),
      ),
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Ui.row * 4 + 12, maxHeight: Ui.row * 16),
          child: panel.results.isEmpty
              ? const SizedBox(height: Ui.row * 4 + 12)
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: panel.results.length,
                  itemExtent: Ui.row,
                  itemBuilder: (context, n) {
                    final track = panel.results[n];
                    final saved = panel.fetched.containsKey(track.url);
                    final selected = n == panel.selected;
                    final extra = [track.artist, track.album].where((text) => text.isNotEmpty).map((text) => '  $text').join();
                    return Hover(
                      key: panel.rowKey(n),
                      selected: selected,
                      onTap: () => panel.tap(n),
                      padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                      child: Row(children: [
                        Txt('${n + 1}'.padLeft(panel.results.length >= 100 ? 3 : 2, '0'), color: c.dim, ellipsis: false),
                        SizedBox(width: 1.5 * Ui.ch),
                        Expanded(
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(text: track.title, style: Ui.text(color: selected ? c.bright : c.fg)),
                              TextSpan(text: extra, style: Ui.text(color: c.dim)),
                            ]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SizedBox(width: 1.5 * Ui.ch),
                        Txt(saved ? 'saved' : clockTime(track.duration), color: saved ? palette.accent : (selected ? c.bright : c.fg), ellipsis: false),
                      ]),
                    );
                  },
                ),
        ),
      ),
      StatusLine(panel.status),
      ActionBar([
        ActionButton('get & play', keyName: 'enter', primary: true, enabled: panel.results.isNotEmpty, onTap: () => unawaited(panel.get())),
        ActionButton('get all', keyName: 'shift+enter', enabled: panel.results.length > 1, onTap: () => unawaited(panel.getAll())),
        ActionButton(
          hasSpotify ? 'my spotify' : 'spotify plugin',
          onTap: () => panel.app.show(hasSpotify ? panel.app.spotifyPanel.open : panel.app.pluginsPanel.open),
        ),
        ActionButton('close', keyName: 'esc', onTap: panel.close),
      ]),
    ]);
  }
}
