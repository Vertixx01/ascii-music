import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/controller.dart';
import '../../services/scrobble.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

/// One line of the panel: what it is, what it shows, what enter does, and what it sends where.
class ConnectionRow {
  const ConnectionRow(this.label, this.value, this.run, this.note);
  final String label;
  final String Function() value;
  final void Function() run;
  final String note;
}

String _masked(String secret) => secret.isEmpty ? 'not set' : '${'•' * 6}${secret.length > 4 ? secret.substring(secret.length - 4) : ''}';

/// Discord status and scrobbling: all off until the listener turns them on and gives the keys.
class Connections extends PanelModel {
  Connections(this.app);
  final AppController app;

  int selected = 0;
  String status = '';

  /// The setting the text row is editing, or '' when it is hidden.
  String editing = '';
  String _lastFmToken = '';
  final input = TextEditingController();
  final focus = FocusNode();

  late final List<ConnectionRow> rows = [
    ConnectionRow('discord status', () => app.settings.discord ? 'on' : 'off', _toggleDiscord,
        'Shows "Listening to" with the title, artist and elapsed time on your Discord profile. It goes to the Discord app on this computer, which shows it to people who can see your status.'),
    ConnectionRow('discord application id', () => app.settings.discordAppId.isEmpty ? 'not set' : app.settings.discordAppId, () => _edit('discordAppId'),
        'Make an application at discord.com/developers/applications and paste its Application ID. Its name is what Discord shows after "Listening to".'),
    ConnectionRow('listenbrainz token', () => _masked(app.settings.listenBrainzToken), () => _edit('listenBrainzToken'),
        'Paste your user token from listenbrainz.org/settings. Each track played past half (or 4 minutes) sends its title, artist, album and the time to ListenBrainz. Leave it empty to stop.'),
    ConnectionRow('last.fm api key', () => _masked(app.settings.lastFmKey), () => _edit('lastFmKey'),
        'Create an API account at last.fm/api/account/create (any callback URL) and paste its API key here and its shared secret below.'),
    ConnectionRow('last.fm shared secret', () => _masked(app.settings.lastFmSecret), () => _edit('lastFmSecret'), 'The shared secret of the same API account. It signs requests and is never sent itself.'),
    ConnectionRow('last.fm', () => app.settings.lastFmSession.isNotEmpty ? 'signed in as ${app.settings.lastFmUser}' : (_lastFmToken.isNotEmpty ? 'press enter once allowed' : 'sign in'),
        () => unawaited(_lastFmStep()),
        'Signing in opens last.fm in your browser to allow ascii-music. After that, each track played past half (or 4 minutes) sends its title, artist, album and the time to Last.fm. Enter again signs out.'),
  ];

  @override
  void onOpen() {
    status = app.scrobbler?.problem ?? '';
  }

  @override
  void onClose() => _editing('');

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void _say(String text) {
    status = text;
    notifyListeners();
  }

  void _editing(String key) {
    editing = key;
    if (key.isNotEmpty) {
      input.text = switch (key) {
        'discordAppId' => app.settings.discordAppId,
        _ => '',
      };
      WidgetsBinding.instance.addPostFrameCallback((_) => focus.requestFocus());
    } else {
      focus.unfocus();
      app.rootFocus.requestFocus();
    }
    notifyListeners();
  }

  void _edit(String key) => _editing(key);

  Future<void> _commit() async {
    final value = input.text.trim();
    final key = editing;
    _editing('');
    final s = app.settings;
    switch (key) {
      case 'discordAppId':
        if (value.isNotEmpty && !RegExp(r'^\d{15,22}$').hasMatch(value)) {
          _say('An Application ID is a long number, like 1234567890123456789.');
          return;
        }
        s.discordAppId = value;
      case 'listenBrainzToken':
        if (value.isNotEmpty) {
          _say('Checking the token with ListenBrainz…');
          final user = await listenBrainzUser(value).catchError((_) => null);
          if (user == null) {
            _say('ListenBrainz did not accept that token (or could not be reached).');
            return;
          }
          _say('Scrobbling to ListenBrainz as $user.');
        } else {
          _say('ListenBrainz scrobbling is off.');
        }
        s.listenBrainzToken = value;
      case 'lastFmKey':
        s.lastFmKey = value;
        s.lastFmSession = '';
      case 'lastFmSecret':
        s.lastFmSecret = value;
        s.lastFmSession = '';
    }
    app.applyConnections();
  }

  void _toggleDiscord() {
    final s = app.settings;
    if (!s.discord && s.discordAppId.isEmpty) {
      _say('Set the Discord application ID first.');
      return;
    }
    s.discord = !s.discord;
    app.applyConnections();
    _say(s.discord ? 'Discord shows what you play while the Discord app is running.' : 'Discord status is off.');
  }

  Future<void> _lastFmStep() async {
    final s = app.settings;
    if (s.lastFmSession.isNotEmpty) {
      s.lastFmSession = '';
      s.lastFmUser = '';
      app.applyConnections();
      _say('Signed out of Last.fm.');
      return;
    }
    if (s.lastFmKey.isEmpty || s.lastFmSecret.isEmpty) {
      _say('Set the Last.fm API key and shared secret first.');
      return;
    }
    final api = LastFm(s.lastFmKey, s.lastFmSecret);
    try {
      if (_lastFmToken.isEmpty) {
        final (token, page) = await api.startSignIn();
        _lastFmToken = token;
        await launchUrl(page, mode: LaunchMode.externalApplication);
        _say('Allow ascii-music on the page that opened, then press enter here.');
        return;
      }
      final (session, user) = await api.finishSignIn(_lastFmToken);
      _lastFmToken = '';
      s.lastFmSession = session;
      s.lastFmUser = user;
      app.applyConnections();
      _say('Scrobbling to Last.fm as $user.');
    } on ScrobbleRefused catch (error) {
      _lastFmToken = '';
      _say('$error');
    } catch (_) {
      _say('Last.fm could not be reached.');
    }
  }

  @override
  bool handleKey(Keypress key) {
    if (editing.isNotEmpty) {
      if (key.key == 'Enter') {
        unawaited(_commit());
      } else if (key.key == 'Escape') {
        _editing('');
      } else {
        if (!focus.hasFocus) focus.requestFocus();
        return false;
      }
      return true;
    }
    switch (key.of) {
      case 'ArrowUp' || 'ArrowDown':
        selected = (selected + (key.key == 'ArrowDown' ? 1 : -1) + rows.length) % rows.length;
        notifyListeners();
      case 'Enter':
        rows[selected].run();
        notifyListeners();
      case 'Escape':
        close();
      default:
        return false;
    }
    return true;
  }

  void tap(int n) {
    selected = n;
    rows[n].run();
    notifyListeners();
  }
}

class ConnectionsBox extends StatelessWidget {
  const ConnectionsBox(this.panel, {super.key});
  final Connections panel;

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context).colors;
    final rows = panel.rows;
    final waiting = panel.app.scrobbler?.waiting ?? 0;
    return BoxFrame(title: 'connections', widthCh: 64, children: [
      if (panel.editing.isNotEmpty)
        SearchRow(
          prompt: rows[panel.selected].label,
          focusNode: panel.focus,
          field: MonoField(
            controller: panel.input,
            focusNode: panel.focus,
            maxLength: 200,
            onSubmitted: (_) => unawaited(panel._commit()),
            placeholder: 'paste, then enter (empty turns it off)',
          ),
          trailing: ActionButton('save', onTap: () => unawaited(panel._commit())),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var n = 0; n < rows.length; n++)
            Hover(
              selected: n == panel.selected,
              onTap: () => panel.tap(n),
              padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
              child: Row(children: [
                Expanded(child: Txt(rows[n].label, color: n == panel.selected ? c.bright : c.fg)),
                SizedBox(width: 2 * Ui.ch),
                Txt(rows[n].value(), color: c.dim, ellipsis: false),
              ]),
            ),
        ]),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(2 * Ui.ch, 0, 2 * Ui.ch, 9),
        child: Txt(rows[panel.selected].note, color: c.dim, ellipsis: false),
      ),
      if (waiting > 0)
        Padding(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, 0, 2 * Ui.ch, 9),
          child: Txt('$waiting listen${waiting == 1 ? '' : 's'} waiting to be sent.', color: c.dim, ellipsis: false),
        ),
      StatusLine(panel.status),
      ActionBar([
        ActionButton('change', keyName: 'enter', primary: true, onTap: () => panel.tap(panel.selected)),
        ActionButton('close', keyName: 'esc', onTap: panel.close),
      ]),
    ]);
  }
}
