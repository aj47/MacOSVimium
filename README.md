<img src="docs/icon.png" width="128" alt="MacOSVimium icon">

# MacOSVimium

[![build](https://github.com/aj47/MacOSVimium/actions/workflows/build.yml/badge.svg)](https://github.com/aj47/MacOSVimium/actions/workflows/build.yml)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)
![license MIT](https://img.shields.io/badge/license-MIT-blue)

**Vim keybindings for the whole Mac.** Press `⌘⇧Space` and every button, link,
tab, menu item and text field in the frontmost window gets a two-letter label.
Type the label and it clicks, or press `/` and search by name. No mouse.

![MacOSVimium labels on a Finder window](docs/screenshot.png)

## Why

Vimium made the browser keyboard-drivable and then you had to go back to the
trackpad for everything else. macOS has had the API for years: every app
publishes what it is showing through the accessibility tree, which is how
VoiceOver describes a screen. MacOSVimium is a thin, fast, native front end on
that tree.

- **No screen reading.** It never looks at pixels — it asks apps what is on
  screen, so it works at any resolution, zoom or display scale.
- **No input monitoring.** Global hot keys are Carbon hot keys, not an event tap.
- **No network.** No telemetry, no licence server, no updater. One menu-bar app.

## Features

- **Click mode** — labels on everything pressable, typed straight away like
  Vimium; `/` for fuzzy search by name, arrow-key stepping, and right /
  command / double clicks.
- **Scroll mode** — outlines each scroll area and scrolls it with `h` `j` `k`
  `l`, half-page jumps, `gg`/`G`, and `1`–`9` to jump between areas.
- **Inspector** (`⇧?`) — dumps an element's role, title, actions and geometry,
  which is the fastest way to understand why an app labels the way it does.
- **Web and Electron apps** — Chromium-based apps keep their tree off until
  asked; MacOSVimium asks when they activate.
- **Per-app exceptions** — skip bundle IDs you never want labels in.
- **Menu bar and Dock** support, off by default.
- **Launch at login** — a toggle in the menu-bar menu and in Settings, off by
  default.

## Install

Requires macOS 13 or later. Build from source:

```bash
git clone https://github.com/aj47/MacOSVimium.git
cd MacOSVimium
make install        # builds build/MacOSVimium.app and copies it to /Applications
```

Then launch it and grant **Accessibility** when asked (System Settings →
Privacy & Security → Accessibility → MacOSVimium). The app needs that permission
to read other apps' trees and to post clicks; without it, nothing works and the
menu shows "Grant Accessibility Access…".

If you rebuild a lot, sign with your own identity so the grant survives rebuilds —
macOS keys the permission to the code signature:

```bash
SIGN_ID="Developer ID Application: Your Name (TEAMID)" make app
```

## Keys

| Action | Binding |
| --- | --- |
| Activate click mode | `⌘⇧Space` |
| Activate scroll mode | `⌘⇧J` |
| Type a label | type it (`s`, `sa`, `sd`…); an exact match clicks |
| Search by name | `/`, then type; `⇧`+letters still type labels |
| Leave search | `Esc`, or `⌫` on an empty query |
| Next / previous | `Tab` / `⇧Tab`, `↓` / `↑`, `⌃N` / `⌃P` |
| Click the focused target | `Return`, or `Space` outside search |
| Right click | `⇧Return` |
| Command-click (new tab) | `⌘Return` |
| Delete a character | `⌫` |
| Inspector | `⇧?` |
| Exit | `Esc` (outside search) |
| Scroll | `h` `j` `k` `l`, `⇧` for a dash, `d`/`u` half page, `gg`/`G` ends |
| Pick a scroll area | `Tab`, or `1`–`9` |

Both activation shortcuts are configurable in Settings.

## Settings

Menu bar icon → Settings. Everything is plain `UserDefaults`, so it can be
scripted too:

```bash
defaults write io.github.aj47.MacOSVimium label-characters asdfghjkl
defaults write io.github.aj47.MacOSVimium include-menu-bar -bool true
```

| Key | Default | Meaning |
| --- | --- | --- |
| `click-shortcut`, `scroll-shortcut` | `⌘⇧Space`, `⌘⇧J` | activation hot keys |
| `label-characters` | `sadfjklewcmpgh` | label alphabet, home row first |
| `is-search-disabled` | `false` | turn off `/` search |
| `hide-labels-when-nothing-is-searched` | `false` | in search, hide labels until you type |
| `include-menu-bar`, `include-dock` | `false` | also label the menu bar and Dock |
| `auto-enable-web-apps` | `true` | switch on Chromium/Electron accessibility |
| `scroll-px-per-ms` | `1.0` | scroll step |
| `dash-speed-multiplier` | `5.5` | `⇧`+`hjkl` multiplier |
| `map-arrow-keys-to-scroll` | `false` | arrows scroll instead of switching areas |
| `auto-deactivate-scrolling` | `true` | leave scroll mode when idle |
| `auto-deactivate-scrolling-delay-s` | `8` | idle delay |
| `scroll-show-numbers` | `true` | number badges on scroll areas |
| `label-font-size` | `12` | label size |
| `hide-cursor` | `true` | hide the pointer while labels are up |
| `play-sound` | `false` | pop on click |
| `chain-clicks` | `1` | `2` turns a repeat click on the same element into a double click |
| `disabled-bundle-ids` | `[]` | apps to ignore |
| `show-menubar-icon` | `true` | keep the menu-bar item |

**Launch at login** is not a defaults key: it registers the app with
`SMAppService`, so the menu item, the Settings checkbox and System Settings →
General → Login Items all show the same state, and changing it in any one of
them is reflected in the others. It is off until you turn it on.

## How it works

1. **Sweep** — walk the frontmost app's accessibility tree
   (`AXUIElementCreateApplication`), batching attribute reads into one round trip
   per element, and keep anything whose role is pressable or that exposes an
   activation action.
2. **Paint** — one transparent panel over all displays draws a label per
   element, plus the search field. Labels are fixed-width over a 14-character
   home-row alphabet, so they are prefix-free: a full label clicks the moment
   it is typed. Search lives behind `/`, so labels and search never collide.
3. **Click** — hide the panel, warp the cursor, post synthetic mouse events,
   which carry modifiers, double clicks and hover state that `AXPress` cannot.

`Sources/MacOSVimiumCore` has the testable parts (tree walking, labelling,
layout, fuzzy search, the click-session state machine); `Sources/MacOSVimium` is
the AppKit shell. [docs/DESIGN.md](docs/DESIGN.md) goes deeper, including the
two coordinate systems and the label-dealing rules.

## Debugging

```bash
.build/debug/macosvimium --dump com.apple.finder   # what a sweep would label
.build/debug/macosvimium --tree com.apple.finder   # raw role tree with actions
MACOSVIMIUM_DEBUG=1 open build/MacOSVimium.app    # log keys, clicks, sweeps
```

`--tree` is what to reach for when an app labels nothing: it shows whether the
app hides its tree, uses roles MacOSVimium does not treat as pressable, or puts
elements outside the window.

## Limitations

- Only as good as an app's accessibility support. Canvas-drawn UI (some games,
  design tools, a few Java apps) exposes nothing to label.
- One panel spans every display; mixed scale factors are untested.
- No labels for status-bar icons, no Mission Control navigation, no custom
  themes yet.

## Prior art

[Vimium](https://github.com/philc/vimium) for the interaction model,
[Vimac](https://github.com/nchudleigh/vimac) and
[Homerow](https://homerow.app) for proving that the accessibility tree is enough
to drive a whole desktop. MacOSVimium is an independent MIT implementation: no
shared code with any of them, and no relation to the Vimium project beyond the
name.

## License

MIT — see [LICENSE](LICENSE).
