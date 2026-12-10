# Making a theme

A theme changes how ascii-music looks: the interface colours, the colour of the art and which characters it is drawn with, and the style of the box borders. A theme is a JSON file and nothing else. It cannot run code, load fonts or reach the network, and the app refuses one that has anything it doesn't expect.

Two finished themes are in [`marketplace/examples`](../marketplace/examples). Copying one is the quickest start.

## Try it locally

1. Make a folder with a file named `ascii-music-theme.json` in it (the fields are below).
2. In the app, press <kbd>shift</kbd>+<kbd>t</kbd> for themes, then <kbd>o</kbd>, and choose the file.
3. The app checks it. Either it switches to the theme, or it says what is wrong.

To try a change, import the file again: the new copy replaces the old one.

## The file

```json
{
  "schema": 1,
  "id": "deep-sea",
  "name": "Deep sea",
  "author": "your name",
  "version": "1.0.0",
  "description": "Cold blue-green water, the art tinted sea-glass, framed with double borders.",
  "colors": {
    "bg": "#04121a",
    "fg": "#b8dce6",
    "bright": "#eafaff",
    "dim": "#6f98a6",
    "rule": "#163542",
    "hover": "#0a1f29",
    "accent": "#3fd6c6",
    "heart": "#ff7aa8"
  },
  "art": {
    "tint": "#5fe0d0",
    "ramp": " .,:;il1tfjxzcvuXJCQ0Z8@"
  },
  "borders": "double",
  "preview": "preview.png"
}
```

| Field | What it is | Rules |
| --- | --- | --- |
| `schema` | Format version | Always `1` |
| `id` | The theme's name inside the app, and its folder | Lower-case letters, digits and dashes, up to 40. Not the name of a built-in theme (`cover`, `green`, `amber`, `ice`, `white`) |
| `name` | What the theme list shows | Up to 40 characters |
| `author` | Optional | Up to 40 characters |
| `version` | Optional, `1.0.0` if left out | Numbers like `1.2.0`. Raise it when you publish a change, so people who installed the theme are offered the update |
| `description` | Optional, one or two sentences | Up to 200 characters |
| `colors.bg` | The window background | |
| `colors.fg` | Ordinary text | Contrast with `bg` of at least 4.5:1 |
| `colors.bright` | Selected and emphasised text | Contrast with `bg` of at least 4.5:1 |
| `colors.dim` | Secondary text and key hints | Contrast with `bg` of at least 3:1 |
| `colors.accent` | Titles, values, the progress bar | Contrast with `bg` of at least 3:1 |
| `colors.rule` | Lines between sections | Optional |
| `colors.hover` | The row under the pointer | Optional |
| `colors.heart` | Small highlights | Optional |
| `art.tint` | The art's colour | `"cover"` draws each character in the colour of the cover beneath it; a hex colour draws all of them in that colour |
| `art.ramp` | The characters the art is drawn with, darkest first | Optional. 4 to 70 different characters, starting with a space, all taken from the built-in set: ``.'`^",:;Il!i><~+_-?][}{1)(|\/tfjrxnuvczXYUJCLQ0OZmwqpdbkhao*#MW&8%B@$`` |
| `borders` | The style of box borders | `single`, `heavy`, `rounded` or `double` |
| `preview` | Optional picture shown in the marketplace | A `.png` or `.jpg` file next to the theme file, at most 1 MB. A screenshot of the app in your theme works well |

Colours are written as `#rrggbb`. The file may be at most 64 KB.

The contrast rules keep text readable. If a colour fails one, the app names the colour and the ratio it got. Any WCAG contrast checker gives the same numbers.

## Publishing it

The marketplace lists GitHub repositories that carry the topic `ascii-music-theme`.

1. Make a public repository with `ascii-music-theme.json` at its root, and the preview picture next to it if you have one.
2. On the repository's page, click the gear next to "About" and add the topic `ascii-music-theme`.
3. That's it. The app finds it the next time someone browses (lists are kept for an hour). It reads the file from the repository's default branch.

One repository holds one theme. If two repositories use the same `id`, the marketplace shows the one with more stars.

### Featured themes and the blocklist

[`marketplace/index.json`](../marketplace/index.json) in this repository lists featured themes, which show first, and a blocklist of repositories the marketplace leaves out:

```json
{
  "featured": [
    { "repo": "owner/repo" },
    { "repo": "Vertixx01/ascii-music", "path": "marketplace/examples/deep-sea" }
  ],
  "blocklist": ["owner/repo"]
}
```

To have a theme featured or a repository blocked, open a pull request that changes this file.

## What the app sends

Nothing reaches the network until you open the browse tab. The first time, the app says what browsing involves and waits for you to go on. Browsing then:

- asks `api.github.com` for repositories with the topic, and
- downloads `marketplace/index.json`, and each listed theme's file and preview, from `raw.githubusercontent.com`.

GitHub sees your IP address, as with any visit. Nothing about you or your music is sent. Installing saves the theme file and its preview in the `themes` folder of the app's data folder. Removing a theme deletes that folder.
