# Settings

Updated 2027-01-01 23:08, at 1.9.

The gear in the popup's header opens settings: launch at login, the folder
ReSign scans for projects, and which iPhone to install to if there are several.

## Sub-features

- **Launch at login.** A switch; the choice survives reinstalls.
- **Scan path.** Change opens a folder picker. The projects in it start building
  right away, and drop into the list one after another the first time it shows.
- **Choosing from a big folder.** On a free Apple account, when more than three apps in the folder are new, the
  popup asks which to keep up to date, and none of them builds until it's answered. The
  rest go to Ignored. Apps added to the folder later don't ask.
  Xcode says whether the account is free. A paid one has no such limit, so everything starts;
  when Xcode doesn't say, ReSign asks.
- **Install device.** Hidden while devicectl lists one iPhone, since there's
  nothing to choose. With more: automatic, or one of them. The
  refresh button re-reads the list; a spinner shows in its place meanwhile.

## How to get to it

Click the menu bar icon, then the gear. The arrow goes back to projects.

## Driving it

`./build.sh drive folder-picked` picks a scratch folder of three projects, and observes
that the rows drop in one after another once and not on the next open, and that the
projects build without waiting for the next check. Then it picks one with five, and observes
that nothing builds until two are ticked, that only those two build, and that the question
survives a relaunch. The folder picker itself, launch at
login and the device list have no check: ReSign has no UI test target.

Last seen by hand: 2026-10-21. Opening settings resizes the popup once.

## Gotchas

- The panel opens with the height and device list it had last time. Starting
  from empty resized the popup three times per open: to the 44pt floor, to
  the measured height, then again when devices arrived. The very first open
  after a launch can still resize, since nothing is saved yet.
- The spinner sits in the same 28pt box as the refresh button it replaces;
  a smaller box made the row change height when loading finished.
