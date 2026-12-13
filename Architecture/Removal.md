# Removal

`HelmTrash.remove` owns the batch itself, whichever module handed it the paths: the
order, one outcome per path, one set of file ids so a hard link counts once, and the
reading of a path's size before it moves. A module keeps its gate and whatever it
knows that macOS's error does not say. The phase a removal runs under is composed
rather than literal — `HelmTrash.remove` builds `"\(module).trash"` from the caller's
id — so the shared removal path carries the name of whichever module is deleting.
`HelmTrash.removeOne` is the entry for one file inside a decision the caller has already
made (Autopilot's trash action): it rechecks where the path leads as the last step before
the move, classifies a refusal the way the batch does, and returns where the Trash put
the file. It opens no phase and writes no log line of its own.

The batch callers pass `RemovalTarget` values from their scope check. They retain
the requested path for reporting and the resolved parent and leaf for the move.
An intermediate duplicate comparison or size calculation cannot authorize a
replacement file. The target checks the parent and item identities again just
before the move. A moved parent can account for a missing child in the same
batch. The post-move check still refuses an unchanged entry. These checks
reduce the race window but the final macOS Trash call still takes a path.

Refusals are values rather than silences: `TrashFailure.Reason`
(`Sources/HelmRuntime/PermissionCheck.swift`) names each reason, and `outOfScope` is
Helm refusing before anything was attempted. `TrashFailure` classifies from the Cocoa
error code first; the shape of the path decides only an `.app` with an active system
extension and a 513 under `/Library/Containers/` or `/Library/Group Containers/`.

A folder's size never comes from `totalFileAllocatedSize` (`FileWeight` holds why); the folder is walked. What a removal returns counts a clone
family once (`Sources/HelmRuntime/CloneShare.swift`), and a file whose family id cannot
be read counts as its own, since under-reporting is the safer error. The engine's own
gate has the last word on what is deleted, because the engine takes a list of strings
and deletes them (an empty display name would claim `~/Library/Application Support`
itself), so a scope never widens without a test naming the new path
(`Tests/HelmRuntimeTests/RemovableScopeTests.swift`,
`Tests/HelmRuntimeTests/UserFileScopeTests.swift`).

## One removal at a time

Disk, Duplicates, the Uninstaller and Leftovers remove a batch the person ticked —
the Uninstaller's model calls its engine's `trashPaths` through `work`, and its door for
another module's removal of one app (`AppRemovalService.remove`, Architecture/Uninstaller.md)
calls `removeApp` through `work` under the same `busy` flag, and its
Leftovers tab and Trash offer call the model's `uvm.trashPaths`; Duplicates, Disk and
Leftovers call their engine's `trash` through `work` — and a second press while the first is in flight is not a second
removal: the files it would name are already gone, so a repeat can
only be a refusal, and the reply that lands second overwrites the model's report
of the one that landed first. That refusal lives in the model and not only in a
dimmed control, because a control's disabled state lags the redraw and never reaches a
row's own context menu. The model refuses; the page dims. `DiskViewModel.toggleBasket` declining while `busy`
is the same guard read from the basket's own door, and so are Disk's `newScan` («Choose another…») and `rescan` («Scan again», which also declines while a walk runs); Duplicates' `toggleBasket`, `keep`, `choose` and
`restoreRecommendation` decline too, and their controls dim.

Each model that sends a removal has its own second-press test: `OneRemovalAtATimeTests` (Leftovers),
`TheOrphansTabRefusesASecondPressTests`, `TheTrashOfferSendsOneBatchTests` and `TheDoorTakesOneRemovalAtATimeTests` (Uninstaller),
`TheBasketHoldsStillUnderARemovalTests` (Disk), `AKeepPressedDuringARemovalIsNotALieTests` (Duplicates).
