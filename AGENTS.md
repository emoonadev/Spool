# Contributor and agent guide

Instructions for anyone, human or AI agent, who changes this repository. `CLAUDE.md` is a
symlink to this file, so Claude Code, Codex and other agents all read the same rules. Edit
`AGENTS.md` only; never replace the symlink with a copy.

Spool is a native SwiftUI YouTube Music and YouTube client for **iOS/iPadOS and macOS**, built
from one codebase with XcodeGen. See [`README.md`](README.md) for the architecture and
[`ROADMAP.md`](ROADMAP.md) for what is planned.

## Hard rules

Every pull request must follow these four rules. A PR that breaks one is not ready to merge.

### 1. Every feature ships on iOS and macOS

Spool is one app on two platforms. A feature, enhancement or fix must work on **both** the
`KasetiOS` and `KasetMac` targets in the same PR.

- Put logic, models, parsers and playback code in shared folders (`Core/`, `Playback/`,
  `Auth/`, `Features/`). They are compiled into both targets.
- Platform-specific UI goes in the right shell: `Features/Shell` and the iOS-only views excluded
  from `KasetMac` in `project.yml` for iOS, `Sources/Mac/` for macOS. When a feature appears in
  the iOS shell (tab, Now Playing, mini player), add its macOS counterpart (sidebar, player
  bar, side panel), and the reverse.
- Prefer the cross-platform helpers in `Sources/App/Platform.swift` (`PlatformImage`,
  `.trailingBar`, `inlineNavigationTitle()`, ...) to inline `#if os(...)` blocks. Add a new
  helper there when you need the same platform split more than once.
- Use `#if os(iOS)` / `#if os(macOS)` only for APIs that do not exist on the other platform,
  and keep a reasonable behaviour on both sides of the condition.
- Strings go in `Localizable.xcstrings` with English and French values, on both platforms.

**The only exception** is a feature that the contributor explicitly declares platform-specific,
because the platform cannot support it (for example lock-screen controls on iOS, or menu bar
commands on macOS) or because it is out of scope by decision. In that case the PR description
must say so in a **Platform scope** line, with the reason, for example:

> Platform scope: iOS only. Visual Intelligence is not available on macOS.

Agents must never decide on their own that a feature is single-platform. If you cannot see how
to support the other platform, ask the contributor instead of skipping it.

### 2. The PR sets the version (major, minor or patch)

The version lives in `project.yml` as `MARKETING_VERSION`, in full (`MAJOR.MINOR.PATCH`,
[Semantic Versioning](https://semver.org)). The PR chooses it; the release workflow only reads it.

- **Choose the smallest step that fits the work:**
  - **Major** (`1.4.2` → `2.0.0`): breaking or very large changes. Examples: a change that drops
    saved data, settings or sign-in sessions, a migration users notice, raising the minimum OS
    version, removing a feature, a full redesign of the app.
  - **Minor** (`1.4.2` → `1.5.0`): a new feature, something users could not do before.
  - **Patch** (`1.4.2` → `1.4.3`): everything else. Improvements to existing features, bug
    fixes, performance work, refactors, localization and tooling.
  - Documentation-only PRs (`*.md`, `docs/`) are not released and keep the version.
- **The step is relative to `main`, the released version, not to `develop`.** Every change waiting
  in `develop` ships together in the next release.
  - If `develop` has the same version as `main`, the PR bumps it one step.
  - If `develop` is already above `main`, the PR keeps that version, unless its change needs a
    bigger step than the one already made. Example with `main` at `1.4.2` and `develop` at `1.4.3`:
    a bug fix keeps `1.4.3`, a new feature sets `1.5.0`.
- **Set both app targets together**: `KasetiOS` and `KasetMac` must always have the same
  `MARKETING_VERSION`. Leave `CURRENT_PROJECT_VERSION` alone; the release workflow stamps the
  build number.
- CI fails when the version is not above the latest release
  (`.github/scripts/version.sh --unreleased`).
- If `develop` moved while the PR was open, rebase and apply these rules again.
- State the step and the reason in the PR description, for example
  `Version: minor, 1.4.2 → 1.5.0 (new feature: artist mixes)` or
  `Version: patch, 1.5.0 unchanged (develop is already above main 1.4.2)`.

### 3. Everything is in English

Code, identifiers, comments, commit messages, branch names, PR titles and descriptions,
documentation and these instructions are written in English. User-facing strings are the only
exception: they are localized through `Localizable.xcstrings` (English is the source language,
French is the translation).

### 4. Every PR targets `develop`

All work lands on `develop` first; `main` is the release branch and never receives a PR.

- Branch from `develop` and open the PR against `develop` (it is the default branch, so
  `gh pr create` and the GitHub UI pick it automatically). Never open a PR against `main`.
- `develop` is protected: no direct pushes, no force pushes, and CI must pass. It only changes
  through a PR merged by the maintainer. Agents open PRs but never merge them.
- Once a day, the *Merge develop into main* workflow (`.github/workflows/sync-main.yml`)
  fast-forwards `main` to `develop` when `develop`'s CI is green, then triggers the release.
  Never push or merge into `main` by hand.

## Reuse before writing

Do not rewrite code that already exists. Where similar code exists in two places, extract it
before you add a third copy.

- **Code map.** `Core/API` holds the InnerTube clients, `Core/Parsers` turns their JSON into
  `Core/Models`, `Playback` holds the two web players and their mirrored state, `Auth` sign-in,
  `Intents` App Intents, `App` the entry point, `AppEnvironment` and the platform helpers
  (`App/Platform.swift`), `Features/Components` the shared views and modifiers, `Features/<Name>`
  the screens, `Features/Shell` the iOS shell and `Mac/` the macOS shell.
- **Catalog.** [`docs/catalog/`](docs/catalog/README.md) lists every reusable symbol in one line
  (name, file, purpose, tags), split by domain. Before you create a type, helper, view, parser
  or model, read the catalog index and the matching domain file, then open only the two or
  three files that look relevant. Do not explore the repository broadly for this.
- **Reuse scout.** For a task that creates new code (not a bug fix or a text change), Claude Code
  can delegate this lookup to the `reuse-scout` agent (Haiku, read-only).
- **Refactor candidates: ask first.** When a task runs into code that should be extracted or
  unified (duplicated logic, parallel types, copies a shared helper would replace), do not
  refactor on your own, and do not quietly add one more copy either. Stop and ask the user,
  saying what is duplicated (symbols, paths, number of copies), the extraction you propose, and
  your recommendation among:
  1. **Separate PR first**: a `refactor/` PR, then the task on top of it. Best when the refactor
     touches files outside the task or many call sites.
  2. **Same PR**: the refactor as its own commit, before the task's commits. Fine when it is
     small and stays within the files the task touches.
  3. **Not now**: the task follows the existing pattern, and the PR description lists the
     candidate under *Refactor candidates* so it is not lost.

  Wait for the answer before writing code that depends on it. In automated runs, where nobody
  can answer (GitHub Actions), take option 3.
- **Doc comments.** Give every new non-private type, every helper added to a system type, and
  every member you add to `AppEnvironment`, a one-sentence `///` doc comment saying what it is
  for. The catalog is built from them. `AppEnvironment` is the hub most screens go through
  (`contentScope`, `libraryScope`, `accountRevision`...): its documented members are in the
  catalog, so read them before writing a screen that loads personal data or reacts to a
  sign-in, an account switch or a library change.
- **Regenerate** with `python3 .github/scripts/catalog.py` after adding, renaming or moving
  symbols (Claude Code does it automatically after each Swift edit). Do not edit
  `docs/catalog/*.md` by hand.
- **Guardrails.** `.github/scripts/check-reuse.sh` fails when the catalog is stale, when a new
  symbol has no description, when a group of enums with the same cases grows beyond
  `.reuse-baseline.json` (the short duplicates jscpd cannot see, like the load `Phase` enums),
  or when duplicated lines in `Sources/` go above the threshold in `.jscpd.json` (jscpd). Run it before every PR (Workflow, step 5); CI runs the same script, so
  nothing depends on a tool you use. Claude Code also reports clones in the code you just wrote
  through a hook, as you edit. Lower the threshold and the baseline when you remove
  clones; never raise them to make a PR pass, except for an enum duplicate the user accepted
  with *Not now* (see *Refactor candidates*).

## Claude Code: phases run in subagents

This section applies to interactive Claude Code sessions only. Automated runs (GitHub Actions,
`.claude/github-bot.md`) and other agents ignore it.

The main session orchestrates: it talks with the user, asks the questions only the user can
answer, hands each phase to the subagent that fits it, and chains the phases of the workflow
without waiting to be told. The work itself runs in subagents, each on the model fixed in
`.claude/agents/`, whatever model the main session runs on.

| Phase | Subagent | Model |
| --- | --- | --- |
| Exploration, search, how something works today | `explorer` | Haiku |
| Finding code to reuse before writing new code | `reuse-scout` | Haiku |
| Catalog descriptions | `catalog-describer` | Haiku |
| UI and UX design of a feature, or design review of a UI change | `product-designer` (`/product-designer`) | Opus |
| Planning, architecture, obscure bug diagnosis, multi-file refactor, unclear task | `architect` | Opus |
| Implementing a plan, tests, mechanical changes, CI-guided fixes, commits | `implementer` | Sonnet |
| Reviewing a finished change with a clean context, before the PR | `reviewer` | Opus |
| Driving the running app to verify a feature | `verifier` (`/verify-feature`) | Sonnet |

The project default is `opusplan` (`.claude/settings.json`) for the main session. It does not
decide who does the work: never ask the user to switch models for a phase the table covers;
delegate it.

Keep discovery off Opus. When planning, read the code map and the catalog first, then hand the
open questions (how does X work today, which files does Y touch) to the `explorer` agent and
plan from its summary. Open a file yourself only to settle a detail the summary leaves unclear.

Commits and PR descriptions carry the attribution pinned in `.claude/settings.json`
(`Co-Authored-By: Claude Sonnet 5.5`): the code is written by the `implementer` (Sonnet). Update that line
when the Sonnet version changes.

`/verify-feature` runs in the `verifier` subagent (`context: fork` in its skill), which keeps the
snapshots and screenshots out of the main conversation. The subagent cannot see the conversation
or ask the user: pass what to verify, the platforms and the report language as arguments, and it
reports back anything that needs the user.

`/product-designer` runs in the `product-designer` subagent the same way. Pass the mode (design
or review), the feature in the user's words, the platforms and the reply language (and, in
review mode, the brief and the captures). Ask the user its open questions before planning, and
give the resulting brief to the `architect` agent.

How the main session runs a task:

1. Identify the phases the task needs, in workflow order (design, plan, implement, review,
   verify, PR), and run each one in its subagent. Pass each subagent what it needs, since it
   does not see the conversation: the request in the user's words, the decisions already taken,
   and the path of the brief or plan it builds on. Save a plan to a file before handing it to
   the `implementer`.
2. Stop only for what the user must decide: open questions from a brief or a plan, refactor
   candidates, the verification choice (workflow, step 8). Then continue without waiting for a
   "go".
3. The main session does only the small glue itself: branches, pushes, the PR, reading a
   subagent's report and relaying what matters. It does not write feature code itself.
4. Check again along the way: if the `implementer` reports a design problem, or the same
   failure survives two attempts, hand it back to the `architect`, then give the corrected
   plan to the `implementer`.
5. The user can always ask for a phase to run in the main session instead; that applies to the
   current task only.

## Workflow

1. Branch from `develop` with a descriptive prefix: `feat/`, `fix/`, `refactor/`, `perf/`,
   `docs/`, `ci/`, `chore/` (for example `feat/sleep-timer`).
2. **Design first** when the change adds or changes something the user sees (a screen, a
   sheet, a control, a menu, an empty or error state): run `/product-designer` in design mode
   before planning, settle its open questions with the user, and build from its brief. It
   follows Apple's Human Interface Guidelines on iPhone, iPad and Mac, stays inside Spool's
   existing design language, and gives the Mac a different layout only when the screen size
   or the input method requires it.
3. Make the change on both platforms (rule 1) and choose the version step (rule 2).
4. Run `xcodegen generate` after adding, removing or moving files. The Xcode project is
   generated and not committed.
5. Before opening the PR, run `.github/scripts/check-reuse.sh` (needs Node.js): it regenerates
   the catalog, then checks that every symbol has a description and that duplicated code stays
   under the threshold. This is the same check CI runs. Then build both targets and run the
   tests (see below).
6. Get a review with a clean context (see *Review before the PR*) and fix what it finds.
7. Update `README.md` (features, limitations) and `ROADMAP.md` (move items to *Shipped*) when
   the change affects them.
8. **Verify**, when the change has behaviour the user can see (not for tooling, docs or a pure
   refactor): ask the user whether to run `/verify-feature` or to verify by hand. Do not choose
   for them. If they pick the skill, run it (the `verifier` subagent): pass what to verify, the
   platforms and the report language, and read its result. It stores the captures on an
   `assets/<run>` branch and writes the Markdown that embeds them (`pr-assets.md`) for the PR. If
   they verify by hand, wait for their answer, and write in *Testing* that they verified it.
   When step 2 produced a design brief, then run `/product-designer` in review mode with the
   brief and the captures (the skill's, or screenshots the user gives), and fix what it finds.
9. Open the PR against `develop` (rule 4) yourself, without asking, as the last step of the
   flow, and give the user its link. Put `pr-assets.md` under *Verification* in the description
   when the skill ran. Keep it focused on one topic. You never merge it: the maintainer reviews
   and merges it; the daily job ships it to `main`.

### Build and test

```bash
xcodegen generate

# iOS: build and run the unit tests
xcodebuild test \
  -project KasetiOS.xcodeproj -scheme KasetiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  CODE_SIGNING_ALLOWED=NO

# macOS: build
xcodebuild build \
  -project KasetiOS.xcodeproj -scheme KasetMac \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

CI (`.github/workflows/ci.yml`) runs the same two jobs on every PR and on every push to
`develop` and `main`. Both must pass.

### Review before the PR

Build, tests and the reuse check show that the code does what its author wrote. They do not show
what the author forgot, and the author's own re-reading shares the same blind spots. So the
finished change gets a review by someone who did not write it, with a clean context.

- **In Claude Code**: run the `reviewer` agent (Opus, read-only) in a subagent, so it does not
  see the session. Give it only the request, in the user's words, and the base branch if it is
  not `origin/develop`; not your reasoning, which would give it your blind spots. Fix the
  defects it reports, or say in the PR why you did not.
- **Anyone else**: have a person or another agent that did not write the change read the diff
  against the checklist below.

Review checklist (apply every item the change touches):

1. **Account and state.** A screen that loads personal data reloads when the account, the
   channel, the sign-in state or the library changes (`contentScope`, `libraryScope`), not only
   on sign-in. Check it with the screen already open, and with the Mac sidebar, whose views stay
   mounted. Check the signed-out and guest states.
2. **Cancellation and lifecycle.** A `try?` or a catch-all must not turn a `CancellationError`
   (row scrolled away, view closed, task replaced) into a lasting state such as "no more pages".
   Results that arrive after the scope changed are dropped. No unstructured `Task {}` that
   outlives its view, no duplicate load on appear.
3. **Both platforms.** The macOS counterpart exists (sidebar, shell, window) and behaves the same;
   views excluded from `KasetMac` are not referenced from shared code.
4. **Failure, empty and slow.** Offline, an error with a retry, an empty list, a partial page, a
   response with a missing field. Strings in English and French.
5. **Refactors.** The behaviour is unchanged, including the defects the old code had: moving a
   bug into a shared helper spreads it. Every caller is checked.
6. **Duplication.** Code or types that copy existing ones are extracted, or listed under
   *Refactor candidates* with the user's agreement.
7. **Privacy.** No cookies, tokens, account identifiers or personal responses in code, logs or
   fixtures. Writes to the user's account are deliberate.
8. **Tests.** They cover the behaviour that can break (the edge and the failure), not only the
   happy path, and they fail if the change is reverted.

### Commits

- Short imperative subject line, under about 72 characters (`Add sleep timer to Now Playing`).
- One logical change per commit when practical; explain the why in the body if it is not
  obvious.

### Pull request description

Include:

- **Summary**: what changed and why.
- **Version**: major, minor or patch, with the reason, and the old → new version or
  unchanged (rule 2).
- **Platform scope**: `iOS and macOS` (default), or the platform-specific exception and its
  reason (rule 1).
- **Testing**: what you built and ran, on which platforms and devices.
- **Verification** (when the change has visible behaviour): the captures the skill embedded
  (`pr-assets.md`), or that the maintainer verified it by hand. Mac captures only if they show no
  account data: the repository is public.
- Screenshots for UI changes, on both platforms when the UI differs.
- **Review**: that the clean-context review ran (and the design review, for a UI change), and
  what it found and you fixed or left.
- **Refactor candidates** (when there are any): duplicated code noticed but left for later, with
  paths.

## Project conventions

- **Swift 6** with strict concurrency, SwiftUI first, iOS 26 / macOS 26 deployment targets.
- **Each playback web view is the single source of truth for what it plays.** Music plays in
  `WebPlayer` (`music.youtube.com`) and YouTube videos in `YouTubePlayer` (`www.youtube.com`).
  Native UI sends commands to the player and draws its mirrored state (`PlaybackState`,
  `YouTubePlaybackState`); never keep a parallel player state. Only one of the two plays at a
  time: `AppEnvironment` pauses the other one and gives Now Playing, the lock screen and the
  media keys to the engine that played last.
- **Everything else goes through the InnerTube API.** Verify an endpoint against the real
  service (or Kaset's `api-explorer`) before writing a parser, and add a parser test with a
  sanitized fixture under `Tests/KasetiOSTests/Fixtures`.
- **Privacy**: never commit cookies, tokens, account identifiers or captured personal
  responses, and never log them. Fixtures use placeholders only.
- Add or update tests for parsers, state and logic you change. UI-only changes do not need
  unit tests but must be checked on both platforms.
- Do not rename targets, schemes, bundle identifiers or the `Kaset*` code names unless the PR is
  explicitly about that; the visible app name is `Spool`.
