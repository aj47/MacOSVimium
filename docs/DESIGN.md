# How MacOSVimium works

Notes on the design, kept because the interesting parts are not obvious and
because "why is my label in the wrong place" is the question every future
contributor will ask.

## The three layers

```
        ┌──────────────┐   sweep    ┌──────────────┐   paint   ┌──────────────┐
        │ accessibility│ ─────────▶ │   targets    │ ────────▶ │    panel     │
        │    tree      │            │ (rect + keys)│           │  (labels)    │
        └──────────────┘            └──────────────┘           └──────────────┘
                                              │ keys
                                              ▼
                                      ┌──────────────┐
                                      │ synthetic    │
                                      │ mouse events │
                                      └──────────────┘
```

1. **Sweep** the frontmost window's accessibility tree and keep the things a
   person could press.
2. **Paint** a letter pill on each of them inside one transparent window.
3. **Click** by posting mouse events at the chosen element's centre.

## Sweeping

`TreeBuilder.targets(forApp:options:)` does a bounded depth-first walk from the
app's focused window (`AXUIElementCreateApplication` →
`AXFocusedWindow`, falling back to the first window). Optional roots add the
app's menu bar and the Dock.

Two things make it fast enough to feel instant:

- **Batched attribute reads.** `AXUIElementCopyMultipleAttributeValues` fetches
  role, title, value, description, help, identifier, position and size in a
  single round trip. Reading them one by one costs eight IPC calls per element,
  which turns a 200-element window from ~40 ms into ~300 ms.
- **Visible rows for tables.** An outline or table is asked for `AXVisibleRows`
  instead of `AXChildren`, so a spreadsheet is not walked row by row off screen.

What counts as pressable:

| Rule | Why |
| --- | --- |
| Role is inherently pressable (`AXButton`, `AXLink`, `AXMenuItem`, `AXTabButton`, `AXTextField`, `AXDockItem`, …) | no action query needed, keeps the common case cheap |
| Role is ambiguous (`AXGroup`, `AXStaticText`, `AXImage`, `AXCell`, `AXRow`, …) **and** it exposes an activation action (`AXPress`, `AXShowMenu`, `AXConfirm`, `AXPick`, `AXOpen`, `AXShowDefaultUI`, `AXShowAlternateUI`) | this is how web links and list rows appear; `AXShowDefaultUI`/`AXShowAlternateUI` are how current macOS exposes pressable rows |

Everything else is skipped but still descended into, so a label never hides
inside a container. Frames smaller than 4 pt, off every screen, or with no
position are dropped.

Post-processing, in `TreeBuilder.finalize`:

- **De-duplicate overlapping hits.** Web content nests `Link > StaticText >
  Image` on the same pixels; keep the richest role.
- **Sort into reading order.** Top-to-bottom with a tolerance of half a row
  height, then left-to-right, so a toolbar row is dealt left to right and a
  column is dealt top to bottom.
- **Borrow text from children.** A list row usually has no title of its own; the
  label lives one or two levels below (`Row > Cell > StaticText`). Grabbing it
  is what makes sidebar items searchable.

## Labels

The alphabet is 14 characters, home row first, then the nearest neighbours:
`s a d f j k l e w c m p g h`. Labels are fixed width — the width needed to
cover the target count — with the **last** character varying fastest:

```
1 char : s a d f j k l e w c m p g h
2 chars: ss sa sd sf sj sk sl se sw sc sm sp sg sh  as aa ad …
```

Fixed width matters because it is prefix-free: while you type, every label
either still matches or is greyed out, and no label is a prefix of another. That
is what lets a typed label click the moment it is complete.

`LabelLayout` places each pill inside the bottom edge of its element, centred,
and pushes it below then above on collision. It returns whether a pill had to
move, which is useful when tuning the anchor rule for a role.

## Session

`ClickSession` is a plain struct, no AppKit, so all the fiddly behaviour is
testable:

- `isSearching` — false by default (label mode); `/` sets it, `Esc` or `⌫` on
  an empty query clears it.
- `query` — the search text. Plain letters go here only while searching.
- `labelPrefix` — the label typed so far: plain letters in label mode,
  `⇧`+letters in search.
- `selection` — index into the currently visible targets, wrapped by
  `Tab`/`↑`/`↓`.
- `matches` — `Search.score` ranks exact, then prefix, then substring, then
  subsequence with a bonus for word boundaries. Whitespace and case are ignored;
  `*` and `;` match everything.

Rendering reads `visibleTargets`, which is `matches` filtered by
`labelPrefix`. Typing a complete label clicks immediately (plain letters in
label mode, `⇧`+letters in search); otherwise `Return` clicks the focused target.

## Clicking

`Clicker.click` warps the cursor to the element and posts
`CGEvent` mouse down/up with the requested modifiers and click count. It does not
use `AXPress`:

- `AXPress` cannot express `⇧` (right click), `⌘` (open link in new tab) or a
  modifier-less double click;
- it does not move the pointer, so hover-dependent UI never updates;
- some apps accept a press but do nothing until a real click arrives.

The overlay is ordered out *before* the events are posted, or the click can land
on the labels instead of the app.

Chained clicks turn a second click on the same element within 700 ms into a
double click (`chain-clicks` setting).

## Scrolling

`ScrollAreaFinder` collects on-screen `AXScrollArea` elements of the focused
window, outermost first, and stops descending when it finds one, so a list
inside a page does not shadow the page. `ScrollController` warps the cursor to
the centre of the focused area (so wheel events land there), then posts pixel
wheel events: `h j k l`, `⇧` for a dash, `d`/`u` for half an area, `gg`/`G` for
the ends (via the vertical `AXScrollBar`'s value when one exists), `1`–`9` to
pick an area. The original cursor position is restored on exit.

## Coordinates

The single most common source of bugs:

| Space | Origin | Direction |
| --- | --- | --- |
| Accessibility, `CGEvent` | top-left of the primary display | y increases downward |
| AppKit (`NSScreen`, `NSWindow`, drawing) | bottom-left of the primary display | y increases upward |

Everything crosses in `Geometry.cocoa(fromAX:)`. The overlay is one panel over
the union of all screens, so converting an element rect to a drawing rect is
`cocoa(fromAX:) − window.frame.origin`.

## Keys

The panel is a `NSPanel` with `.nonactivatingPanel` that overrides
`canBecomeKey`. It becomes key *without* the app becoming frontmost, so the
target app keeps its focus ring and hover state; if the system refuses key
status, `Overlay.show()` falls back to `NSApp.activate`.

Only one object owns `overlay.view.onKey`:
`AppDelegate.installKeyRouter()` and it dispatches to whichever mode is active.

## Permissions and web apps

Accessibility (`AXIsProcessTrusted`) is needed to read other apps' trees and to
post mouse events. The grant is keyed to the code signature, so dev builds
should be signed with a stable identity (`SIGN_ID=… make app`) or the permission
is lost on each rebuild.

Chromium and Electron keep their accessibility tree switched off until a client
asks, because building it is expensive. MacOSVimium sets `AXManualAccessibility` and
`AXEnhancedUserInterface` on those apps when they activate, then waits a moment
before the first sweep. Detection is by bundle id plus the presence of
`Electron Framework.framework` in the app bundle.

## Settings

UserDefaults, kebab-case keys, all registered with defaults in
`Settings.register()` so a fresh install behaves:

```
label-characters  is-search-disabled  hide-labels-when-nothing-is-searched
include-menu-bar  include-dock  auto-enable-web-apps  show-menubar-icon
scroll-px-per-ms  dash-speed-multiplier  scroll-show-numbers
map-arrow-keys-to-scroll  auto-deactivate-scrolling
auto-deactivate-scrolling-delay-s  label-font-size  play-sound  hide-cursor
chain-clicks  disabled-bundle-ids  click-shortcut  scroll-shortcut
```

## Debugging

```bash
.build/debug/macosvimium --dump com.apple.finder   # what a sweep would label
.build/debug/macosvimium --tree com.apple.finder   # raw role/action/geometry tree
MACOSVIMIUM_DEBUG=1 open build/MacOSVimium.app        # keys, clicks, sweeps to stderr
```

`--tree` is the tool for "this app labels nothing": it prints every element
with its actions, which tells you whether the app is hiding its tree
(Chromium/Electron), exposing roles MacOSVimium does not treat as pressable, or
positioning elements outside the window.
