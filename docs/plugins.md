# Plugins

Plugins extend `ascii-music` through declarative JSON manifests (`ascii-music-plugin.json`) that activate built-in capabilities and declare the network hosts they use. No untrusted code is downloaded or executed.

An official plugin lives in [`marketplace/plugins/spotify`](../marketplace/plugins/spotify/ascii-music-plugin.json).

## Using the Spotify Library plugin

1. Press <kbd>shift</kbd>+<kbd>p</kbd> (or open **plugins…** from the menu) and switch to **browse**.
2. Install **Spotify Library** (<kbd>i</kbd> or click **install**), then open it (<kbd>enter</kbd> or click **open**).
3. Click **log in with spotify**. An in-app browser window opens so you can sign into your own Spotify account directly — no Spotify Developer account, Client ID, or API secret is needed.
4. Once logged in, your private & public playlists, Liked Songs, and saved albums appear inside the player. Press <kbd>enter</kbd> to inspect tracks in Online Search or <kbd>d</kbd> (**download all**) to save a playlist into its own folder.

## Manifest format (`ascii-music-plugin.json`)

```json
{
  "schema": 1,
  "id": "spotify-library",
  "name": "Spotify Library",
  "author": "ascii-music",
  "version": "1.0.0",
  "description": "Sign into your own Spotify account in an in-app browser to view and download your private & public playlists and Liked Songs.",
  "kind": "spotify",
  "capabilities": ["spotify-webview-auth", "spotify-playlists"],
  "permissions": ["accounts.spotify.com", "open.spotify.com", "api.spotify.com", "api-partner.spotify.com"],
  "loginUrl": "https://accounts.spotify.com/en/login?continue=https%3A%2F%2Fopen.spotify.com%2F",
  "homeUrl": "https://open.spotify.com/"
}
```

## Publishing a plugin

- Host `ascii-music-plugin.json` at the root of a public GitHub repository tagged with the topic `ascii-music-plugin`.
- Featured plugins are listed under `"plugins"` in [`marketplace/index.json`](../marketplace/index.json).
