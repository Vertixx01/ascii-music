import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/spotify_plugin.dart';
import 'theme.dart';
import 'widgets.dart';

/// Full-screen modal WebView on Android/iOS for signing into Spotify without developer keys.
class SpotifyWebViewOverlay extends StatefulWidget {
  const SpotifyWebViewOverlay({super.key, required this.request});
  final SpotifyMobileWebRequest request;

  @override
  State<SpotifyWebViewOverlay> createState() => _SpotifyWebViewOverlayState();
}

class _SpotifyWebViewOverlayState extends State<SpotifyWebViewOverlay> {
  late final WebViewController _controller;
  Timer? _poll;
  bool _settled = false;
  String _url = '';

  @override
  void initState() {
    super.initState();
    _url = widget.request.url;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('asciiSpotify', onMessageReceived: (message) => _handlePayload(message.message))
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (url) {
          if (mounted) setState(() => _url = url);
        },
        onPageFinished: (url) async {
          if (mounted) setState(() => _url = url);
          final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
          if (host == 'open.spotify.com') {
            await _controller.runJavaScript(spotifyCaptureScript).catchError((_) {});
          }
        },
      ))
      ..loadRequest(Uri.parse(widget.request.url));

    _poll = Timer.periodic(const Duration(milliseconds: 1200), (_) async {
      try {
        await _controller.runJavaScript(spotifyCaptureScript);
        final res = await _controller.runJavaScriptReturningResult('window.__asciiMusicSpotify ? JSON.stringify(window.__asciiMusicSpotify) : ""');
        final text = res is String ? res : '$res';
        if (text.isNotEmpty && text != '""') _handlePayload(text);
      } catch (_) {}
    });
  }

  void _handlePayload(String payload) {
    final req = widget.request;
    if (req.completer.isCompleted) return;
    final ok = mergeSpotifyCapture(payload, req.session, targetUri: req.targetUri);
    if (!ok) return;
    if (req.targetUri != null && req.session.cachedTracks.containsKey(req.targetUri)) {
      _finish(req.session);
      return;
    }
    if (req.targetUri == null && req.session.isSignedIn && req.session.playlists.isNotEmpty) {
      _finish(req.session);
      return;
    }
    if (req.targetUri == null && req.session.isSignedIn && !_settled) {
      _settled = true;
      Timer(const Duration(seconds: 3), () => _finish(req.session));
    }
  }

  void _finish(SpotifySession? session) {
    _poll?.cancel();
    if (!widget.request.completer.isCompleted) widget.request.completer.complete(session);
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (!widget.request.completer.isCompleted) {
      widget.request.completer.complete(widget.request.session.isSignedIn ? widget.request.session : null);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final c = palette.colors;
    return Container(
      color: c.bg,
      child: Column(children: [
        Container(
          height: Ui.titleH + 8,
          padding: const EdgeInsets.symmetric(horizontal: Ui.pad),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.rule))),
          child: Row(children: [
            Expanded(child: Txt(_url.isEmpty ? 'spotify login' : _url, color: c.dim)),
            SizedBox(width: Ui.ch),
            ActionButton('done / close', onTap: () => _finish(widget.request.session.isSignedIn ? widget.request.session : null)),
          ]),
        ),
        Expanded(child: WebViewWidget(controller: _controller)),
      ]),
    );
  }
}
