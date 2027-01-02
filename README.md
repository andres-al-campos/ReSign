<div align="center">

<img src="Sources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" alt="">

# ReSign

**Keep your vibe-coded iOS apps from expiring.**

<a href="https://github.com/andres-al-campos/ReSign/releases/latest"><img src="docs/download.svg" height="52" alt="Download for Mac"></a>

Free and open source · macOS 14 or later · [Build from source](#option-2-build-from-source)

| Watching | Rebuilding |
|:---:|:---:|
| ![ReSign's menu bar popup: three apps, each with when it was built and when it expires](docs/watching.jpg) | ![Ansa rebuilding from the popup](docs/rebuilding.jpg) |

</div>

Sideloaded apps stop opening when their signature runs out. ReSign watches your Xcode projects from the menu bar and re‑signs each app with a fresh build as soon as it runs out. If Xcode has signed you out or your iPhone is out of reach, it warns you and rebuilds the app on its own as soon as it can.

## Why ReSign

[AltStore](https://altstore.io) and [SideStore](https://sidestore.io) also refresh apps before their week is up. They are app stores that run on your phone, for apps you install through them. ReSign is for apps whose code is on your Mac:

- **It works from your Xcode projects.** Nothing to export and nothing to add to the phone. Each rebuild uses the code as it is now.
- **It stays out of the way.** ReSign asks for you only when something stops it, and says so once instead of once per app.
- **It says how to fix it, then carries on.** A problem comes with what to do, with a button to the right place when there is one. Once it's fixed, ReSign runs the waiting builds by itself.

## Features

### Rebuilding

- **Finds your apps.** Pick the folder your projects are in. ReSign lists each iOS app with when it was built and when it expires.
- **Rebuilds when the signature runs out.** One minute after an app expires, ReSign rebuilds and installs it. Any earlier and Xcode reuses the old signature, so the date wouldn't move. When ReSign doesn't know the expiry, it rebuilds six days after the last build, a day before a free account's week is up.
- **Checks on its own.** At least every 2 hours, and whenever the Mac wakes.
- **Rebuild now.** A button beside each app.
- **Ignore a project.** It stays in the list and isn't rebuilt.

### When something is wrong

- **Banners.** A problem that stops every app shows once, at the top of the popup, until it's fixed: Xcode older than the phone's iOS, macOS that has to be updated before Xcode, Xcode signed out, or a license to accept. Each has a button to the place that fixes it.
- **Signed out of Xcode.** Builds that would fail wait. You get one notification. They start after you sign back in: at once if you came from ReSign's button, or within a minute.
- **Failures explained.** Known ones get a written message: missing or expired profile, code signing, a phone that's locked or off Wi-Fi, a missing build tool, or the free account's limit of three apps. Each is marked Build or Install, so you know which half failed.
- **Your own script's message.** If a project's `build.sh` stops with its own message, ReSign shows that one.
- **Menu bar icon.** Red while something stops installs. Being signed out turns it red only once a build is waiting or due within 24 hours.
- **Sign-in log.** Each time Xcode signs out or in is recorded with what was running then, to help find what signs you out.

### Settings

- **Launch at login**, kept across reinstalls.
- **Projects folder.**
- **Install device.** Shows when Xcode knows two or more iPhones: automatic, or the one you pick.

## Compatibility

- **Mac:** macOS 14 or later, with Xcode signed in to an Apple account (free or paid).
- **iPhone:** connected by USB, or paired with Xcode over Wi-Fi.
- **Projects:** each in its own folder, with the same name as its Xcode project (`Name/Name.xcodeproj`). Mac-only and Watch-only projects are left out.

## Getting Started

### Option 1: download

1. Download the DMG from the [latest release](https://github.com/andres-al-campos/ReSign/releases/latest) and drag ReSign into Applications.
2. Open it. macOS will block it the first time, because ReSign isn't notarized: that takes a paid Apple developer account. To open it anyway, click **Done**, go to System Settings → Privacy & Security, scroll down to Security, and click **Open Anyway**. The button stays there for about an hour after you try to open the app. You only do this once per download. If you'd rather not, build it from source (Option 2).
3. Click the menu bar icon, then the gear, and pick your projects folder. On a free account, if it holds more than three apps, tick the ones to keep up to date.

### Option 2: build from source

Needs Xcode, and your Team ID (Xcode → Settings → Accounts → your team; a free Apple account works).

```bash
git clone https://github.com/andres-al-campos/ReSign.git
cd ReSign
cp Config.xcconfig.example Config.xcconfig   # then set DEVELOPMENT_TEAM in it
./build.sh
```

`./build.sh` builds ReSign, installs it to `/Applications/_vibe_coded` and opens it. `./build.sh --fast` makes a Debug build and runs it from `build/`.

If something doesn't work, see [troubleshooting](docs/troubleshooting.md).

## Project Structure

```
ReSign/
├── Sources/
│   ├── Models/      # projects, devices, build results
│   ├── Services/    # finding, scheduling and running builds; reading their errors
│   └── Views/       # the menu bar popup
├── tests/           # checks, and drives that run the app
├── dev/features/    # what each feature does
├── ReSign.xcodeproj
└── build.sh         # build, install, check
```

## License

[AGPL-3.0](LICENSE).
