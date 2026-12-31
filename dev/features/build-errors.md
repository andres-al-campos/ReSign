# Build failure messages

Updated 2026-12-31 16:12, at 1.9.

When a rebuild fails, ReSign's message says what went wrong and how to fix it,
and labels the failure Build or Install.

## Sub-features

- Known failures get a written message: signed out of Xcode, missing or expired
  profile, code signing, a phone that left Wi-Fi, a locked phone, iOS newer than
  Xcode, the free-account limit of 3 apps, a missing build tool.
- When nothing matches and a project's build.sh exits with its own message
  (its `die()`), that message is shown, headline and fix, rather than "Check
  the build log".
- A build.sh `error:` line is shown with the indented lines under it, where
  the fix is, so a generic devicectl line above it (like error 3002) isn't
  the message.
- A failure after the script prints "Installing to …" is labelled Install.
- A build refused because the iPhone is locked waits, and runs by itself once it's unlocked. ReSign asks
  the phone for 5 minutes, then again when it rejoins Wi-Fi and every 2 hours. Applies *It picks up on
  its own*.
- Messages say "Your iPhone", or the phone's name when devicectl lists several.
- Warnings never decide the cause: a warning that names a path like
  `…/_CodeSignature` doesn't read as a signing failure.
- The saved build log keeps a build.sh error's indented lines too, so the fix
  is in the log as well as the message.

## How to get to it

Rebuild a project while its build would fail, e.g. with the iPhone locked.
The message shows on the project row and in the notification.

## Driving it

`./build.sh drive build-errors` compiles the classifier alone and runs it on
saved outputs in `tests/drive/build-errors/fixtures/`. It observes the message and
phase for each.

`./build.sh drive locked-phone` runs the real scheduler on a scratch project against a stand-in `xcrun`
whose phone is locked. It observes one refused install, no retry while locked, and a rebuild after the
unlock. A real locked iPhone is by hand.

## Gotchas

- Renaming a project's folder leaves Xcode warning about every file its build
  cache made under the old path. Those warnings name `_CodeSignature` and
  `embedded.mobileprovision`; matching patterns against them mislabelled a
  free-account install refusal as "Code signing failed".
- devicectl's locked error names a `DeveloperDiskImages` path, so the locked
  check must come before the disk-image one or it reads as "iOS too new".
- The install marker is the shared "Installing to " prefix: `_template` prints
  "→ Installing to device …", ios-template prints "Installing to the phone…".
- `devicectl-locked.txt` is reconstructed from devicectl's error format, not
  captured; `ansa-locked.txt` follows Ansa's build.sh text with the progress
  lines abbreviated.
- devicectl words the disk-image failure more than one way. Xcode 26.3 with
  an iOS 27 phone says "developer disk image could not be mounted" (error
  12040); `timekeep-ddi-12040.txt` is that output, captured 2026-10-21.
