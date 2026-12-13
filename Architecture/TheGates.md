# The gates

Four types answer four different questions about where a path may be reached.
This is the list of who asks which:

```bash
command grep -rn --include='*.swift' \
  -oE '(RemovableScope|UserFileScope|WatchScope|ScanRoot)\.[a-zA-Z]+' Sources/
```

`RemovableScope` (`Sources/HelmRuntime/RemovableScope.swift`) asks what belongs to an
*application*, by position rather than by blocklist; the roots it allows are printed by

```bash
sed -n '/private static func roots/,/^    }/p' Sources/HelmRuntime/RemovableScope.swift
```

`UserFileScope` (`Sources/HelmRuntime/UserFileScope.swift`) asks what belongs to the
*user*; Disk, Duplicates and Autopilot (`RuleRunner.swift`) read it, and Screenshots asks it of the one file an edit replaces
(`CaptureSession.replace`). `WatchScope`
(`Sources/Modules/Autopilot/Engine/Logic/WatchScope.swift`) is Autopilot's own and asks
where an unattended folder rule may reach. `ScanRoot` (`Sources/HelmRuntime/ScanRoot.swift`)
asks where a read nobody is watching may begin and how far it may descend. The doc comments
of `WatchScope` and `ScanRoot` say what the others cannot answer.

Paths reach `RemovableScope` and `UserFileScope` through
`Sources/HelmRuntime/PathCanonical.swift`. The gates reject relative paths and
special root namespaces, then ask the filesystem to resolve the parent before
collapsing dot segments. The leaf stays a directory entry, so removing a
symlink leaves its destination untouched. A preview of a missing candidate
can still show which scope it belongs to. `ScanRoot` uses its
`resolvingWholePath`, which resolves the leaf too, because it reads what the path points
at rather than removing the name (`PathCanonical.swift` says why). `WatchScope` canonicalises on its own, resolving the
whole path, leaf included, as far as it exists. `PathCanonical.ancestryIdentity(of:)` returns the device and inode of the directory the resolved parent chain leads to, which
`Sources/HelmRuntime/HelmTrash.swift` re-reads immediately before each move.

`UserFileScope` compares a path against its protected prefixes in **both** spellings,
because `NSString.standardizingPath` rewrites `/private/var/…` to `/var/…` for a path
that exists on disk and leaves it alone for one that does not, resolves no symlinks and
folds no case; `PathCanonical.withoutPrivate` is the shared spelling of the same fact.
Which gate is asked decides what the symptom looks like. Pointing the duplicate finder at
`~/Downloads` under `RemovableScope` disabled every checkbox in its own result, which
reads as a permissions problem and is a question put to the wrong gate.

A walk asks a directory's *name* and never its contents: reading a directory to decide
whether to read it is itself the Photos consent prompt (`ScanRoot.refusesDescent`). The
gate is asked of every directory a walk meets. An unattended scan also checks
each component of its resolved root before it starts. A failed bulk read
marks the directory as denied even if earlier batches succeeded. A walk's paths are compared
against a root with `/private` stripped from both sides, because the enumerator resolves
the root's own symlinks on the way out; a gate comparing raw strings matches nothing and
fails open, silently, so such a gate is tested with paths that exist on disk. A scan that
came back with nothing because its root was refused is a nil report and never an empty
one (ARCHITECTURE.md § Background scans, where the attempt is written before the work).

What happened between a reading and the act is asked of every stored reading, and who
re-asked: a flag is the wrong question, and a reading that was true when taken is not
evidence at the moment of the act. A screenshot's file carries the reading its writer
took of it, and the path is asked again when the editor opens on it and inside the move
that sends it to the Trash (ARCHITECTURE.md § Screenshots).

Reading a path by opening it and asking the descriptor (`open` and `F_GETPATH`, the way
`Sources/Modules/Autopilot/Engine/FolderReader.swift` reads a level it already holds
open) is not the *shared* reading of a path: it is refused where only a
lookup is answered, and it costs 9.4 µs against 1.1 µs for the string form (DEC-1a).
A `GatedPath` type, a path that carries the proof
of the gate it passed, is deferred by the owner until the first removal defect.

## Permissions

`PermissionCheck.probeURLs` (`Sources/HelmRuntime/PermissionCheck.swift`) probes Full
Disk Access by reading protected files, one byte each (`canRead`). The doc comments
there hold the reasons: the probe is a read, since a write is refused even where access
is granted; every entry is a file, never a directory, since opening a directory throws
whatever the grant; and the entry that is on every Mac and gated by this grant alone, the
system-wide `TCC.db`, is asked first. The probe runs off the thread that draws:
`PermissionCheck.fullDiskAccess` hops through `offTheCooperativePool`, and the settings page, the panel and
`PermissionAudit` read it through the trackers or that call, never inline. What a declared permission stands behind
(`.fullDisk`, `.accessibility`, `.screenRecording` to a `PermissionNeed`, `.adminHelper` to none) is one mapping,
`PermissionNeed.init?(_:)` in `Sources/HelmRuntime/PermissionNeed.swift`; the settings page and the panel both count
what is withheld through it.
