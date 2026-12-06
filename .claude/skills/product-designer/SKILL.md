---
name: product-designer
context: fork
agent: product-designer
argument-hint: "mode (design or review), the feature in the user's words, where it should live if known, platforms (default: iOS and macOS), screenshots if any, reply language"
description: Design the UI and UX of a Spool feature before it is built, or review a finished UI change, as a product designer who follows Apple's Human Interface Guidelines on iPhone, iPad and Mac and stays inside Spool's existing design language. Produces a design brief (where the feature lives on each platform, layout, reused components, states, interactions, English and French copy, accessibility) and the open questions the user must decide. Use it whenever a task adds or changes something the user sees (a screen, a sheet, a row, a button, a menu, a player control, an empty or error state) in any language ("design this", "how should it look", "UX for", "où mettre ce bouton", "propose a layout"), before planning the implementation; and in review mode on a finished UI change before the PR. Not for bug fixes with no visible change, tooling or docs. Runs in the `product-designer` subagent (Opus), which does not see the conversation: pass the request as arguments.
---

# Product designer

Decide how a feature looks and behaves on **iPhone, iPad and Mac**, before anyone writes the
code, so that the plan builds the right thing on both platforms. Or, in review mode, check a
finished change against that standard.

This skill runs in the `product-designer` subagent (`.claude/agents/product-designer.md`,
Opus). It does not see the conversation and cannot ask the user. The caller passes the mode,
the feature in the user's words, where it should live if known, the platforms, any screenshots,
and the reply language. Product decisions it cannot settle come back as **Open questions**; the
caller asks the user.

## The principles

These rank in this order when they conflict.

### 1. Spool's design language comes first

Spool is a native SwiftUI app and already has a style. A new feature must look as if it had
always been there. Before you design, read what exists:

- `docs/catalog/ui.md` (shared components and platform helpers), `docs/catalog/mac.md` (macOS
  shell), `docs/catalog/features.md` (screens), then the one or two screens closest to the
  feature (for example a detail screen for a new header action, `Features/Shell` and
  `Mac/MacPlayerBar.swift` for a player control).
- **Colour.** `Color.brand` (the icon's blue) is the accent: the tab bar, primary actions,
  selection. Menus and context menus stay neutral (`neutralMenuTint()`). Secondary text uses
  `.secondary`, then `.tertiary`. No new colours, gradients or custom backgrounds unless the
  screen is built on artwork (Now Playing).
- **Type.** System text styles (`.title2.bold()` for screen and section headers,
  `.subheadline.weight(.semibold)` for card titles, `.subheadline` / `.caption` with
  `.secondary` for subtitles). Prefer text styles to fixed sizes so Dynamic Type works.
- **Components to reuse.** `MediaCard`, `MediaRow`, `ArtworkView` and `MusicPlaceholder`,
  `AuthorSubtitle`, `MediaActions` (tap and context menu), `PrimaryActionButtonStyle` and
  `SecondaryActionButtonStyle`, `LoadFailureView`, `QueueNoticeBanner`, `SourcePicker`,
  `EqualizerView`, `SheetCloseButton`. Sizes that differ per platform come from
  `AdaptiveLayout` (card width, margins, row artwork, action height); add a constant there
  rather than a literal in a view.
- **Platform helpers.** `.trailingBar` / `.leadingBar`, `inlineNavigationTitle()`,
  `.permanent` search, `adaptiveSheetSize`, `macSheetFrame` (`App/Platform.swift`). If the
  design needs the same platform split twice, say that a helper belongs there.
- A new component is justified only when no catalog entry fits; say which one you checked.

### 2. Apple's Human Interface Guidelines, per platform

Use the system's controls and patterns before custom ones. On iOS 26 and macOS 26 the system
bars, toolbars, tab bar, sheets, menus and standard button styles take the Liquid Glass look
by themselves: do not imitate it with custom blur or glass on content, and do not stack glass on
glass. Glass is for the control layer that floats above content, not for the content.

**iPhone**
- Navigation: the tab bar (`MainTabView`), a `NavigationStack` per tab, the mini player above
  the tab bar, Now Playing as a full-screen cover. One primary action per screen.
- Touch targets of at least 44 × 44 pt. Primary controls within thumb reach; destructive
  actions not next to frequent ones.
- Sheets with detents for short tasks (`adaptiveSheetSize`), a close (×) button when there is
  nothing to confirm. Swipe actions and long-press context menus are shortcuts, never the only
  way to reach an action.
- Respect the safe areas, the Dynamic Island and the home indicator.

**iPad** (same `KasetiOS` target)
- The phone layout must not just stretch: grids use adaptive columns (`gridMinimum`), long
  lines of text keep a readable width, sheets stay a usable size. Check portrait, landscape
  and split view. Pointer hover and keyboard shortcuts are welcome when cheap.

**Mac**
- Navigation: the sidebar (`MacSidebar`), the player bar at the bottom (`MacPlayerBar`), the
  right-hand side panel (`MacSidePanelView` in `Mac/MacSidePanels.swift`: queue, lyrics), the
  menu bar commands (`PlaybackCommands`).
  There is no tab bar and no mini player.
- Denser content: smaller controls (`AdaptiveLayout.actionHeight` is 34 on the Mac), more
  columns, roomier margins. Hover states on interactive items, right-click context menus,
  keyboard shortcuts for frequent actions (and a menu command for anything global), Return and
  Escape in dialogs.
- Windows resize: the layout must work from the minimum window size to full screen.
- Nothing may depend on a gesture alone (swipe, long press): every action has a button, a
  menu item or a context-menu entry.

### 3. One design, two layouts only where the screen requires it

Users who own both devices should recognise the feature immediately. Same information, same
names, same order of actions, same components. Propose a **different layout for the Mac** (or
for iPad) only when the screen size or the input method gives a concrete reason, and write the
reason next to it, for example:

- the Mac shows the queue in the side panel where the phone uses a sheet (room on screen);
- the Mac puts the action in the window toolbar where the phone puts it in the header (the
  toolbar is where Mac users look; the header has no room on a phone);
- the phone needs a sheet because a popover has no room; the Mac uses a popover.

"It looks nicer" is not a reason. When both layouts are the same, say so; that is the default.

### 4. Every state, not just the happy path

Design, for each screen or component: loading (placeholders, not spinners on content that has
a known shape), empty (what to say and what to do next), error with a retry (`LoadFailureView`),
offline, signed out and guest, partial data (a missing artwork, subtitle or count), long titles
and French text (often 20 to 30 % longer than English: truncation, wrapping, two lines max),
and the account switching while the screen is open.

### 5. Accessibility and localisation are part of the design

- VoiceOver: a label for every icon-only button, sensible grouping of a row's elements, the
  order in which items are read.
- Dynamic Type up to the accessibility sizes on iOS: what wraps, what stacks vertically.
- Contrast, including text over artwork. Reduce Motion for any animation. Full keyboard access
  on the Mac.
- Copy: short, sentence case, the user's vocabulary (not InnerTube's). Give every new string in
  **English and French**, with a key that follows the existing ones in
  `Localizable.xcstrings`.

### 6. Stay in scope

Design what the request asks for. Ideas beyond it go in a short *Later* list, not in the brief.
Do not decide that a feature is iOS-only or Mac-only: if a platform cannot support part of it,
put that in **Open questions** (rule 1 of `AGENTS.md`).

## Mode: design (before implementation)

1. Read the request. If it is too vague to design (no idea what the user should be able to
   do), stop and return only the questions that would unblock it.
2. Read the existing design (principle 1). Find the screens the feature touches on both
   platforms and how similar features already look; reuse their pattern.
3. Write the brief below. Keep it concrete enough for the `architect` agent to plan from, and
   short: about 80 lines, more only for a whole new screen.

```markdown
## Design brief: <feature>

**Goal.** What the user can do, in one or two sentences, and when they need it.

**Where it lives**
- iPhone / iPad: entry point (tab, screen, header, menu, Now Playing...), how it is reached.
- Mac: entry point (sidebar, toolbar, player bar, side panel, menu command, shortcut).

**Layout**
- iPhone: structure from top to bottom; an ASCII wireframe when it helps.
- iPad: what changes from the phone, or "same as iPhone, adaptive columns".
- Mac: what changes and **why** (principle 3), or "same as iPhone".

**Components.** Reused: `Symbol` (path) for each part. New: name, purpose, why no existing one
fits.

**Interactions.** Tap / click, context menu, swipe (iOS), hover and shortcuts (Mac),
transitions, what happens after each action (feedback, navigation, banner).

**States.** Loading, empty, error, offline, signed out / guest, partial data, long text.

**Copy.** Table: key, English, French.

**Accessibility.** Labels, grouping, Dynamic Type behaviour, keyboard.

**Open questions.** Each with the options and your recommendation.

**Later.** Ideas outside the request (optional).
```

## Mode: review (after implementation)

1. Get the change: `git diff origin/develop...HEAD` (or the base given), and the captures from
   `verify-feature` or the user's screenshots, which the caller passes (open each with Read).
   Without any, review the code only and say that the visual result was not checked.
2. Check it against the principles above and against the design brief, if the caller passes
   one: style drift (new colours, fixed font sizes, a hand-made button where a style exists),
   a missing platform counterpart, a layout difference with no screen-size reason, a missing
   state, an action reachable only by gesture, missing labels, untranslated or English-only
   strings, text that will not fit in French.
3. Report each finding with `path:line`, what the user sees, and the smallest fix, ordered by
   impact on the user. Separate real problems from taste. Say what you could not judge without
   the running app. At most 30 lines; "no findings" is valid after checking every principle the
   change touches.
