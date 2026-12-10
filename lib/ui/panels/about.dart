import 'dart:io';

import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../services/files.dart' show appVersion;
import '../../services/updater.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

/// The app's mark, a beamed pair of notes, in the characters the player draws covers with.
const _mark = [
  '......................::..',
  '............::::+++#####..',
  '........:###############..',
  '........:########++++###..',
  '........:###::......:###..',
  '........:###:.......:###..',
  '........:###:.......:###..',
  '........:###:..:+++:+###..',
  '...::::::###:.##########..',
  '..##########:.########+...',
  '..########+....:+####+:...',
  '...+######:...............',
  '......::..................',
];

/// Amber to pink to ice, left to right: the same run of colour as the icon.
const _stops = [Color(0xffffb03c), Color(0xffff5c8a), Color(0xff6ecdff)];

Color _colourAt(double t) {
  final at = t.clamp(0.0, 1.0) * (_stops.length - 1);
  final n = at.floor().clamp(0, _stops.length - 2);
  return Color.lerp(_stops[n], _stops[n + 1], at - n)!;
}

/// Who made the app, which version this is, and whether a newer one is out.
class About extends PanelModel {
  About(this.app);
  final AppController app;

  @override
  bool handleKey(Keypress key) {
    switch (key.of) {
      case 'u':
        app.checkForUpdates(true);
      case 'o':
        if (app.update.phase == UpdatePhase.available) app.openRelease();
      default:
        close();
    }
    return true;
  }
}

class AboutBox extends StatelessWidget {
  const AboutBox(this.about, {super.key});
  final About about;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final state = about.app.update;
    final note = state.note.isNotEmpty
        ? state.note
        : state.phase == UpdatePhase.available
            ? (Ui.touch ? 'Tap open release page to download it.' : 'Press o to open the release page and download it.')
            : '';

    final mark = Text.rich(
      TextSpan(children: [
        for (final row in _mark) ...[
          for (var n = 0; n < row.length; n++)
            TextSpan(text: row[n], style: Ui.text(color: row[n] == '.' ? c.rule : _colourAt(n / (row.length - 1)), height: 15)),
          TextSpan(text: '\n', style: Ui.text(height: 15)),
        ],
      ]),
      softWrap: false,
    );

    Widget para(Widget child) => Padding(padding: const EdgeInsets.only(bottom: 9), child: child);

    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      para(Text.rich(TextSpan(children: [
        TextSpan(text: 'ascii-music ', style: Ui.text(color: c.bright)),
        TextSpan(text: appVersion, style: Ui.text(color: c.dim)),
      ]))),
      para(const Txt('A music player for people who like terminals. It draws the cover of what is playing in coloured characters that move with the sound.', ellipsis: false)),
      para(Text.rich(TextSpan(children: [
        TextSpan(text: 'made by vertixx with ', style: Ui.text(color: c.bright)),
        TextSpan(text: '❤', style: Ui.text(color: c.heart)),
      ]))),
      para(Text.rich(TextSpan(children: [
        TextSpan(text: 'updates: ', style: Ui.text(color: c.fg)),
        TextSpan(text: updateText(state), style: Ui.text(color: palette.accent)),
      ]))),
      if (note.isNotEmpty) para(Txt(note, color: c.dim, ellipsis: false)),
      para(Txt('Reads tags with audio_metadata_reader. Online search and fetch use yt-dlp and ffmpeg; lyrics lookups use lrclib.net.', color: c.dim, ellipsis: false)),
      Txt('Flutter, Dart ${Platform.version.split(' ').first}, ${Platform.operatingSystem}', color: c.dim, ellipsis: false),
    ]);

    return BoxFrame(title: 'about', widthCh: 72, children: [
      Flexible(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, 12, 2 * Ui.ch, 9),
          child: LayoutBuilder(builder: (context, constraints) {
            final markW = 26 * Ui.ch;
            final side = constraints.maxWidth - markW - 3 * Ui.ch;
            final textW = side >= 30 * Ui.ch ? side : constraints.maxWidth;
            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 3 * Ui.ch,
              runSpacing: 9,
              children: [mark, SizedBox(width: textW, child: text)],
            );
          }),
        ),
      ),
      ActionBar([
        ActionButton('check for updates', keyName: 'u', onTap: () => about.app.checkForUpdates(true)),
        if (state.phase == UpdatePhase.available) ActionButton('open release page', keyName: 'o', primary: true, onTap: about.app.openRelease),
        ActionButton('close', keyName: 'esc', onTap: about.close),
      ]),
    ]);
  }
}
