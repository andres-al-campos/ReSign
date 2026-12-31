# Watching projects

Updated 2026-12-31 16:16, at 1.9.

ReSign lists every iOS project under the folder picked in Settings and keeps
each one rebuilding, wherever it sits under that folder.

## Sub-features

- Finds iOS projects up to three folders below the scan folder, by their
  `.xcodeproj`, or `project.yml` for a cleaned XcodeGen project.
- A project moved or renamed under the scan folder keeps its build history,
  expiry and ignored flag. Every rebuild, timed or asked for, and Open Project
  in Xcode look the project up on disk first, so a move never needs a relaunch. A project moved while ReSign is closed is matched at the next launch the same way.
- ↻ in the popup rescans by hand.
- Swiping a row left shows Ignore (or Watch on an ignored one). Right-clicking the row, or
  VoiceOver's actions on it, does the same without the swipe.

## How to get to it

Pick the folder in Settings → scan folder. The popup lists what it found.

## Driving it

`./build.sh drive moved-project` builds the project store alone against a
scratch folder and scratch settings, renames the project's parent folder, and
observes that the next build uses the new path with the history kept.

`./build.sh drive popup-focus` renders the real popup off-screen with a scratch project
list, and observes that it opens with nothing focused each time, so no focus ring shows
before a key is pressed, while Tab's key view step still reaches a control. A real Tab is by
hand: the drive's window can't become key.

`./build.sh drive popup-height` renders it with three apps through a build that starts, fails and
succeeds, and observes that the popup keeps one height and never scrolls.

## Gotchas

- A rescan matches a moved project to its saved entry by path, then by name
  when exactly one saved entry has that name. Two moved projects with the same
  name start fresh.
- A folder that can't be read during a rescan drops its projects and their
  history; only an unreadable scan folder as a whole keeps the old list.
