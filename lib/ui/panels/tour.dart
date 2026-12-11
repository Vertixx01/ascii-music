import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../../services/paths.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

class TourAction {
  const TourAction(this.key, this.label, this.run, {this.value});
  final String key;
  final String label;
  final String Function()? value;
  final FutureOr<void> Function() run;
}

class TourStep {
  const TourStep({required this.title, required this.text, this.facts, this.keys, this.note, this.actions = const []});
  final String title;
  final List<String> Function() text;
  final List<(String, String)> Function()? facts;
  final List<(String, String)>? keys;
  final String? note;
  final List<TourAction> actions;
}

/// The setup guide: a few steps in one box, one key or tap each.
class Tour extends PanelModel {
  Tour(this.app) {
    steps = [
      TourStep(
        title: 'Welcome to ascii-music',
        text: () => [
          'It plays your music files and draws each cover as letters that move with the sound.',
          '${isDesktop ? 'Five' : 'Four'} short steps set it up. Everything here can be changed later under settings (${Ui.touch ? 'in the menu' : 'press , at any time'}).',
        ],
      ),
      TourStep(
        title: 'Where is your music?',
        text: () => [
          'Pick the folder you keep music in. It is loaded into the queue every time the app starts, and it is what the library${Ui.touch ? '' : ' (j)'} shows.',
          'You can skip this and open files or folders as you go.',
        ],
        actions: [TourAction('c', 'choose the music folder', app.chooseMusicFolder, value: () => app.folderName(app.folders.music))],
      ),
      // Phones cannot fetch (no yt-dlp or ffmpeg there), so they have no use for this step.
      if (isDesktop)
      TourStep(
        title: 'Where should fetched tracks go?',
        text: () => [
          'Online search${Ui.touch ? '' : ' (d)'} saves what it fetches as MP3 files in this folder, with a lyrics folder inside it.',
          if (isDesktop)
            'It needs two programs. If this computer has neither, the app downloads the official builds into its own folder (about 150 MB, once).'
          else
            'Fetching needs yt-dlp and ffmpeg, which only run on Windows, macOS and Linux. Search still works here.',
          if (app.installNote.isNotEmpty) app.installNote,
        ],
        facts: isDesktop
            ? () => [
                  ('yt-dlp', app.tools_ == null ? 'looking…' : app.found(app.tools_!.ytDlp)),
                  ('ffmpeg', app.tools_ == null ? 'looking…' : app.found(app.tools_!.ffmpeg)),
                ]
            : null,
        actions: [
          TourAction('c', 'choose the download folder', app.chooseDownloadFolder, value: () => app.folderName(app.folders.download)),
          if (isDesktop)
            TourAction('i', 'install what is missing now', () => app.toolsReady ? null : app.installTools(), value: () => app.toolsReady ? 'nothing missing' : ''),
        ],
      ),
      TourStep(
        title: 'How should it look?',
        text: () => [
          'Try the choices: the window behind this box changes as you press.',
          'More themes and plugins (including Spotify login) are under shift t and shift p once the guide is done.',
        ],
        actions: [
          TourAction('w', 'window style', () => app.cycleLook(), value: () => app.settings.look),
          TourAction('t', 'colour theme', () => app.cycleTheme(), value: () => app.settings.theme),
          TourAction('v', 'visual mode', () => app.cycleVisual(), value: () => app.settings.visual),
        ],
      ),
      TourStep(
        title: 'Look up missing lyrics online?',
        text: () => [
          'Lyrics are read from the track itself, or from a .lrc or .ttml file with the same name.',
          "When a track has none, the app can ask lrclib.net. That sends the track's title, artist, album and length to that service, and nothing else. It is off unless you turn it on.",
        ],
        actions: [TourAction(' ', 'find lyrics online', app.toggleOnlineLyrics, value: () => onOff(app.settings.onlineLyrics))],
      ),
      if (Ui.touch)
        const TourStep(
          title: 'Getting around',
          text: _none,
          keys: [
            ('double tap', 'play or pause'),
            ('swipe left', 'next track'),
            ('swipe right', 'previous track'),
            ('swipe up', 'queue'),
            ('swipe down', 'lyrics'),
            ('hold', 'menu'),
            ('back', 'close what is open'),
          ],
          note: 'All of these are on the art. "gestures" in the menu lists the rest.',
        )
      else
      const TourStep(
        title: 'Ten keys worth knowing',
        text: _none,
        keys: [
          ('space', 'play or pause'),
          ('n  p', 'next, previous'),
          ('o', 'open files'),
          ('d', 'search online'),
          ('l', 'queue'),
          ('j', 'library'),
          ('y', 'lyrics'),
          ('k', 'cinema view'),
          ('q', 'equalizer'),
          ('tab', 'menu'),
        ],
        note: 'Press ? for the full list. Enter closes this guide.',
      ),
    ];
  }

  static List<String> _none() => const [];

  final AppController app;
  late final List<TourStep> steps;
  int step = 0;

  @override
  void onOpen() => step = 0;

  @override
  void onClose() {
    if (app.settings.setupDone) return;
    app.settings.setupDone = true;
    app.applySettings();
  }

  void nextStep() {
    if (step + 1 < steps.length) {
      step++;
      notifyListeners();
    } else {
      close();
    }
  }

  void prevStep() {
    if (step > 0) {
      step--;
      notifyListeners();
    }
  }

  void run(TourAction action) {
    unawaited(Future.sync(action.run).catchError((_) {}).whenComplete(refresh));
  }

  @override
  bool handleKey(Keypress key) {
    final actions = steps[step].actions;
    final hit = actions.where((candidate) => candidate.key == key.of).firstOrNull;
    if (hit != null) {
      run(hit);
    } else if (key.key == 'Enter' || key.key == 'ArrowRight') {
      nextStep();
    } else if (key.key == 'ArrowLeft' || key.key == 'Backspace') {
      prevStep();
    } else if (key.key == 'Escape') {
      close();
    }
    return true;
  }
}

class TourBox extends StatelessWidget {
  const TourBox(this.tour, {super.key});
  final Tour tour;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final step = tour.steps[tour.step];
    final isLast = tour.step + 1 >= tour.steps.length;
    const gap = SizedBox(height: 9);
    final parts = <Widget>[
      Txt(step.title, color: c.bright, ellipsis: false),
      gap,
      for (final paragraph in step.text()) ...[Txt(paragraph, ellipsis: false), gap],
    ];
    final facts = step.facts?.call() ?? [];
    for (final (name, finding) in facts) {
      parts.add(Row(children: [
        SizedBox(width: 6.5 * Ui.ch),
        ConstrainedBox(constraints: BoxConstraints(minWidth: 5 * Ui.ch), child: Txt(name, color: c.bright, ellipsis: false)),
        SizedBox(width: 1.5 * Ui.ch),
        Txt(finding, color: finding == 'found' ? palette.accent : c.dim),
      ]));
    }
    if (facts.isNotEmpty && step.actions.isNotEmpty) parts.add(gap);
    final keys = step.keys;
    if (keys != null) {
      final rows = <Widget>[];
      for (var n = 0; n < keys.length; n += 2) {
        rows.add(Row(children: [
          for (final (key, what) in keys.skip(n).take(2)) ...[
            SizedBox(width: 7 * Ui.ch, child: Txt(key, color: palette.accent)),
            Expanded(child: Txt(what)),
          ],
        ]));
      }
      parts.addAll([...rows, gap]);
    }
    for (final action in step.actions) {
      final value = action.value?.call() ?? '';
      parts.add(_Wide(Hover(
        onTap: () => tour.run(action),
        padding: EdgeInsets.symmetric(horizontal: Ui.ch),
        child: Row(children: [
          ConstrainedBox(constraints: BoxConstraints(minWidth: (Ui.touch ? 2 : 5) * Ui.ch), child: Txt(Ui.touch ? '>' : (action.key == ' ' ? 'space' : action.key), color: palette.accent, ellipsis: false)),
          SizedBox(width: 1.5 * Ui.ch),
          Expanded(child: Txt(action.label)),
          if (value.isNotEmpty) ...[SizedBox(width: 1.5 * Ui.ch), Txt(value, color: palette.accent, ellipsis: false)],
        ]),
      )));
    }
    if (step.note != null) parts.addAll([gap, Txt(step.note!, color: c.dim, ellipsis: false)]);

    return BoxFrame(title: 'setup ${tour.step + 1}/${tour.steps.length}', widthCh: 64, children: [
      Flexible(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(Ui.ch, 12, Ui.ch, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final part in parts) part is _Wide ? part.child : Padding(padding: EdgeInsets.symmetric(horizontal: Ui.ch), child: Align(alignment: Alignment.centerLeft, child: part))],
          ),
        ),
      ),
      ActionBar([
        ActionButton(isLast ? 'finish' : 'next', keyName: 'enter', primary: true, onTap: tour.nextStep),
        ActionButton('back', keyName: '←', enabled: tour.step > 0, onTap: tour.prevStep),
        ActionButton('skip', keyName: 'esc', onTap: tour.close),
      ]),
    ]);
  }
}

class _Wide extends StatelessWidget {
  const _Wide(this.child);
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
