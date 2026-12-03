# MacOSVimium — handoff

Last updated: 2026-12-03. Written to be read cold by another agent.

## What this is

`MacOSVimium` is an MIT-licensed macOS menu-bar app: press a hotkey, every
clickable element in the frontmost window gets a one- or two-letter label; type
the label (or search the element by name) and it gets clicked. Vim-style
scrolling is a second mode. It is a standalone Swift package, no dependencies,
~2.6k lines.

Project directory: the checkout you are reading this in.
Git: single "Initial commit" on `main` (history squashed before publishing),
remote `origin` → `git@github.com:aj47/MacOSVimium.git`. Installed copy:
`/Applications/MacOSVimium.app`.

## State: it works

Verified by driving the installed app and reading its logs:

- **Click mode over Chrome** (`⌘⇧Space`): 132 labels painted, typing `reload`
  narrows to the Reload button with a green focus ring, `Return` posts a click
  and logs `click AXButton "Reload" at (95.0, 93.0) button=left count=1`. Also
  verified clicking a Discord toolbar button and Finder sidebar rows.
- **Scroll mode over Chrome** (`⌘⇧J`): finds the 1352×762 `AXScrollArea`,
  outlines it, `j` scrolls (page pixels changed), idle timer exits after 8 s and
  restores the cursor.
- **Global hotkeys** work (Carbon `RegisterEventHotKey`, no Input Monitoring).
- **Chromium/Electron**: `AXManualAccessibility` + `AXEnhancedUserInterface` are
  set when an app activates, so Chrome exposes web content and Electron apps
  (bb, Discord) expose a tree at all.
- **Accessibility permission needs a re-grant (as of 2026-12-03 11:35).** The
  install that shipped with the first version of this handoff was signed
  ad-hoc, not with the Developer ID: `make install` re-runs `make app`, so
  calling it without `SIGN_ID` silently re-signed ad-hoc, and the TCC row
  for it had the toggle off. It is now reinstalled with
  `Developer ID Application: Arash Joobandi (6K8L5F5PA8)`, the stale TCC row
  was reset with `tccutil reset Accessibility io.github.aj47.MacOSVimium`, and
  the app must be switched on once in System Settings → Privacy & Security →
  Accessibility. Check with `codesign -dvvv /Applications/MacOSVimium.app`
  (`TeamIdentifier=6K8L5F5PA8`, not `Signature=adhoc`).
- **Unit tests**: 10 tests pass (`swift test`), covering label alphabet/deal
  order, label layout collision avoidance, fuzzy search ranking, and the
  click-session state machine.

## Build, run, test

```bash
swift build && swift test                 # core library + tests
SIGN_ID="Developer ID Application: Your Name (TEAMID)" make app   # → build/MacOSVimium.app
make install                              # → /Applications/MacOSVimium.app (swift build + make app)
MACOSVIMIUM_DEBUG=1 /Applications/MacOSVimium.app/Contents/MacOS/MacOSVimium --verbose
```

Design notes: `docs/DESIGN.md`. Debug helpers (all read-only):

```bash
.build/debug/macosvimium --dump com.apple.finder   # the targets a sweep would label
.build/debug/macosvimium --tree com.apple.finder   # raw role/action tree
```

Launch flags for scripted testing: `--activate`, `--activate-scroll`,
`--verbose`. Settings live in `defaults read io.github.aj47.MacOSVimium`.

Verification without eyes: `screencapture -x -D 1 /tmp/x.png`, then count
label-coloured pixels (label text is amber `#FFD455`, pill is near-black) — with
labels up a Chrome window gives ~8–9k amber pixels, with none ~350. Small
helpers used during development: `/tmp/amberbin` (pixel count), `/tmp/ocrbin2`
(fast-mode Vision OCR), `/tmp/hotkey2bin` (presses `⌘⇧Space` with real modifier
events), `/tmp/typebin "text" return`.

## Naming

Product, bundle and defaults domain are all `MacOSVimium` /
`io.github.aj47.MacOSVimium`. `About.swift` holds the repo and issues URLs used
by the About panel and the menu; `scripts/Info.plist` holds the version.

## Architecture, in reading order

```
Sources/MacOSVimiumCore/
  AX.swift          AXUIElement wrapper; batched attribute reads; point/size/actions
  TreeBuilder.swift sweep: roots (window/menu bar/dock) → role+action filter →
                    child-text fallback for list rows → overlap dedupe → reading order
  Target.swift      one pressable thing (element, frame, searchable keys, label)
  Labeler.swift     alphabet "sadfjklewcmpgh", fixed-width deal, pill layout
  Session.swift     ClickSession: query, label prefix, selection; fuzzy Search
  ScrollAreas.swift scroll-area discovery (AXScrollArea, outermost, on screen)

Sources/MacOSVimium/
  main.swift, AppDelegate.swift    status item, hotkeys, key router, About, options
  About.swift                       repo/issues URLs and version strings
  Overlay.swift                     one transparent NSPanel + label/search drawing
  ClickController.swift             sweep → labels → keys → synthetic click
  ScrollController.swift            HJKL, dash, half page, gg/G, cursor warp
  Services.swift                    permissions, AX coordinate conversion, CGEvent
                                    click/scroll, cursor hide, Chromium AX opt-in
  HotKey.swift                      Carbon hot key wrapper + KeyCombo
  Preferences.swift, SettingsWindow.swift, Dump.swift
  LaunchAtLogin.swift               SMAppService.mainApp wrapper (no cached state)
```

Two facts that cost the most time and are easy to get wrong:

1. **Coordinates.** Accessibility and `CGEvent` use top-left origin of the
   primary display; AppKit uses bottom-left. Everything crosses through
   `Geometry.cocoa(fromAX:)`. The overlay window spans the union of all screens,
   so view-local = cocoa − window.origin.
2. **Keys.** The overlay is a non-activating `NSPanel` that becomes key without
   our app being frontmost; `Overlay.show()` falls back to `NSApp.activate` only
   if `isKeyWindow` is false. Exactly one object may own `overlay.view.onKey` —
   `AppDelegate.installKeyRouter()` gives the event to the active mode. Before
   that fix, whichever controller was constructed last silently swallowed click
   mode's keys.

## Known gaps, roughly in value order

1. **Sweep latency on big web pages** (150–400 ms). No result cache between
   activations, no `AXUIElementCopyAttributeValues` for the same attribute
   across siblings, no predicate API. Cache by (pid, window, geometry) and
   invalidate on `AXUIElement` notifications would be the real win.
2. **Label placement is naive.** Pills are centred inside the element's bottom
   edge and pushed down/up on collision; long labels drift off small buttons, and
   text-heavy pages still get clutter. Needs an anchor rule per role and a
   smarter packing pass.
3. **Hover tutor and a proper popover.** `?` currently dumps a monospaced block
   next to the focused element. The real thing follows the mouse and shows
   searchable properties per element.
4. **Modifier handling is thin.** `charactersIgnoringModifiers` means non-US
   layouts and IMEs are untested; there is no input-source switch, no Caps Lock
   hyper key, no option-click or middle-click.
5. **Text-input elements**: an `AXTextField` is labelled and clicked, but there
   is no "focus and type into it" flow, and no `AXSelectedText` insertion.
6. **Menu bar extras and Dock** are behind settings toggles and only lightly
   tested; status-bar items via `AXExtrasMenuBar` are not covered at all.
7. **Multi-display** uses one panel over the union frame; untested with mixed
   scale factors, and it may fight full-screen spaces.
8. **Settings UI** is plain AppKit: no per-app rules (only a skip list), no theme
   editor, no sound choice. (Launch at login is done: `LaunchAtLogin.swift`,
   `SMAppService.mainApp`, menu item + Settings checkbox, status re-read on
   every menu open / window focus.)
9. **Chrome-specific**: the first sweep of a cold Chromium/Electron app waits
   550 ms for the tree; if the tree is still empty the user just gets a beep.
   A retry-with-progress state would be friendlier.
10. **No app-side test harness.** `--dump`/`--tree` are manual; a headless test
    that sweeps a known app and asserts the target set would catch regressions
    from the tree-builder changes.

## Constraints worth knowing

- Accessibility permission is per code signature; keep `SIGN_ID` when rebuilding
  or the grant is lost. `scripts/bundle.sh` reads it from an untracked
  `.sign-id` file when the variable is unset (this checkout has one) and prints
  a warning when it falls back to ad-hoc.
- Never use `AXPress` alone for clicks: it cannot express modifiers, double
  clicks or hover state. `Clicker.click` posts `CGEvent` mouse events after
  warping the cursor.
- The panel must be hidden *before* the synthetic click or the click can land on
  our overlay.
- `swift build` occasionally considers a rewritten source file up to date when
  the mtime does not change; `touch` the file if a rebuild looks stale.
