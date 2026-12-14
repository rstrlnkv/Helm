# Helm

Tools for your Mac. A modular utility suite for macOS in the spirit of PowerToys —
a menu-bar panel, a settings window, and the modules you choose to keep.

![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-lightgrey)
[![Release](https://img.shields.io/github/v/release/rstrlnkv/Helm)](https://github.com/rstrlnkv/Helm/releases)
[![Downloads](https://img.shields.io/github/downloads/rstrlnkv/Helm/total)](https://github.com/rstrlnkv/Helm/releases)
[![Licence](https://img.shields.io/github/license/rstrlnkv/Helm)](LICENSE)

## Install

Grab the `.dmg` from the [latest release](https://github.com/rstrlnkv/Helm/releases/latest),
drag Helm into Applications, then clear the quarantine once (the build is ad-hoc
signed):

```bash
xattr -dr com.apple.quarantine /Applications/Helm.app
```

A fresh install follows **Stable**. Choose **About Helm → Update channel**
to include Beta or Dev builds. The installed build and the subscription can differ.

By default, Helm checks for updates and notifies you. In **About Helm**, you can
turn checks off, check manually, or enable automatic downloads for the chosen
channel. Helm waits for macOS to report an unmetered connection without Low Data
Mode. When a connection becomes metered, Helm stops the automatic download.
It rechecks the offer and starts over on an unmetered connection. You can
cancel or start an update manually. Switching channels resets automatic downloads.
Archives over 256 MiB require a manual download.

Choose **Update & Relaunch** to install. Helm checks the publisher's signed
manifest, release tag, archive digest and app and helper signatures before
replacing the app. A background download alone never restarts Helm.

## Modules

Drag the divider in Settings to resize the sidebar. Helm remembers its width
when you collapse it. With the sidebar toggle focused, press Space or Return
to collapse or expand it without losing keyboard focus.

| Module | What it does |
|---|---|
| **Keep Awake** | Prevent sleep manually, by timer (menu-bar countdown ring + remaining time), or automatically (external display, power, chosen apps). Closed-lid mode, battery guard, pointer jiggle, global hotkey. |
| **VPN** | Connect/disconnect system VPNs, per-app auto-connect rules, silent L2TP/IPSec connect. |
| **Uninstaller** | Remove apps together with their leftovers (caches, preferences, containers, …) — everything goes to the Trash. A Leftovers tab finds files from apps that are already gone. |
| **Screenshots** | Freezes the screen, then you pick the whole screen, a window or an area out of the frozen picture, with a timer if you want one. Drag an area and it becomes an editor over the picture — arrows, shapes, pen, highlighter, text, blur, crop — that can also copy the text it shows or blur the emails and phone numbers macOS finds in it. Saved as PNG or JPEG, or copied; Edit on a saved shot replaces its file and the original goes to the Trash. macOS's own screenshot shortcuts are read, never changed. Needs Screen & System Audio Recording. |
| **Homebrew** | Installed formulae/casks with descriptions, updates (per-package and all), search & install, live console for long operations, in-app Homebrew installer. |
| **Login Items & Extensions** | Everything that loads with the system — launch agents, settings files, plug-ins — marked In use / System entry / Leftover; leftovers removable. |
| **Disk** | What is taking up room: a sunburst ring over the volume, firmlink-aware so an APFS volume group is not counted twice; folders open under the names Finder gives them, and anything you want gone collects in one list before it goes to the Trash. |
| **Duplicates** | Files that exist more than once, from 1 MB up, matched by content rather than by name. The copy that stays is the one that was there first — by the Date Added the Finder shows — not the one an alphabetical sort happened to put on top. Hard links are one file and are never offered. |
| **Autopilot** | Folders that keep themselves in order. Rules on name, extension, kind, size, dates, Finder tag and where a file was downloaded from; actions to move, sort into subfolders by kind or by month, rename by pattern, tag, or trash. A rule is shown against the folder's real files before it is switched on, nothing is ever overwritten, and no file is acted on twice. No script action, deliberately — the rules live in a plist any process can write. |
| **Launchpad** | Every installed app on one full-screen window you open with a shortcut you record: pages, search by the name Finder shows, saved folders it opens, apps hidden and shown again, Apple's apps first with the system utilities in a folder, and the arrangement reset to that when you want it back, and an icon you drag to the Dock to open it with a click. A click opens the app that is installed now, not the one that was there when the window was drawn. |
| **Keyboard** | Fixes a word typed in the wrong keyboard layout — `ghbdtn` becomes `привет` — and moves the input source with it. Only when the word is not a word as typed and is one once swapped; terminals and password managers are left alone. Needs Accessibility. |
| **Tweaks** | Small utilities, each off until you switch it on. The first is **Display Corners**: rounded black masks over the bottom corners of the built-in display and, if you choose, over all four corners of an external display, with the radius set from presets or in pixels. The pointer is kept off the hidden corner, following the curve instead. The masks are built to stay out of screenshots and recordings. A calibration shows the radius in a colour on the built-in display's top corners, and is temporary: it ends when you turn it off, close its colour panel, leave the page or switch the tweak off. |

In Launchpad, start typing as soon as the window opens to search. Press Escape
to close a folder, even while it opens. The grid leaves room for a bottom Dock.
To highlight icons under the pointer, turn on **Lift icons on hover** in Grid
settings. This option starts off and respects Reduce Motion.

Everything is localized in eight languages: English, 中文, Español, Français,
Deutsch, 日本語, Русский, Português.

## Requirements

macOS 26 or later, on Apple Silicon: the package declares `.macOS("26.0")` and the
bundle a release ships is arm64 only. There is no Intel build and no back-deployment.

Permissions are asked for where they are turned on, not at first launch: Accessibility
for Keyboard and for Keep Awake's pointer jiggle, Full Disk Access for the modules that
read protected folders, Screen & System Audio Recording for Screenshots. Display Corners
never asks for Input Monitoring: it watches the pointer through a mouse tap only when
macOS has already granted that, and through ordinary event monitors otherwise. Because the build is signed ad-hoc, macOS ties a grant to the
exact binary — every reinstall costs every toggle again.

Hosts Helm itself names: `api.github.com` for update checks, and the
address it names for the release asset when you download an update;
`formulae.brew.sh` for Homebrew's install counts; `cloudflare.com/cdn-cgi/trace` when
VPN resolves a region; `raw.githubusercontent.com` for the Homebrew installer. The tools Helm runs reach
their own hosts: `brew` for the Homebrew module and macOS's `/usr/bin/networkQuality`
for VPN's Measure speed.

Four things Helm can change beyond its own folders, each only if you turn it on; the
first two ask for an administrator password. **Closed-lid mode** installs one
permanent, passwordless rule in `/etc/sudoers.d` so the lid can stay awake without
asking again; switching Keep Awake off offers to take it back out, and declining
leaves it there. Removing Helm itself does not remove that rule: turn Closed-lid
mode off before you delete the app, or delete `/etc/sudoers.d/helm-keepawake` by
hand. **Installing Homebrew** from inside Helm makes `/opt/homebrew` yours —
that is what Homebrew needs and what its own installer does, and it is not
undone, by Helm or by anything else. **Switching a login item off** under Login
Items & Extensions is the same switch System Settings offers, so it survives a
reboot; "Reset all settings" switches back on what Helm switched off. **Open Helm at
login** registers Helm as a login item, and "Reset all settings" unregisters it. Everything
Helm removes goes to the Trash.

Releases go to the **Dev** channel first and graduate to **Beta** once the count of
known problems reaches zero. The switch is About Helm → Update channel.

## Build from source

Requires Xcode with the macOS 27 SDK or later, a Swift 6 toolchain, and its Metal toolchain component
(`xcodebuild -downloadComponent MetalToolchain`). The SDK is a build requirement; Helm still runs
on macOS 26 and later.

```bash
bash Scripts/test.sh            # the whole suite, read for you
bash Scripts/package-app.sh     # build + sign → $TMPDIR/helm-package/Helm.app
```

`bash Scripts/test.sh` runs `swift test` and keeps the full log. Use the runner's
final summary to check the result.

After editing a `Localizable.xcstrings` catalog, run the four localization checks:

```bash
bash Scripts/test.sh --filter 'PunctuationIsTerminologyTests|StringsCoverageTests|NoOrphanTranslationsTests|OneEntryPerKeyTests'
```

## Licence

GPL-3.0 — see [LICENSE](LICENSE). Third-party artwork and its terms are in
[NOTICE.md](NOTICE.md).
