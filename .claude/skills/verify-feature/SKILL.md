---
name: verify-feature
context: fork
agent: verifier
argument-hint: "what to verify, platforms (default: iOS and macOS), recording or screenshots, report language, PR number if the PR already exists"
description: Verify the feature or fix currently being worked on by driving the real Spool app on the iOS simulator and on macOS with the agent-device CLI, saving screenshots as evidence, or a screen recording when asked, and putting them in the pull request (uploaded to an assets/ branch and embedded as images). Use it whenever the user wants to check, test, verify, demo or see a change in the running app ("verify this feature", "does it work?", "show me", "take screenshots", "record a video of it", in any language), even if they do not name a tool. Also use it before reporting a UI change as done. Not for unit tests or code review. Runs in the `verifier` subagent (Sonnet), which does not see the conversation: pass what to verify as arguments.
---

# Verify a feature in the running app

Drive the build of **this checkout** and prove what the user would see. Tests and a successful
build do not show that a button is there or that tapping it does the right thing.

This skill runs in the `verifier` subagent (`.claude/agents/verifier.md`, Sonnet), so that the
snapshots and screenshots stay out of the main conversation. The subagent does not see the
conversation and cannot ask the user anything. The caller passes in the arguments: what to
verify (the feature, where it lives, what it should do), the platforms, screenshots or a
recording, the language of the report, and the number of the pull request when it already
exists. Whatever needs the user (an approval, the keychain
password, a missing description) is reported back to the caller, who asks.

Requirements: `agent-device` (`npm install -g agent-device`), Xcode, XcodeGen. Run
`agent-device help workflow` if a command below behaves differently from what you expect.

## 1. Decide what to check

- Take the feature from the arguments. Otherwise read the change:
  `git diff origin/develop...HEAD --stat` and `git status`. If neither shows a feature, stop and
  report that you could not tell what to verify.
- Read the changed views to find where the feature lives and what its labels are.
- Write a short checklist before touching the app: each step, and what should be on screen
  after it. Deciding the expected result first stops you from accepting whatever appears.
- Cover **both iOS and macOS** (Spool ships every feature on both). Skip one only if the user
  asked, or the feature was declared platform-specific.
- **Evidence mode:** screenshots by default. Record the screen only when the user asks for a
  video or recording (then still take the final screenshot).

## 2. Start a session

```bash
.claude/skills/verify-feature/scripts/session.sh start ios   # or: mac
```

It builds the checkout, installs or launches it, and opens the session `verify-ios` or
`verify-mac`. Use a timeout of 10 minutes: a first build is slow. Do one platform at a time.

On macOS, run **every** command through `.claude/skills/verify-feature/scripts/mac.sh` instead
of `agent-device`, without `--session` (for example `mac.sh snapshot -i`). It selects the native
backend (the default one hangs on this app) and a separate daemon that actually reads that setting.

If macOS asks for the keychain password when the Mac build launches, report it so the caller
tells the user to choose **Always Allow**: the build is signed with their development certificate, so it should be asked
only once. Never ask for the password in chat.

**The Mac app is signed in to the user's real account.** Navigating is safe. Playing or
searching changes their history, recent searches and queue, so do it only when the feature
needs it, and say so in the report. Anything that writes to the account (like, subscribe,
comment, playlist edit, delete) needs the user's approval, which you cannot ask for: skip that
step, mark it *not checked (needs approval)* and say so in the report. Prefer the iOS simulator
for such flows.

## 3. Navigate

```bash
agent-device snapshot -i --session verify-ios                  # elements and their @refs
agent-device press 'role=button label="Search"' --settle --session verify-ios
agent-device fill 'role=search' 'text' --settle --session verify-ios   # macOS: role=text-field
agent-device wait text "Expected" 15000 --session verify-ios
agent-device find text "Expected" exists --session verify-ios  # check without clicking
```

- Navigate with snapshots (text), not screenshots: refs and labels are how you act.
- **Check the source first.** The app reopens on Music or YouTube, whichever was last used (the
  `Music` / `YouTube` control at the top). On iOS the other source's tabs can stay in the tree,
  and tapping one hits whatever visible tab sits at the same position. Switch source, then
  snapshot again, and confirm the screen title after every tab change.
- If a selector is ambiguous (tab bar buttons appear twice), use the `@ref` from the snapshot.
- After a `--settle` action, continue from the printed diff; refs go stale after a change.
- **While audio or video plays, drop `--settle`** (it stalls for 10 s); use `wait` instead.
- On iOS, the Home snapshot includes the hidden YouTube Music web page (`[webview]`, elements
  marked `[covered]`). Ignore those and use the native elements.
- If an element has no usable label, take a screenshot and tap by coordinates, and mention
  the missing label in the report: it is probably an accessibility gap.

## 4. Capture evidence

Save under `build/verify/<yyyy-mm-dd>-<feature-slug>/` (git-ignored), numbered in step order:

```bash
agent-device screenshot build/verify/<run>/ios-01-search.png --session verify-ios
```

Take one at each checklist step that has a visible result. **Open every image with Read** and
compare it with the expected result: a saved file proves nothing until you have looked at it.
Check for clipped text, overlaps, empty states and wrong language, not only presence.

Recording, only on request:

```bash
agent-device record start build/verify/<run>/ios-flow.mp4 --session verify-ios
# ... perform the steps ...
agent-device record stop --session verify-ios
agent-device record contact-sheet build/verify/<run>/ios-flow.mp4 --out build/verify/<run>/ios-flow-sheet.png
```

macOS records differently (the native backend cannot): start the script in the background for a
fixed number of seconds that covers your steps, drive the app, and `wait`, all in **one** command.
Then build the contact sheet with `agent-device record contact-sheet`, as above.

```bash
.claude/skills/verify-feature/scripts/record-mac.sh 20 build/verify/<run>/mac-flow.mp4 &
sleep 2; .claude/skills/verify-feature/scripts/mac.sh press 'role=button label="Explore"' --settle
wait
```

It records the window's rectangle on screen, so another window on top ends up in the video:
check the contact sheet for that before sharing it.

You cannot watch an MP4, so Read the contact sheet to confirm the recording shows the flow.
The sheet samples frames: do not claim anything about animation smoothness from it. Always
stop a recording you started, including after a failed step.

## 5. Put the captures in the pull request

The captures go to the pull request itself, as images on its page, not as a link to follow. The
script stores the files on the branch `assets/<run>` (so nothing is added to the app's history)
and writes a Markdown block that embeds them in `build/verify/<run>/pr-assets.md`:

```bash
# The PR already exists (its number is in your arguments): the block is posted as a comment.
.claude/skills/verify-feature/scripts/upload-assets.sh --pr <number> build/verify/<run> ios-01-search.png mac-01-health.png
# The PR is not open yet (the usual case: the flow opens it after verification): no --pr.
.claude/skills/verify-feature/scripts/upload-assets.sh build/verify/<run> ios-01-search.png mac-01-health.png
```

Without `--pr`, the caller puts the content of `pr-assets.md` in the body of the PR it opens:
return its absolute path in the report. **The repository is public** and an upload cannot be fully
taken back, so name each file yourself, never a whole folder, and only after opening it:

- iOS simulator captures are fine when the app is signed out. Signed in, treat them like the Mac.
- Mac captures only when they show no account data: no name, avatar, playlists, history,
  library, recommendations or playing track. Settings screens are usually fine.
- Never upload logs, reports or anything else; the script only takes images and videos.

List in the report what stayed local and why. The user removes a branch with
`git push origin --delete assets/<run>`. Never open a pull request from it.

## 6. Close and report

```bash
.claude/skills/verify-feature/scripts/session.sh stop ios    # or: mac
```

Run it even when a step failed. It shuts down a simulator it booted and reopens the user's
installed Spool if it had to quit it.

Report in the language of the arguments (or the one they name):

- A table with one row per checklist step and a column per platform: passed, failed, or not
  checked (with the reason). Never mark a step passed without an observation that shows it.
- Where the captures went: "posted on PR #N", or the absolute path of `pr-assets.md` for the
  caller to put in the PR body; plus the link to the `assets/<run>` branch and the absolute
  paths of the screenshots and recordings.
- For a failure: what you expected, what you saw, and the likely cause. Do not change the
  code: you have no edit tools, and the caller decides what to do.
- Anything the run changed on the user's account.

Screenshots of the Mac app can show personal data (account name, playlists). Those stay local;
the caller checks with the user before attaching one to a pull request or sending it anywhere.
