# Release

The short version is the [SemVer 2.0](https://semver.org/spec/v2.0.0.html) core `MAJOR.MINOR.PATCH`. It lives in one place,
`Resources/HelmApp/Info.plist` under `CFBundleShortVersionString`, and
`/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/HelmApp/Info.plist`
is what the tree says. The packager validates that string before compiling: three
numeric components, no leading zero except `0` itself, no suffix or metadata.
It writes that checked short version into both Helm and its Launchpad helper.
`CFBundleVersion` in the tree is a separate placeholder:
`Scripts/package-app.sh` computes the build number (the `BUILD_NO` assignment) as `git rev-list --count HEAD`,
after refusing a checkout whose history cannot be trusted (none at all, a shallow clone, a tree that is not git's
own top level, one steered by `GIT_DIR`/`GIT_WORK_TREE`, or a history a graft or replacement ref has shortened),
rather than substituting a number; the script's own comments hold each refusal's reason. The gate announces the
number (`==> Build number: N`) before the compile it guards and writes it into the plist *of the assembled
bundle*, so the tree's copy and a shipped bundle's copy disagree by design.

`make-zip.sh` and `make-dmg.sh` print the staged bundle's channel on a line of its own (`==> Channel: BETA`, read from its `HelmChannel` key; the version appears only in the zipping or building line and the `sha256` line): a release build checks that line against the tag's channel before publishing, and a release from anything but its own branch sets `HELM_CHANNEL` explicitly.

A release tag is `vMAJOR.MINOR.PATCH`; a build is tagged `vX.Y.Z.DEV.<build>` or `vX.Y.Z.BETA.<build>`
(versioning standard, rule 6). These dotted build tags identify an update and its
channel; they are not SemVer strings and are never placed in the short version.
`git tag --list 'v*' --sort=v:refname` lists the tags. The old `-dev.N` form stays
on earlier tags. `UpdateVersion.prereleaseOrdinal` reads only the trailing number
of such a suffix, so `-dev.2` and `-beta.2` are indistinguishable to it;
`UpdateVersion.buildTag` reads the channel named by the dotted tags.

From `1.0.0`, MAJOR is for incompatible changes to Helm's documented public
contract. MINOR introduces compatible functionality or deprecates part of
that contract. PATCH is only for compatible fixes. Internal refactoring on its
own does not require a MAJOR bump. A MINOR bump resets PATCH to zero; a MAJOR
bump resets both. A **numbered line** is a plan for a series of releases. It
does not make a release containing a new capability a PATCH.
`CHANGELOG.md` names the line in one italic line under the first section heading it
ships, and uses the same single italic line where a version never shipped a build, to say
where its work went out; that italic line is the only prose a section there gets.

While the number is `0.x`, MINOR is the lane the work runs in. `1.0.0` is reserved for a
Developer ID and notarization — the build opening without `xattr` — plus a settled module
set: "1.0" is the claim that the program is ready for other people.

## Channels and publishing

A bundle names its channel in the Info.plist key `HelmChannel` (`DEV`, `BETA` or `STABLE`), because
a dev build carries a bare version. `Scripts/package-app.sh` takes it from `HELM_CHANNEL` when set,
else from the branch (`beta` BETA, `main` STABLE, any other DEV; a detached HEAD refuses);
`AppBuild.isDev` and `Scripts/make-dmg.sh` read it, and a bundle without the key falls back to the `-dev` suffix.

Two releases carrying one version are invisible to the updater: `UpdateVersion.isNewer`
requires a strictly greater version, so a release without a bump reaches nobody, and
nothing published can pull a user back to an earlier build; that is the shape of the
comparison, not a missing feature. The one exception is a build tag
(`vX.Y.Z.DEV.<build>` / `vX.Y.Z.BETA.<build>`): on an equal `X.Y.Z`, with the running
build known, it is newer only when its `<build>` is greater than that build, whatever suffix
the running version has. The running build is `CFBundleVersion`, which `Scripts/package-app.sh`
writes as `git rev-list --count HEAD` in this tree; a tag's `<build>` must be that same number
(read it from the built bundle's `CFBundleVersion`), not the three-branch count of
versioning.md rule 2, which can be larger, and a tag cut with it is newer than the app built
from it, which then offers its own tag. With the build unknown, a running `-dev.N` is offered
the tag and a bare `X.Y.Z` is not.

The DEV updater also reads the canonical prerelease forms `vX.Y.Z-alpha.N`
and `vX.Y.Z-beta.N`. Alpha names DEV and beta names BETA. Each part is
canonical ASCII decimal where numeric. The archive must carry the exact
bare `X.Y.Z`, build `N` and matching `HelmChannel`. A known installed
build must be lower than `N`, including when the candidate changes
the version core. An installed BETA or STABLE bundle cannot move backward
in channel at the same core through a canonical tag.

There are two channels, `beta` and `dev`, and `UpdateCheck.Channel` is where they and
the reason for the name `beta` live. In the app the switch is About → Update channel,
and switching re-checks at once.

Everything reaches the dev channel first, as a prerelease tagged `vX.Y.Z.DEV.<build>`, and
the same code goes out as the beta, `vX.Y.Z.BETA.<build>`, once the count of known problems
is zero; the bare `vX.Y.Z` is the STABLE release (versioning.md rule 6). A dev build writes
its log itself and a beta build does not (ARCHITECTURE.md § Diagnostics log), so the dev
round is the only round with evidence in it to triage against `helm.log`. A bare `vX.Y.Z`
does not supersede a `vX.Y.Z.DEV.<build>` or `vX.Y.Z.BETA.<build>` of the same `X.Y.Z`:
`UpdateVersion.isNewer` finds the two cores equal and answers false, and
`UpdateVersion.ranksAbove` puts a build tag above a bare tag of one core. Only a higher
`X.Y.Z` is offered over a running build tag (a `-dev.N` prerelease sorts below its own
`vX.Y.Z`). Two consequences of that arrangement look like faults and are
not. A release published with `--prerelease` is invisible to the Beta channel, because
`releases/latest` skips every prerelease — so the flag, or its absence, is what decides
reachability rather than presentation. And in the window between a beta shipping and the
next dev build being cut, the newest entry in the whole releases list *is* the beta, so
the Dev channel answers "up to date" and is right.

Publish a dotted DEV bridge before adopting the canonical tags. The DEV
check reads only the first 20 releases. Older clients need the bridge to
remain visible and still compare ahead of any canonical release they see.
On a mixed feed, the bridge ranks eligible updates by version core, then
alpha, beta and bare release, with numeric order within each prerelease
channel. Old dotted tags participate as their declared channel.
A same-core bare tag supplies no new build to install. The Beta check
continues to read the single `releases/latest` response and does not
offer canonical prereleases. Its migration requires a separate plan.

Each build gets a git tag and both a `.dmg` and a `.zip`
attached with a `sha256` line for each in the notes, which `Scripts/make-zip.sh` and
`Scripts/make-dmg.sh` each print. The zip is what the in-app updater downloads for a
silent install; the dmg is the manual drag-install path. DEV and BETA take their notes
from `[Unreleased]`; only a stable release gets a new dated changelog section.

`Scripts/package-app.sh` builds with
`swift build -c release --product HelmApp --explicit-target-dependency-import-check error` and the same for
`HelmLaunchpadHelper`, one line each (SwiftPM honours only the last of two `--product` flags;
`ReleaseBuildsTheProductTests` and `TheBoundariesTheBuildCannotHoldTests` refuse such a line), assembles and signs in `$TMPDIR/helm-package`, and leaves a copy in `build/` for
inspection. Only the signed copy under `$TMPDIR` is installed: it is the bundle the
script signed and verified, while `.build/` holds an unsigned one with no usable
identity at all. `Scripts/make-dmg.sh` and
`Scripts/make-zip.sh` package that signed bundle and refuse one that does not verify
or is signed with a local identity; both source `Scripts/staged-bundle.sh` for that
check and the version read (sourced, not run by hand).
`Scripts/package-dev.sh` builds through `Scripts/package-app.sh` and installs **Helm Dev**
beside the real app; its header says why a separate bundle. `--no-launch` (or `HELM_DEV_NO_LAUNCH=1`) installs without opening it, because a launch writes state; the script refuses, leaving the installed copy alone, if a running Helm Dev does not exit. Helm Dev is the crew's copy, with its own bundle identifier and defaults domain, and every intermediate build runs there; the owner's copy is built only from work he has accepted. The release scripts are
`Scripts/package-app.sh`, `Scripts/make-dmg.sh`, `Scripts/make-zip.sh` and
`Scripts/package-dev.sh`; `Scripts/design` runs inside `Scripts/make-dmg.sh` and `Scripts/flags` writes resources the
tree commits, so neither is a release step, and `Scripts/test.sh` ships nothing.

The push comes before the release is created, never after: the release is tagged against
the remote HEAD, so an unpushed commit puts the tag on the wrong one. A bad dev build is
undone by publishing the next dev number with the reverted code and its digest lines,
never by deleting or re-tagging a release people may have downloaded. A prerelease user
who switches to Beta sees the About card say the build is newer than the channel
(`UpdateCheck.Outcome.ahead`): Beta reads the last non-prerelease tag, lower than what they run.

Before a release the tree is built from a fresh `git clone`: the manifest is refused whole
when a declared test path does not exist, so an untracked test directory makes `swift
test` work in one checkout and on nobody else's, and the working copy is not evidence.
A fresh machine also needs Xcode's Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`), or the Launchpad's `.metal` file does not compile.

## Signing and grants

The checkout stays out from under a file provider (iCloud Drive, Dropbox) and is signed from the
staged path `Scripts/package-app.sh` prints, never in place: a provider stamps `com.apple.FinderInfo`
onto its directories faster than `xattr -c` clears it, and `codesign` refuses a bundle carrying it. An unsigned bundle has no cdhash
for TCC to hang Full Disk Access on, so the permission comes loose on every rebuild. A
passing strict signature verification says the bundle is valid and not that it is the
same program TCC granted.

`Scripts/package-app.sh` signs with `--sign "$SIGN_IDENTITY"`, which is ad-hoc (`-`) unless the Mac building it
names an identity of its own (`Scripts/signing-identity.sh`), and a release is always
ad-hoc — `Scripts/make-zip.sh` and `Scripts/make-dmg.sh` refuse anything else. An ad-hoc
bundle carries no Team ID and macOS ties a granted permission to the exact binary. A
cdhash is a hash of contents, so every rebuild is a different program to TCC while the
checkbox in System Settings stays ticked. A grant therefore survives relaunch and
reboot, and every reinstall costs every toggle again. `AppBuild` (`Sources/HelmRuntime/AppBuild.swift`)
is where the app asks what copy of itself it is; its doc comments say why a version
string cannot answer what the cdhash answers.

Screen & System Audio Recording is the third grant, read without touching a file:
`PermissionCheck.currentScreenRecording` asks CGPreflightScreenCaptureAccess, which never prompts. A
refused process is not shown the system prompt again, so the capture port asks once per installation
and Helm sends the person to the pane from the first refusal. It is tied to the cdhash like the others.

A stable signing identity is the only real fix, and the same purchase is what
an `SMAppService` helper and notarization each need.

The Launchpad's Dock helper (`Helm Launchpad.app`, `Architecture/Launchpad.md` § The Dock icon) is built with Helm (`swift build -c release --product HelmLaunchpadHelper`, a line of its own) and staged into `Contents/Helpers` by `Scripts/package-app.sh` with its own plist (`Resources/HelmLaunchpadHelper/Info.plist`; the version and build number are Helm's), its own icon (`Resources/Icon/LaunchpadHelper.icon`) and its shown names (`Resources/HelmLaunchpadHelper/<lang>.lproj`). **Signing goes inside out** (`Scripts/staged-bundle.sh` checks that both signatures are ad-hoc before a zip or an image is made): the helper first, then the bundle that holds it, and the strict deep verification covers both. `Scripts/rewrite-as-dev.sh` makes Helm Dev from a staged bundle and signs again in the same order, because editing a plist breaks the seal; `Scripts/package-dev.sh` calls it. The update swap replaces the bundle at its own path, so a pinned helper keeps pointing at the right place; a Helm moved by hand leaves the pin stale until the icon is dragged again. The release is not notarized, so Gatekeeper prompts for Helm and again for the nested helper at the first click of its Dock icon, until a Developer ID signs both.

## The updater

`Sources/HelmApp/UpdateService.swift` carries the networking and the published state;
`UpdateCheck.evaluate` is pure and tested; `Installer.installZip` does the install, and
`UpdateSwap` and `UpdateHandoff` (`Sources/HelmApp/UpdateSwap.swift`) are the detached
swap and the note a failure is reported by at the next launch, in the log and, whether
logging is on or off, as a sentence on the About page's updates card
(`UpdateService.unfinishedUpdate`). Their doc comments hold
the reasons for the download, the move-aside before the copy and the note written before the app quits.

Nothing installs without a published digest: the updater strips quarantine on purpose and
the app is ad-hoc signed, so `codesign --verify` proves nothing (any ad-hoc signature
passes) and TLS protects the transport, not the contents. No digest for this exact
asset name opens the release page with the reason stated, and a digest that disagrees
refuses the install outright (`ReleaseDigest`, `Sources/HelmRuntime/ReleaseDigest.swift`),
and the unpacked bundle's own version is re-read as well, so a mislabelled asset cannot
be swapped in either. A build whose bundle identifier is not the release's
(`AppBuild.takesPublishedBuilds`) is sent to the release page before any download, and
`Installer.installZip` throws `identityMismatch` unless the unpacked bundle's identifier
is the installed one's. The unzip and the digest run off the main actor
(`offTheCooperativePool`), and every way out of the download and the install that does not
hand the files to the swap script removes them.

`UpdateService` takes the two things outside the process as ports, a feed that answers one
GitHub request and the store the `updateChannel` key is kept in (the bare key in
`UserDefaults.standard`, app-wide); a test names both at every
construction. An answer that comes back for a channel the person has since left is dropped,
and only a manual check clears the spinner, and only while it is the newest manual check.

## What shipped

`CHANGELOG.md` at the root of the tree is the canonical English record and is not
bundled — nothing in `Scripts/package-app.sh` or `Package.swift` names it.
`Sources/HelmAppStrings/ChangelogData.swift` is the same list inside the app; the two are
kept in step by `TheChangelogAndTheAppsListAgreeTests`, which holds them to the same published releases and dates.
The `[Unreleased]` section groups upcoming changes by kind. The dated archive uses
`## X.Y.Z — YYYY-MM-DD` headings and `**NEW**`, `**UPD**` or `**FIX**` markers.

The text of a changelog entry is written for the person who updated and is not part of
making the code change. An entry that names a control is read against the running app and
not only for grammar, because the English string is the key: a wrong name is faithfully
translated into all seven other languages, and the fix is one key rewritten in
`Sources/HelmAppStrings/Changelog.xcstrings` and its symbol in `ChangelogData.swift`.

## The disk image window

`Scripts/make-dmg.sh` builds a laid-out window rather than a bare folder. The background
is generated at build time by `Scripts/design/make-dmg-background.swift` and the layout
lives in `Scripts/dmg-settings.py`; the two hold the same slot coordinates seen from
opposite sides, and each says so in its own comment. The reasons for the three drawings,
the ring radius and the chevron's place, the dev mark, and why `dmgbuild` writes the
window instead of Finder are in those two files and the header comments of `Scripts/make-dmg.sh`. `dmgbuild` is installed from `Scripts/dmg-requirements.txt`, every
version pinned with its hashes, and the environment is rebuilt when that file's sha256
changes.

Two numbers there announce nothing when wrong, and `Scripts/dmg-settings.py` says why at
each: `window_rect` is the *window's*, so it is the background's height plus the title bar,
and `text_size` has a floor below which Finder rejects the settings wholesale, with no
complaint.

A disk image is judged by mounting it and never by reading the script, which always
finishes and always prints something that looks like a result. The mounted volume's Finder
settings file is well over the size of an untouched one when the settings took; a file of
an untouched one's size means Finder wrote a default; the volume carries the custom-icon flag; and a
strict signature verification still passes on the app *inside* the image. A new background
is judged against a composite of the real icons and their real labels and not against the
empty artwork, because Finder writes the item's name under the icon.
