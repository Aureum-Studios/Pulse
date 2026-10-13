# Pulse

A personal magazine for your RSS feeds. Publisher: aureum.studios · Bundle ID: `studios.aureum.pulse`.

## Open in Xcode

Open `Pulse.xcodeproj` (multiplatform app target + local `FeedFetching` / `SyncStore` packages).

Optional regenerate from [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml` uses `supportedDestinations` so you get one multiplatform `Pulse` target, not split iOS/macOS targets):

```bash
xcodegen generate
```

## Package tests

FeedFetching and SyncStore are Swift package libraries at the repo root:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
```

(Command Line Tools alone may lack the Swift `Testing` module.)

## CI

GitHub Actions ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs on every pull request to `main`, every push to `main`, and on demand (`workflow_dispatch`). It uses the `macos-26` runner with Xcode pinned via `XCODE_VERSION` in the workflow; a newer push to the same PR cancels the older run.

| Check | What it does |
| --- | --- |
| `Package tests (macOS)` | `swift build --build-tests`, then `swift test`: all package suites (`FeedFetchingTests` incl. the fixture-driven suite, `SyncStoreTests`) |
| `Build app (iOS)` | `xcodebuild build` of the `Pulse` scheme for the iOS Simulator (unsigned) |
| `Build app (macOS)` | `xcodebuild build` of the `Pulse` scheme for macOS (unsigned) |

Compiler warnings show up as inline annotations on the PR. SwiftPM checkouts are cached between runs.

Run the same checks locally (Xcode 26.x; the package needs SwiftData/CloudKit/CryptoKit, so it only builds on Apple platforms, not Linux):

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --build-tests && swift test
xcodebuild build -project Pulse.xcodeproj -scheme Pulse -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
xcodebuild build -project Pulse.xcodeproj -scheme Pulse -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO
```

## Sync (SyncStore)

Local-first: SwiftData is the source of truth on each device. `SyncEngine` syncs the library through a `SyncTransport`; in production that's `CloudKitSyncTransport` (the user's CloudKit **private** database, Apple ID only, no backend).

- **Syncs:** feed subscription data (not ETag/Last-Modified, fetch time or health), folders and feed↔folder memberships, `ItemState` for items with explicitly set state (including an explicit mark-unread, whose time must beat mark-all-read watermarks elsewhere) (starred/saved items carry title/link/feed/dates/short summary so other devices can list and re-fetch them), and `Settings`. Item content never syncs.
- **Conflicts:** last-writer-wins per field (`SyncStamp`: time, then device id as a deterministic tie-break). A local edit always supersedes the value it replaced, even with a lagging clock. Feeds are keyed by normalized URL, so the same feed added on two devices becomes one. Folders are keyed by id, so same-named folders created on separate devices (e.g. one OPML imported on two devices before their first sync) are merged at the end of each sync round (AUR-67): the smallest id survives, feed memberships are unioned, and the others become forwarding tombstones (`FolderRecord.mergedInto`) so late filings or renames aimed at them land on the survivor (a late rename competes with the survivor's own renames by stamp; a late re-sort is not forwarded). Names match ignoring case and spacing (`FolderNameKey`, the same rule as OPML import), and the survivor keeps its own spelling. Renaming a folder to a name that is already taken also merges the two at the next sync, even on a single device.
- **Mark-all-read watermarks** (`Feed.markAllReadBefore`, `Settings.globalMarkAllReadBefore`) sync in `FeedRecord`/`SettingsRecord` and are the one exception to per-field last-writer-wins: each is a `MaxRegister`, a map of per-device entries (each device writes only its own entry, LWW by stamp) merged as a union — a plain CRDT, so every device and the cloud converge whatever the sync order. A device applies the max of the entries no later than its own now + `MaxRegister.futureWatermarkTolerance` (5 minutes, Osniel's decision), only through `advanceMarkAllRead(to:)`/`advanceGlobalMarkAllRead(to:)`, in whole milliseconds; a stale or lower value never regresses one, and a re-subscribed feed gets its watermark back on every device. `Item.firstSeenAt` stays device-local.
  - Clock skew: a fast device's entry is ignored by healthy devices but, being a separate entry, never hides anyone else's, so later legitimate mark-all-reads reach every device even while the fast clock is still wrong. The fast device itself can't detect its skew and keeps its own value until its clock is fixed; then it rewrites its own entry (an ordinary newer write) and resets its local watermark to the plausible value — the one documented exception to forward-only (items its bad value covered become unread again). An entry from a fast clock that is never corrected starts counting on every device once real time reaches it.
  - Entries are never pruned: one per device that ever marked all read (small but unbounded; pruning idle owners below the effective value is a possible follow-up).
  - Compatibility: records without the fields decode as "no watermark" (there is no other legacy format: the single-value form never shipped; payloads written by pre-release branch builds, `{}` or `{"value": …}`, decode as no entries rather than failing the record). Older app versions ignore the fields but drop them when they re-push a record; an updated device never loses an entry it already holds when merging, and re-pushes the record so the cloud gets the entries back.
- **Deletes:** unsubscribe and folder delete are tombstone fields; older or stale edits can't resurrect them. Deleting a folder never unsubscribes its feeds. Unsubscribe via `FeedUnsubscription.unsubscribe(_:in:)`: starred/saved items are detached and kept (story 64), and sync restores any kept item missing locally from its write-once synced reference. A later re-subscribe brings the feed back unfiled on every device. That is current behaviour, not a SPEC requirement; whether it should restore the previous folders is an open question with no issue filed yet.
- **Tests:** `Tests/SyncStoreTests` is the primary SyncStore suite: several simulated devices over `FakeSyncTransport` (`SyncEngineTests`, plus the AUR-27 suite in `MultiDeviceLibrarySyncTests`, `ItemStateAndWatermarkSyncTests`, `RetentionSyncTests`, `OPMLFixtureSyncTests` with `Fixtures/OPML`, and `SyncUnavailableNoDataLossTests`; shared helpers in `SyncSuiteSupport.swift`). There are currently no known-gap (`withKnownIssue`) tests; new ones must cite their follow-up issue.
- **Offline / iCloud unavailable / sign-out (AUR-26):** `SyncAvailabilityController` (`SyncAvailability` target) gates `SyncEngine` rounds on iCloud account status and reachability, runs a round on reconnect or when the account returns, and publishes a non-blocking `SyncStatusSummary` for Settings. Edits made meanwhile stay pending in the engine. Account changes never delete local data: sign-out only pauses; a different Apple ID gets the local library merged in (`SyncEngine.prepareForDifferentAccount()`). SwiftData's own CloudKit mirroring is off (`cloudKitDatabase: .none`). `SyncAvailability` has no SwiftData dependency, so its tests also run on Linux.
- **Local-only mode notice (AUR-45, AUR-69):** `SyncAvailabilityController.localOnlyNotice` returns a non-blocking `LocalOnlyModeNotice` when iCloud is off, signed out, or restricted. Its text comes from `SyncStatusSummary.Message` (one source of copy). `dismissLocalOnlyNotice()` hides it until the reason changes or the user signs in; the dismissed reason is persisted in `SyncAvailabilitySnapshot`, so it survives relaunch (`Message` raw values are therefore a persisted contract; an unknown stored value decodes as "not dismissed" without losing the rest of the snapshot). `SyncAvailabilityUI` renders it: `LocalOnlyNoticeBanner`, attached with `.localOnlyNotice(controller)` as a top safe-area inset, never modal, with a VoiceOver-reachable "Dismiss notice" button. The app hosts it on the root view (`Apps/Pulse/SyncComposition.swift` builds the store, `SyncEngine` and controller; `PulseApp` calls `start()` and `monitorPlatformSignals()`). `CKContainer` traps without the iCloud/CloudKit entitlement, which the app doesn't have yet, so CloudKit is only used when the build sets the `PULSE_CLOUDKIT` compilation condition alongside that entitlement (`CloudAccountSource`); otherwise the app runs local-only with status "couldn't determine" and never syncs. Debug builds accept `-PulseForceCloudAccountStatus noAccount|restricted|temporarilyUnavailable|couldNotDetermine` to force a state, e.g. to show the notice in the simulator. Lifecycle: `SyncLifecycle` is the single owner of `start()` + monitoring; every window calls `activate()` and the work runs once. Store failure: `StoreOpener.openStore()` falls back to a temporary in-memory store only so the app stays usable; the session is then marked `SyncDisabledReason.localStoreUnavailable`, the notice tells the user changes won't be saved and sync is off until restart, and availability state isn't written to disk. Device ID: `DeviceIdentityStore` keeps a random per-install UUID in Application Support (excluded from backup). It is synced (it keys per-device `MaxRegister` entries and breaks stamp ties), so if it can't be persisted the session is `.deviceIdentityUnavailable`: no sync and no edit stamping rather than a throwaway ID.
