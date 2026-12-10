import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart' show FileType;
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/controller.dart';
import '../../core/theme_pack.dart';
import '../../services/dialogs.dart' as dialogs;
import '../../services/marketplace.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets.dart';
import 'base.dart';

/// One row: an installed theme, a marketplace listing, or both (installed from there).
class ThemeRow {
  ThemeRow(this.pack, {this.listing});
  final ThemePack pack;
  final Listing? listing;
}

/// Installed themes, and themes others published on GitHub. Themes are colours, a glyph ramp and
/// a border style; nothing in one runs.
class ThemesPanel extends PanelModel {
  ThemesPanel(this.app);
  final AppController app;

  String tab = 'installed';
  int selected = 0;
  String status = '';
  String filter = '';
  bool filtering = false;
  bool loading = false;
  bool notice = false;

  List<Listing> _listings = [];
  final Map<String, Uint8List?> _previews = {};
  final filterInput = TextEditingController();
  final filterFocus = FocusNode();

  @override
  void onOpen() {
    tab = 'installed';
    filter = '';
    filterInput.clear();
    filtering = false;
    notice = false;
    selected = rows.indexWhere((row) => row.pack.id == app.settings.theme).clamp(0, 1 << 30);
    status = '';
  }

  @override
  void onClose() => _stopFilter();

  @override
  void dispose() {
    filterInput.dispose();
    filterFocus.dispose();
    super.dispose();
  }

  List<ThemeRow> get rows {
    final needle = filter.toLowerCase();
    bool match(ThemePack pack) => needle.isEmpty || '${pack.name} ${pack.author} ${pack.description} ${pack.id}'.toLowerCase().contains(needle);
    if (tab == 'installed') {
      return [for (final pack in ThemeRegistry.all) if (match(pack)) ThemeRow(pack, listing: _listingFor(pack.id))];
    }
    return [for (final listing in _listings) if (match(listing.pack)) ThemeRow(listing.pack, listing: listing)];
  }

  Listing? _listingFor(String id) => _listings.where((listing) => listing.pack.id == id).firstOrNull;

  ThemeRow? get current {
    final list = rows;
    return list.isEmpty ? null : list[selected.clamp(0, list.length - 1)];
  }

  bool isInstalled(String id) => ThemeRegistry.installed.any((pack) => pack.id == id);

  bool hasUpdate(ThemeRow row) {
    final installed = ThemeRegistry.installed.where((pack) => pack.id == row.pack.id).firstOrNull;
    final listing = row.listing;
    return installed != null && listing != null && newerVersion(listing.pack.version, installed.version);
  }

  void _say(String text) {
    status = text;
    notifyListeners();
  }

  void switchTab([String? target]) {
    tab = target ?? (tab == 'installed' ? 'browse' : 'installed');
    selected = 0;
    if (tab == 'browse' && !app.settings.marketNoticed) {
      notice = true;
    } else if (tab == 'browse') {
      notice = false;
      unawaited(_browse());
    } else {
      notice = false;
    }
    notifyListeners();
  }

  void acceptNotice() {
    notice = false;
    app.settings.marketNoticed = true;
    app.applySettings();
    unawaited(_browse());
    notifyListeners();
  }

  void cancelNotice() {
    notice = false;
    tab = 'installed';
    notifyListeners();
  }

  Future<void> _browse({bool refresh = false}) async {
    if (loading) return;
    loading = true;
    _say(refresh ? 'Fetching the theme list again…' : 'Fetching the theme list…');
    final market = app.marketplace;
    _listings = await market.browse(refresh: refresh);
    loading = false;
    selected = 0;
    _say(market.problem.isNotEmpty
        ? market.problem
        : _listings.isEmpty
            ? 'No themes found yet. See docs/themes.md to publish one.'
            : '${_listings.length} theme${_listings.length == 1 ? '' : 's'}.');
    final row = current;
    if (row != null) _loadPreview(row);
  }

  Uint8List? previewFor(ThemeRow row) {
    final file = app.themeStore.previewOf(row.pack);
    if (file != null) {
      return _previews.putIfAbsent('file:${row.pack.id}', () {
        try {
          return file.readAsBytesSync();
        } catch (_) {
          return null;
        }
      });
    }
    return _previews['net:${row.listing?.source.key}'];
  }

  void _loadPreview(ThemeRow row) {
    final listing = row.listing;
    if (listing == null || listing.pack.preview.isEmpty || app.themeStore.previewOf(row.pack) != null) return;
    final key = 'net:${listing.source.key}';
    if (_previews.containsKey(key)) return;
    _previews[key] = null;
    unawaited(Marketplace.preview(listing).then((bytes) {
      _previews[key] = bytes;
      notifyListeners();
    }));
  }

  void _apply(ThemeRow row) {
    if (!ThemeRegistry.has(row.pack.id)) {
      _say('Install it first (i).');
      return;
    }
    app.setTheme(row.pack.id);
    _say('Using ${row.pack.name}.');
  }

  Future<void> _install(ThemeRow row, {bool update = false}) async {
    final listing = row.listing;
    if (listing == null) {
      _say(row.pack.builtIn ? '${row.pack.name} is built in.' : 'This theme was imported from a file; import the new file to update it.');
      return;
    }
    if (isInstalled(row.pack.id) && !update) {
      _say(hasUpdate(row) ? 'Installed; press u to update to ${listing.pack.version}.' : 'Already installed.');
      return;
    }
    _say('Installing ${row.pack.name}…');
    try {
      final preview = await Marketplace.preview(listing);
      final pack = await app.themeStore.install(listing.manifest, preview: preview, source: listing.source);
      _previews.remove('file:${pack.id}');
      if (app.settings.theme == pack.id) app.setTheme(pack.id);
      _say(update ? 'Updated ${pack.name} to ${pack.version}.' : 'Installed ${pack.name}. Enter uses it.');
    } on ThemeError catch (error) {
      _say('Refused: $error');
    } catch (_) {
      _say('Could not save the theme.');
    }
  }

  Future<void> _uninstall(ThemeRow row) async {
    if (!isInstalled(row.pack.id)) {
      _say(row.pack.builtIn ? 'Built-in themes stay.' : 'Not installed.');
      return;
    }
    await app.themeStore.uninstall(row.pack.id);
    _previews.remove('file:${row.pack.id}');
    if (app.settings.theme == row.pack.id) app.setTheme('cover');
    selected = selected.clamp(0, rows.isEmpty ? 0 : rows.length - 1);
    _say('Removed ${row.pack.name}.');
  }

  Future<void> importFile() async {
    final path = await dialogs.pickFilePath(title: 'Import a theme ($themeFileName)', type: FileType.custom, extensions: ['json']);
    if (path == null) return;
    try {
      final pack = await app.themeStore.importFile(path);
      tab = 'installed';
      selected = rows.indexWhere((row) => row.pack.id == pack.id).clamp(0, 1 << 30);
      app.setTheme(pack.id);
      _say('Imported ${pack.name} and switched to it.');
    } on ThemeError catch (error) {
      _say('Refused: $error');
    } on FileSystemException {
      _say('Could not read that file.');
    }
  }

  void _startFilter() {
    filtering = true;
    filterInput.text = filter;
    WidgetsBinding.instance.addPostFrameCallback((_) => filterFocus.requestFocus());
    notifyListeners();
  }

  void _stopFilter() {
    if (!filtering) return;
    filtering = false;
    filterFocus.unfocus();
    app.rootFocus.requestFocus();
    notifyListeners();
  }

  void onFilter(String text) {
    filter = text.trim();
    selected = 0;
    notifyListeners();
  }

  void _move(int by) {
    final count = rows.length;
    if (count == 0) return;
    selected = (selected + by + count) % count;
    final row = current;
    if (row != null) _loadPreview(row);
    notifyListeners();
  }

  @override
  bool handleKey(Keypress key) {
    if (notice) {
      if (key.key == 'Enter') {
        acceptNotice();
      } else if (key.key == 'Escape') {
        cancelNotice();
      }
      return true;
    }
    if (filtering) {
      if (key.key == 'Enter' || key.key == 'Escape' || key.key == 'ArrowDown' || key.key == 'ArrowUp') {
        if (key.key == 'Escape') onFilter(filterInput.text = '');
        _stopFilter();
        return true;
      }
      if (!filterFocus.hasFocus) filterFocus.requestFocus();
      return false;
    }
    final row = current;
    switch (key.of) {
      case 'ArrowUp':
        _move(-1);
      case 'ArrowDown':
        _move(1);
      case 'Tab' || 'ArrowLeft' || 'ArrowRight':
        switchTab();
      case 'Enter':
        if (row != null) _apply(row);
      case 'i':
        if (row != null) unawaited(_install(row));
      case 'u':
        if (row != null && hasUpdate(row)) {
          unawaited(_install(row, update: true));
        } else {
          _say('No update for this theme.');
        }
      case 'Delete' || 'Backspace':
        if (row != null) unawaited(_uninstall(row));
      case 'o':
        unawaited(importFile());
      case 'r':
        if (tab == 'browse') unawaited(_browse(refresh: true));
      case 'g':
        final listing = row?.listing;
        if (listing != null) unawaited(launchUrl(listing.source.page, mode: LaunchMode.externalApplication));
      case '/' || 'f':
        _startFilter();
      case 'Escape':
        close();
      default:
        return false;
    }
    return true;
  }

  void tap(int n) {
    selected = n;
    final row = current;
    if (row != null) {
      _loadPreview(row);
      _apply(row);
    }
    notifyListeners();
  }
}

class _Swatches extends StatelessWidget {
  const _Swatches(this.colors, this.rule);
  final ThemeColors colors;
  final Color rule;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (final colour in [colors.bg, colors.fg, colors.dim, colors.accent, colors.heart])
          Container(width: 1.5 * Ui.ch, height: Ui.row - 6, margin: const EdgeInsets.only(right: 2), decoration: BoxDecoration(color: colour, border: Border.all(color: rule))),
      ]);
}

class ThemesBox extends StatelessWidget {
  const ThemesBox(this.panel, {super.key});
  final ThemesPanel panel;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    if (panel.notice) {
      return BoxFrame(title: 'themes', widthCh: 66, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, Ui.row, 2 * Ui.ch, Ui.row / 2),
          child: const Txt(
            'Browsing asks GitHub for repositories tagged "$themeTopic" (api.github.com) and downloads '
            'their theme files and preview pictures, plus the featured list from $indexRepo '
            '(raw.githubusercontent.com). GitHub sees your IP address, as with any visit. Nothing about '
            'you or your music is sent. The list is kept for an hour.\n\n'
            'Themes are colours, a set of characters and a border style. They cannot run code.',
            ellipsis: false,
          ),
        ),
        ActionBar([
          ActionButton('browse themes', keyName: 'enter', primary: true, onTap: panel.acceptNotice),
          ActionButton('back', keyName: 'esc', onTap: panel.cancelNotice),
        ]),
      ]);
    }
    final rows = panel.rows;
    final row = panel.current;
    final preview = row == null ? null : panel.previewFor(row);
    final listHeight = 9 * Ui.row;
    return BoxFrame(title: 'themes', widthCh: 76, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(2 * Ui.ch, Ui.row / 2, 2 * Ui.ch, 0),
        child: Row(children: [
          for (final name in ['installed', 'browse']) ...[
            Hover(
              onTap: name == panel.tab ? null : () => panel.switchTab(name),
              marker: false,
              padding: EdgeInsets.symmetric(horizontal: Ui.ch),
              child: Txt(name, color: name == panel.tab ? palette.accent : c.dim),
            ),
            SizedBox(width: Ui.ch),
          ],
          const Spacer(),
          if (panel.filter.isNotEmpty && !panel.filtering) Txt('filter: ${panel.filter}', color: c.dim),
        ]),
      ),
      if (panel.filtering)
        SearchRow(
          prompt: 'filter',
          focusNode: panel.filterFocus,
          field: MonoField(
            controller: panel.filterInput,
            focusNode: panel.filterFocus,
            maxLength: 40,
            onChanged: panel.onFilter,
            onSubmitted: (_) => panel._stopFilter(),
            placeholder: 'name, author or words',
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          height: listHeight,
          child: rows.isEmpty
              ? Center(child: Txt(panel.loading ? 'Fetching…' : (panel.tab == 'browse' ? 'Nothing to show.' : 'No themes match.'), color: c.dim))
              : ListView.builder(
                  itemCount: rows.length,
                  itemExtent: Ui.row,
                  itemBuilder: (context, n) {
                    final item = rows[n];
                    final using = item.pack.id == panel.app.settings.theme && panel.tab == 'installed';
                    final tags = [
                      if (using) 'in use',
                      if (panel.tab == 'browse' && panel.isInstalled(item.pack.id)) 'installed',
                      if (panel.hasUpdate(item)) 'update ${item.listing!.pack.version}',
                      if (item.listing?.featured ?? false) 'featured',
                      if (item.pack.builtIn) 'built in',
                    ].join(', ');
                    return Hover(
                      selected: n == panel.selected,
                      onTap: () => panel.tap(n),
                      padding: EdgeInsets.symmetric(horizontal: 2 * Ui.ch),
                      child: Row(children: [
                        _Swatches(item.pack.colors, c.rule),
                        SizedBox(width: Ui.ch),
                        Expanded(child: Txt(item.pack.name, color: n == panel.selected ? c.bright : c.fg)),
                        Txt(tags, color: c.dim),
                      ]),
                    );
                  },
                ),
        ),
      ),
      if (row != null)
        Container(
          padding: EdgeInsets.fromLTRB(2 * Ui.ch, 6, 2 * Ui.ch, 9),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.rule))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Txt([row.pack.name, if (row.pack.author.isNotEmpty) 'by ${row.pack.author}', 'v${row.pack.version}'].join('  '), color: c.bright),
                if (row.pack.description.isNotEmpty) Txt(row.pack.description, color: c.fg, ellipsis: false),
                Txt(
                  [
                    'art: ${row.pack.tint == null ? 'cover colours' : 'tinted'}',
                    'borders: ${row.pack.borders}',
                    if (row.listing != null) '${row.listing!.stars} stars',
                  ].join('   '),
                  color: c.dim,
                ),
                if (row.listing != null) Txt(row.listing!.source.page.toString().replaceFirst('https://', ''), color: c.dim),
              ]),
            ),
            if (preview != null) ...[
              SizedBox(width: 2 * Ui.ch),
              ClipRect(child: Image.memory(preview, width: 22 * Ui.ch, height: 7 * Ui.row, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink())),
            ],
          ]),
        ),
      StatusLine(panel.status, ruled: true),
      ActionBar([
        ActionButton('use', keyName: 'enter', primary: true, enabled: row != null && ThemeRegistry.has(row.pack.id), onTap: row == null ? null : () => panel._apply(row)),
        if (panel.tab == 'browse') ActionButton('install', keyName: 'i', enabled: row != null, onTap: row == null ? null : () => unawaited(panel._install(row))),
        if (row != null && panel.hasUpdate(row)) ActionButton('update', keyName: 'u', onTap: () => unawaited(panel._install(row, update: true))),
        if (panel.tab == 'installed') ActionButton('remove', keyName: 'del', enabled: row != null && panel.isInstalled(row.pack.id), onTap: row == null ? null : () => unawaited(panel._uninstall(row))),
        ActionButton('import file', keyName: 'o', onTap: () => unawaited(panel.importFile())),
        ActionButton('filter', keyName: '/', onTap: panel._startFilter),
        if (panel.tab == 'browse') ActionButton('refresh', keyName: 'r', onTap: () => unawaited(panel._browse(refresh: true))),
        if (row?.listing != null) ActionButton('github', keyName: 'g', onTap: () => unawaited(launchUrl(row!.listing!.source.page, mode: LaunchMode.externalApplication))),
        ActionButton('close', keyName: 'esc', onTap: panel.close),
      ]),
    ]);
  }
}
