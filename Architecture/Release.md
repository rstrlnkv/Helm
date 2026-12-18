# Release

The short version is the [SemVer 2.0](https://semver.org/spec/v2.0.0.html) core `MAJOR.MINOR.PATCH`. It lives in one place,
`Resources/HelmApp/Info.plist` under `CFBundleShortVersionString`, and
`/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/HelmApp/Info.plist`
is what the tree says. The packager validates that string before compiling: three
numeric components, no leading zero except `0` itself, no suffix or metadata.
It writes that checked short version into both Helm and its Launchpad helper.
`CFBundleVersion` in the tree is a separate placeholder:
`Scripts/package-app.sh` computes the local build number (the `BUILD_NO` assignment) as `git rev-list --count HEAD`,
after refusing a checkout whose history cannot be trusted (none at all, a shallow clone, a tree that is not git's
own top level, one steered by `GIT_DIR`/`GIT_WORK_TREE`, or a history a graft or replacement ref has shortened),
rather than substituting a number; the script's own comments hold each refusal's reason. The gate announces the
number (`==> Build number: N`) before the compile it guards and writes it into the plist *of the assembled
bundle*, so the tree's copy and a shipped bundle's copy disagree by design.

For distribution, set `HELM_RELEASE_REGISTER` to the authorized private Git remote and
`HELM_RELEASE_REQUEST` to a new unique build request ID. Use a fresh checkout, a private
temporary directory, the intended `HELM_CHANNEL` and `HELM_SIGN_IDENTITY=-`. Supplying
both register inputs initiates a reservation push. Use the issued `bid1-ITERATION-NONCE`
request unchanged for the build and both packagers. Use one clean checkout per
candidate with a private temporary directory. The reserved staging path is
`$TMPDIR/helm-package-$HELM_RELEASE_REQUEST`. Both archives use the original
`Helm-X.Y.Z.zip` and `Helm-X.Y.Z.dmg` filenames inside that directory.
Keep the directory private until the downloads have been checked. The local
`release.json` receipt binds the request, source, version, number, channel
and signed tree. It detects staging mistakes and cannot authorize publication.
Test this handoff with `python3 Scripts/test-release-stage.py`. Run `bash Scripts/test-dev-isolation.sh` to verify
that the local Dev wrapper rejects inherited release inputs before packaging.
The register branch `release-registry` contains `helm/reservations.jsonl` for `com.helm.app`.
Start with a verified floor. Protect the branch from history changes and restrict writers.
Reconcile all prior assignments before each run. The allocator consumes the larger of the
guarded Git count and the last assignment plus one. It retries competing fast-forward
pushes and refuses duplicate requests. Check the register after an interrupted request.
Never reuse a spent number. Run `python3 Scripts/test-release-number.py` against disposable
repositories to check concurrency and refusal cases.

Retain the exact archives, SHA-256 values, source commit, signer and test evidence for each
reservation. Verify the signed package as an internal release candidate before Stable.
Recheck the live floor and approval before publishing. Changing the embedded channel
requires a new build. Do not distribute local builds made without a reservation.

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

A bundle names its packaged phase in the Info.plist key `HelmChannel` (`DEV`, `BETA`, `RC` or `STABLE`), because
a dev build carries a bare version. `Scripts/package-app.sh` takes it from `HELM_CHANNEL` when set,
else from the branch (`beta` BETA, `stable` STABLE, any other DEV; a detached HEAD refuses);
`AppBuild.isDev` and `Scripts/make-dmg.sh` read it, and a bundle without the key falls back to the `-dev` suffix.

An explicit `RC` uses a Stable reservation and requires a release request and ad-hoc signing.
The stage records both values. ZIP creation is single-use. Keep the original ZIP and
the embedded RC marker through promotion. RC has no subscription or branch mapping.

### Installed candidate history

An independent host runs `HelmReleaseMonitor` separately from the app. This repository
does not install a service or grant privileges. The host must authenticate four inputs
under `/private/var/db/com.helm.app.release-`, each supplied by atomic replacement as a
root-owned regular file with one link, no ACL, no group or world write, at most 2 MiB.
Keep the directory and monitor binary outside the control of the installed app.

- `install.json` comes from the trusted installer. Run `Scripts/rc-install-receipt.py`
  with the original ZIP and installed Helm.app at absolute physical paths while the
  installation is quiescent. It emits JSON on stdout after comparing the contents,
  signing identities, code hashes and installation identity. Never accept a receipt
  handed in by the application or a user-controlled process.
- `decisions.json` is an array of publisher-signed `release-status-v1` lines. Supply
  history from revision one on first use and after state loss, then contiguous updates.
- `head.json` and `head.sig` come from an independent observer. Provision its
  P-256 public key as a protected PEM at `/private/etc/helm-release-observer.pub`
  separately from the evidence. Never take the trust anchor from the status feed.
  On the observer, `Scripts/rc-observation.py ACTIVE --read-at UNIX_SECONDS` encodes
  the independently authenticated current client status and its actual observation time.
  Sign its exact stdout with the observer's ECDSA SHA-256 signer. Deliver the bytes
  unchanged and the detached DER signature. The encoder has no signing authority.
  Its input must be the current client envelope from the independent authority,
  never a local receipt or a replay with a new timestamp. The signed statement binds
  the purpose, candidate, archive, time and SHA-256 of the canonical client message.
  The monitor rejects future observations and readings over 300 seconds old.
  The app publisher still signs every decision separately with Ed25519.

The one-shot monitor accepts no arguments. It checks freshness, replays the stream,
and atomically replaces a readable per-installation history under a lock. A new volume,
inode or app code hash selects a separate file. Identical decisions retain the latest
observation time. Protect this state from rollback and retain it across restarts.
The application validates the history again at startup and on checks. A confirmed
promotion removes the RC badge without an install. Missing or invalid proof leaves RC
visible. This route covers an already installed candidate. The normal ZIP installer
still requires the embedded channel to match the offer.

### Subscriptions

About → Update channel stores the subscription
separately. Stable follows finished releases. Beta also follows Beta releases. Dev follows
all three phases. An absent, unknown or historical stable setting retains finished releases
only. Selecting a feed triggers a check. Installing an offer leaves the subscription alone.

The list reader follows GitHub pagination. Every accepted release needs a trusted manifest.
It compares numeric version components, then DEV, BETA and STABLE in that order.
Within a prerelease phase the ordinal orders builds. The platform build must also increase,
even across versions. A second Stable payload needs a new base. The reader accepts
canonical alpha and beta tags and numbered dotted tags with matching phases and builds.

Earlier clients have different routes. The 2187 Beta reader uses Latest or the first 20
releases and cannot discover a same-base bare Stable tag. Retain the old ZIP digest line
for these clients. Check each deployed reader against the intended release independently.
An intermediate build above 2188 cannot update forward to 2188.

Each build gets a git tag and both a `.dmg` and a `.zip`
attached with a `sha256` line for each in the notes, which `Scripts/make-zip.sh` and
`Scripts/make-dmg.sh` each print. The zip is what the in-app updater downloads for a
silent install; the dmg is the manual drag-install path. DEV and BETA take their notes
from `[Unreleased]`; only a stable release gets a new dated changelog section.

`Scripts/package-app.sh` builds with
`swift build -c release --product HelmApp --explicit-target-dependency-import-check error` and the same for
`HelmLaunchpadHelper`, one line each (SwiftPM honours only the last of two `--product` flags;
`ReleaseBuildsTheProductTests` and `TheBoundariesTheBuildCannotHoldTests` refuse such a line), assembles and signs in the request-specific stage described above.
Local builds without a reservation use `$TMPDIR/helm-package` and leave a copy in `build/` for inspection. Only the signed copy under `$TMPDIR` is installed: it is the bundle the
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
never by deleting or re-tagging a release people may have downloaded.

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

Pin the publisher's 32-byte Ed25519 public key as base64 in the app Info.plist
under `HelmUpdatePublicKey` before distributing this reader. Keep the private key
outside the app and repository. Missing trust configuration fails the check.
Never obtain the trusted key from release notes. Convert only the public PEM using
`python3 Scripts/update-publisher.py public.pem`. Confirm the SHA-256 fingerprint of the
raw public key with the release owner before pinning it. Repeat the command with
`--check PATH_TO_PACKAGED_INFO_PLIST` to check the packaged pin before distribution.

After verifying the staged app and helper, prepare the unsigned metadata with
`python3 Scripts/update-manifest.py ZIP TAG FULL_COMMIT_SHA --revision 1`. Review the exact output
against the source, platform signatures and archive. The script reads metadata and
computes the ZIP digest. It does not establish provenance or authorize publication.

The publisher signs those exact UTF-8 bytes including the final newline externally.
Include one line of each form in the GitHub release body, using unwrapped base64.

```text
sha256 Helm-X.Y.Z.zip HEX_DIGEST
helm-update-v2 BASE64_JSON BASE64_ED25519_SIGNATURE
```

Use a higher signed revision for a renewal or withdrawal (`--withdrawn`) of the same
tag and payload. The signed window lasts 90 days. Renew active records before expiry.
The client remembers each tag's revision and rejects conflicting or older decisions.
It fetches the live release and tag after consent and again before replacement.
Keep withdrawn records available to clients. A removed release cannot authorize a download.
The old unsigned fixtures and v1 test proofs cannot authorize production updates.

`UpdateCheck.manifests` verifies the envelope and binds its claims to the GitHub record.
`UpdateService` resolves the tag commit, presents eligible offers and downloads only on
explicit action. It checks the archive against the authenticated digest. Rejection of a
digest triggers a fresh search and any alternative requires another explicit action.
`Installer` checks the app, helper, signatures and installed identity before handover.
`UpdateSwap` and `UpdateHandoff` handle replacement and recovery. The DMG stays separate.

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
