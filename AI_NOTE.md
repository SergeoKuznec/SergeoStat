# Note for the next AI assistant

Task from the owner: document the problem below on GitHub and add a clear note for users.
Delete this file once that is done.

## What happened (2026-12-08, SergeoStat 2.21, MacBook with a notch, macOS 27.2.1)

- *Dynamic bar* was on, but the bar did not move and covered the *Window* menu of the app in front.
- Cause: the app had no Accessibility permission. *Main display* showed *Allow in Accessibility…*.
- After the permission was granted, the menu showed *Dynamic bar: sees the menus* and the owner confirmed
  that it works. No code was changed.
- The app is signed ad hoc, so macOS may stop honouring the permission after an update, even though
  SergeoStat still looks enabled in the list.
- The app had already shown its one-time request for 2.21, and the permission was still missing later:
  a single dialog is easy to miss or dismiss.

## To do first: keep the permission across updates

The owner's main requirement: users must not have to grant the permission again after every new version.
A documentation note alone does not solve that.

- `build.sh` signs with `codesign --sign -` (ad hoc), so every build looks like a different app to macOS.
- Sign every release with the same certificate instead: an Apple Developer ID (paid, also removes the
  first-launch block) or a self-signed *Code Signing* certificate (free). Ask the owner which one.
- The private key must stay in the keychain of the computer that builds releases, never in this repository.
- Not tested yet. Before releasing, build two versions with the certificate, update one to the other and
  check that the permission survives and that the built-in updater (`codesign --verify` in
  `Updater.swift`) accepts the new build.
- Expect one last re-grant when users move from the ad hoc build to the signed one. Say so in the release notes.

## Then: document it

1. README: make this easy to find. Today it is one sentence inside a long bullet under *Features*.
   Add a short troubleshooting section (draft below) and link to it from *Install*.
2. Add the same note to the release notes on GitHub (the latest release and the following ones).
   Publish only after the owner has approved the text.

## Draft of the note for users

### The dynamic bar does not move

The dynamic bar needs the Accessibility permission to know where the menus are. SergeoStat reads
only the positions of the menu titles.

1. Right-click the bar → **Main display**.
2. If you see **Allow in Accessibility…**, choose it and turn SergeoStat on.
3. If SergeoStat is already on in that list (typical after an update): select it, remove it with **−**,
   then add it again with **+**.
4. Switch to another app and keep the pointer off the bar. The menu should now say
   **Dynamic bar: sees the menus**.

On a screen with a notch the readings move across the notch to the right. Without a notch the whole
bar steps to the right.

## Ideas, only if the owner asks

- Show a lasting sign in the bar or panel while *Dynamic bar* is on without the permission.
