import 'package:flutter/widgets.dart';

import '../../app/controller.dart';
import '../../core/settings.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

final _labels = [for (final hz in eqBands) hz >= 1000 ? '${hz ~/ 1000}k' : '$hz'];

/// One text row per 2 dB; a half block shows the odd decibel in between.
const _rowDb = 2;
const _column = 6;
const _graphRow = 15.0;

String _signed(int db) => db > 0 ? '+$db' : '$db';
String _centred(String text) => text.padLeft(((_column + text.length) / 2).ceil()).padRight(_column);

/// The preset whose gains match, or "custom".
String presetFor(List<int> gains) {
  for (final entry in eqPresets.entries) {
    var same = true;
    for (var n = 0; n < entry.value.length; n++) {
      if (entry.value[n] != gains[n]) same = false;
    }
    if (same) return entry.key;
  }
  return 'custom';
}

/// Moves to the next preset, skipping "custom" (which is only ever reached by hand).
void stepPreset(Settings settings, int dir) {
  final names = eqPresets.keys.toList();
  final at = names.indexOf(settings.eqPreset);
  final next = names[at < 0 ? 0 : (at + dir + names.length) % names.length];
  settings.eqPreset = next;
  settings.eqGains = [...eqPresets[next]!];
}

/// Eight bands drawn as columns of block characters around a zero line.
class Equalizer extends PanelModel {
  Equalizer(this.app);
  final AppController app;
  int band = 0;

  Settings get _settings => app.settings;

  void pick(int n, [int? db]) {
    band = n;
    if (db != null) {
      set(db);
    } else {
      notifyListeners();
    }
  }

  void set(int db) {
    _settings.eqGains[band] = db.clamp(-eqMaxDb, eqMaxDb);
    _settings.eqPreset = presetFor(_settings.eqGains);
    app.applySettings();
    notifyListeners();
  }

  @override
  bool handleKey(Keypress key) {
    final gain = _settings.eqGains[band];
    switch (key.of) {
      case 'ArrowLeft':
        band = (band + eqBands.length - 1) % eqBands.length;
        notifyListeners();
      case 'ArrowRight':
        band = (band + 1) % eqBands.length;
        notifyListeners();
      case 'ArrowUp':
        set(gain + 1);
      case 'ArrowDown':
        set(gain - 1);
      case 'p':
        stepPreset(_settings, key.shift ? -1 : 1);
        app.applySettings();
      case '0':
        _settings.eqPreset = 'flat';
        _settings.eqGains = [...eqPresets['flat']!];
        app.applySettings();
      case 'Escape' || 'q':
        close();
      default:
        return false;
    }
    return true;
  }
}

class EqualizerBox extends StatelessWidget {
  const EqualizerBox(this.eq, {super.key});
  final Equalizer eq;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    final gains = eq.app.settings.eqGains;
    final cellW = _column * Ui.ch;

    Widget cell(String text, int band, Color color, {int? db, bool lit = false}) {
      final selected = band == eq.band;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => eq.pick(band, db),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            width: cellW,
            height: _graphRow,
            color: selected ? palette.tint : null,
            child: Text(text, softWrap: false, style: Ui.text(color: selected && (lit || db == null) ? palette.accent : color, height: _graphRow)),
          ),
        ),
      );
    }

    final rows = <Widget>[];
    for (var db = eqMaxDb; db >= -eqMaxDb; db -= _rowDb) {
      rows.add(Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          width: 5 * Ui.ch,
          child: Text('${_signed(db).padLeft(3)} ${db == 0 ? '┼' : '│'}', softWrap: false, style: Ui.text(color: c.dim, height: _graphRow)),
        ),
        for (var band = 0; band < gains.length; band++)
          () {
            final gain = gains[band];
            var bar = db == 0 ? '──' : '  ';
            if (db > 0 && gain >= db) {
              bar = '██';
            } else if (db > 0 && gain == db - 1) {
              bar = '▄▄';
            } else if (db < 0 && gain <= db) {
              bar = '██';
            } else if (db < 0 && gain == db + 1) {
              bar = '▀▀';
            }
            final lit = bar != '  ' && bar != '──';
            final pad = db == 0 ? '──' : '  ';
            return cell('$pad$bar$pad', band, lit ? c.fg : c.dim, db: db, lit: lit);
          }(),
      ]));
    }
    rows.add(Row(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(width: 5 * Ui.ch),
      for (var band = 0; band < gains.length; band++) cell(_centred(_labels[band]), band, c.dim),
    ]));
    rows.add(Row(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(width: 5 * Ui.ch),
      for (var band = 0; band < gains.length; band++) cell(_centred(_signed(gains[band])), band, c.dim),
    ]));

    return BoxFrame(title: 'equalizer', widthCh: 59, children: [
      Flexible(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, 9, 2 * Ui.ch, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Text.rich(TextSpan(children: [
                TextSpan(text: 'preset  ', style: Ui.text(color: c.fg)),
                TextSpan(text: eq.app.settings.eqPreset, style: Ui.text(color: palette.accent)),
              ])),
            ),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows)),
          ]),
        ),
      ),
      ActionBar([
        ActionButton('preset', keyName: 'p', onTap: () {
          stepPreset(eq._settings, 1);
          eq.app.applySettings();
        }),
        ActionButton('flat', keyName: '0', onTap: () {
          eq._settings.eqPreset = 'flat';
          eq._settings.eqGains = [...eqPresets['flat']!];
          eq.app.applySettings();
        }),
        ActionButton('close', keyName: 'esc', onTap: eq.close),
      ]),
    ]);
  }
}
