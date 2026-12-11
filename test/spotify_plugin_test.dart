import 'dart:convert';
import 'dart:io';

import 'package:ascii_music/services/spotify_plugin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('parseSpotifyLibraryJson parses Pathfinder libraryV3 playlists, Liked Songs and albums', () {
    final raw = {
      'data': {
        'me': {
          'libraryV3': {
            'items': [
              {
                'item': {
                  'data': {
                    '__typename': 'PseudoPlaylist',
                    'uri': 'spotify:user:abc:collection',
                    'name': 'Liked Songs',
                    'count': 42,
                  },
                },
              },
              {
                'item': {
                  'data': {
                    '__typename': 'Playlist',
                    'uri': 'spotify:playlist:24ivCwmTqpk62jf7CDYSNX',
                    'name': 'alt',
                    'ownerV2': {'data': {'name': 'Vertixx'}},
                    'content': {'totalCount': 100},
                  },
                },
              },
              {
                'item': {
                  'data': {
                    '__typename': 'Album',
                    'uri': 'spotify:album:1234567890abcd',
                    'name': 'Discovery',
                    'artists': {
                      'items': [
                        {'profile': {'name': 'Daft Punk'}},
                      ],
                    },
                  },
                },
              },
            ],
          },
        },
      },
    };
    final items = parseSpotifyLibraryJson(raw);
    expect(items.length, 3);
    expect(items[0].kind, 'liked');
    expect(items[0].trackCount, 42);
    expect(items[1].id, '24ivCwmTqpk62jf7CDYSNX');
    expect(items[1].name, 'alt');
    expect(items[1].owner, 'Vertixx');
    expect(items[1].trackCount, 100);
    expect(items[2].kind, 'album');
    expect(items[2].owner, 'Daft Punk');
  });

  test('parseSpotifyPlaylistJson parses Pathfinder playlistV2, Liked Songs and REST items', () {
    final pf = {
      'data': {
        'playlistV2': {
          'content': {
            'items': [
              {
                'itemV2': {
                  'data': {
                    'uri': 'spotify:track:1111111111111111111111',
                    'name': 'Song A',
                    'artists': {
                      'items': [
                        {'profile': {'name': 'Artist One'}},
                      ],
                    },
                    'trackDuration': {'totalMilliseconds': 185000},
                    'albumOfTrack': {'name': 'Album X'},
                  },
                },
              },
            ],
          },
        },
      },
    };
    final pfTracks = parseSpotifyPlaylistJson(pf);
    expect(pfTracks.single.title, 'Song A');
    expect(pfTracks.single.artist, 'Artist One');
    expect(pfTracks.single.album, 'Album X');
    expect(pfTracks.single.duration, 185);

    final liked = {
      'data': {
        'me': {
          'library': {
            'tracks': {
              'items': [
                {
                  'track': {
                    '_uri': 'spotify:track:2222222222222222222222',
                    'data': {
                      'name': 'Liked Track',
                      'artists': {
                        'items': [
                          {'profile': {'name': 'Artist Two'}},
                        ],
                      },
                      'duration': {'totalMilliseconds': 200000},
                    },
                  },
                },
              ],
            },
          },
        },
      },
    };
    expect(parseSpotifyPlaylistJson(liked).single.title, 'Liked Track');

    final rest = {
      'items': [
        {
          'track': {
            'id': '3333333333333333333333',
            'name': 'Rest Song',
            'duration_ms': 123000,
            'artists': [
              {'name': 'Band'},
            ],
            'album': {'name': 'LP'},
          },
        },
      ],
    };
    final restTracks = parseSpotifyPlaylistJson(rest);
    expect(restTracks.single.title, 'Rest Song');
    expect(restTracks.single.artist, 'Band');
    expect(restTracks.single.duration, 123);
  });

  test('mergeSpotifyCapture and SpotifySessionStore round-trip', () async {
    final session = SpotifySession();
    final payload = jsonEncode({
      'accessToken': 'BQtest123',
      'clientToken': 'CTtest456',
      'expiresAtMs': 9999999999999,
      'displayName': 'Vertixx',
      'hashes': {'libraryV3': 'abc', 'fetchPlaylist': 'def'},
      'libraryRaw': {
        'data': {
          'me': {
            'libraryV3': {
              'items': [
                {
                  'item': {
                    'data': {
                      '__typename': 'Playlist',
                      'uri': 'spotify:playlist:abc123',
                      'name': 'Private Mix',
                      'content': {'totalCount': 12},
                    },
                  },
                },
              ],
            },
          },
        },
      },
    });
    expect(mergeSpotifyCapture(payload, session), isTrue);
    expect(session.accessToken, 'BQtest123');
    expect(session.clientToken, 'CTtest456');
    expect(session.displayName, 'Vertixx');
    expect(session.hashes['fetchPlaylist'], 'def');
    expect(session.playlists.single.name, 'Private Mix');

    final dir = await Directory.systemTemp.createTemp('spotify-session-');
    addTearDown(() => dir.delete(recursive: true));
    final store = SpotifySessionStore(File(p.join(dir.path, 'session.json')));
    await store.save(session);
    final loaded = await store.load();
    expect(loaded.accessToken, 'BQtest123');
    expect(loaded.playlists.single.name, 'Private Mix');
    await store.clear();
    expect((await store.load()).isSignedIn, isFalse);
  });

  test('extractSpotifyQueryHashes and session filter out null op names and support albums/dom fallback', () {
    const bundle = 'a("fetchLibraryTracks","query","087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240",null)'
        'b("getAlbum","query","0b6ce3511e1b02e4a40fa95440f992acbe85080eb308af9194322d708fc1914f")';
    final hashes = extractSpotifyQueryHashes(bundle);
    expect(hashes['fetchLibraryTracks'], '087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240');
    expect(hashes['getAlbum'], '0b6ce3511e1b02e4a40fa95440f992acbe85080eb308af9194322d708fc1914f');

    final session = SpotifySession.fromJson({
      'accessToken': 'tok',
      'hashes': {'null': 'bad', 'fetchPlaylist': 'good'},
    });
    expect(session.hashes.containsKey('null'), isFalse);
    expect(session.hashes['fetchPlaylist'], 'good');

    final captured = mergeSpotifyCapture(
      jsonEncode({
        'hashes': {'null': 'ignored'},
        'domTracks': {
          'spotify:collection:tracks': [
            {'id': '1Jo0Zg7XlrA6z0mFTZVdkn', 'title': "Don't Stop The Music", 'artist': 'Rihanna', 'duration': 267},
          ],
        },
      }),
      session,
      targetUri: 'spotify:collection:tracks',
    );
    expect(captured, isTrue);
    expect(session.hashes.containsKey('null'), isFalse);
    expect(session.cachedTracks['spotify:collection:tracks']!.single.title, "Don't Stop The Music");
  });
}
