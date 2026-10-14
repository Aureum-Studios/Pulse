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
- **Local-only mode notice (AUR-45):** `SyncAvailabilityController.localOnlyNotice` returns a non-blocking `LocalOnlyModeNotice` when iCloud is off, signed out, or restricted. Its text comes from `SyncStatusSummary.Message` (one source of copy). `dismissLocalOnlyNotice()` hides it in memory until the reason changes or the user signs in. Model only: rendering it in the UI is [AUR-69](https://linear.app/aureum-studios/issue/AUR-69/show-localonlynotice-in-ui-with-dismissal).
- **Onboarding skip (AUR-43):** `OnboardingGate.decide(rounds:presence:)` (`SyncAvailability`) confirms one sync round through `SyncAvailabilityController.confirmSyncRound()`, the single round scheduler (it joins a pass already running, e.g. the launch round, or runs one; cancelling the owning task fails the round for joiners too) and then skips onboarding if there is any local `Feed` after that confirmed round (`LibraryQueries.hasSubscriptions(in:)` via `LibrarySubscriptionPresence`). That includes everything CloudKit holds for the Apple ID, and also a local-only library with an empty cloud. A failed round (offline, no iCloud) shows onboarding *(placeholder, pending Osniel's decision on the failure policy)*; picks made there merge with the cloud library later. The app does not call it yet (no onboarding UI exists on `main`).
- **Today layout (AUR-28):** `TodayComposer` (`TodayComposer` target) is a pure function: `TodayLibrarySnapshot` + `TodaySettings` + an injected `TodayClock` (or explicit `now`) → `TodayLayout` (hero, sections of `TodayCard`s, `TodayEmptyState`: `.noFeeds` / `.noItems` / `.allCaughtUp`). No I/O and no SwiftData/SwiftUI types, so it is presentation-agnostic and its tests run on Linux. Item dates use `ReadState.coverageDate`'s formula; sections follow `TodaySectioning` (`.time`, `.folder`, `.both`; raw values, folder-name key and effective date are pinned to SyncStore by the Apple-only `TodayComposerParityTests`). Building the snapshot from SyncStore rows and rendering it are follow-ups.

## StarterCatalog

`Onboarding` (AUR-42, pure Swift; SwiftUI `OnboardingView` behind `#if canImport(SwiftUI)`) is the first-run flow: `OnboardingCopy` (welcome “magazine for your feeds”, iCloud sync with no account, loading/all-failed text; keyed `NSLocalizedString`s), `OnboardingChoice` (Starter topics and Import OPML equally `.primary`; Paste URL and Skip always visible as `.secondary`), and the `@Observable` `OnboardingModel` state machine: `welcome → loading(FirstFeedsProgress) → finished | allFailed`, `allFailed → welcome` (retry) or `finished` (skip). Loads start only from `welcome` (no double start, nothing after finish/skip); cancellation goes back to `welcome`; progress tracks attempted and succeeded separately (determinate per starter feed, label “{attempted} of {total} feeds” plus a separate failure count, VoiceOver announcements per step change via `OnboardingCopy.announcement(for:)`: loading start and every 5 feeds, “Couldn’t load any feeds” on all-failed, “You’re all set” on finish; indeterminate for one OPML import / pasted URL). Copy keys (`onboarding.*`) resolve from `Bundle.main`, so the app’s string catalog owns translations. Subscribe/import are injected closures. Tests: `Tests/OnboardingTests` (Linux too). Not yet wired into the app target.

`StarterCatalog` (Foundation-only, builds on Linux) is the onboarding starter pack: categories → curated feeds.

- **Data:** `Sources/StarterCatalog/Resources/starter-catalog.json` (`schemaVersion` 1). Each category has a stable `id`, a localized `name` map (must include `en`), an optional SF Symbol, and feeds (`title`, https `feedURL`, optional http(s) `siteURL`, optional localized `summary`). `StarterCatalogDecoder` validates the file and rejects blank ids/names/titles, invalid URLs and duplicate feeds; it never drops bad entries silently.
- **Swappable source:** onboarding depends on `StarterCatalogProviding`. `BundledStarterCatalogProvider` reads the bundled JSON; a future remote provider can reuse `StarterCatalogDecoder` (same wire format). `StaticStarterCatalogProvider` is for tests/previews.
- **Localization:** names/summaries live in the data (`LocalizedText`), so remote catalogs can add categories without an app update. Resolution: exact locale → script (`zh-Hant-TW`, `zh-Hant`) → `lang-Region` → `lang` → any same-language key (sorted) → `en`.
- **Feed identity:** `StarterFeed.id` mirrors `FeedFetching.FeedURLNormalizer` (lowercased scheme/host, no fragment/default port/trailing slash), guarded by `OPMLServiceParityTests`.
- **Selection:** `StarterCatalogSelection` handles preview-before-subscribe, multi-category select, and per-feed unticking (global across categories); `feedsToSubscribe` is de-duplicated.
## FeedHealth (AUR-40)

`FeedHealth` target (pure Swift, so it builds and tests on Linux): per-feed device-local failure history (`FeedHealth`: consecutive failures saturating at `Int.max`, last error class, last failure, last success). `FeedHealthTracker(policy:)` owns one `FeedHealthPolicy` and applies it to every record (the app holds a single shared tracker): exponential backoff with a finite ceiling (`FeedBackoffPolicy`, default 15 min doubling to 24 h; reset on success; a user "Retry now" ignores backoff; constant-time delay math; a clock that moved back past the last failure makes the feed due), and a banner / Following-tile marker from `bannerThreshold` consecutive failures (default 3) with actions Retry now, Open site, Edit URL, Unsubscribe. **FeedHealth never unsubscribes a feed**; Unsubscribe only happens when the user taps it. FeedFetching maps `FeedFetchError` to `FeedFailureClass` with an exhaustive switch. Tests: `Tests/FeedHealthTests` (Linux too) and `FeedFailureClassMappingTests` in `Tests/FeedFetchingTests`.

**Refresh (AUR-37):** `RefreshCoordinator` target (depends only on `FeedHealth`; builds and tests on Linux). Triggers: `.launch` (started once by `RefreshEnvironment`, independent of any window) and `.pullToRefresh` (`ContentView` `.refreshable`), `.backgroundTask` (iOS `BGAppRefreshTask` via `BGTaskRefreshScheduler` + `BackgroundRefreshRunner`, registered in `App.init`; macOS `NSBackgroundActivityScheduler` via `MacBackgroundActivityRefresh`), `.macTimer` (`PeriodicRefreshLoop` in the window's `.task`, so it stops when the window closes) and `.retryNow(feedID:)`. One identifier, `RefreshTaskIdentifier.value` = `studios.aureum.pulse.refresh`, is in `BGTaskSchedulerPermittedIdentifiers` with the `fetch` background mode (project.yml → `Apps/PulseSupport/Info.plist`). Every fetch, batch or Retry Now, takes one of `maxConcurrentFeeds` slots and runs inside a `RefreshPermitting` permit (production: FeedFetching's `PerHostConcurrencyLimiter`); an in-flight feed is never fetched twice (a second request joins it). A failing feed is recorded in FeedHealth and never aborts the batch. Automatic triggers and pull-to-refresh skip feeds in backoff; Retry Now uses `isDue(userInitiated: true)`. Overlapping triggers share one batch, which is cancelled only when every waiting caller is cancelled, so a BG expiry or closed window never cancels a pull that joined it; a cancelled caller (e.g. an expired BG task, which completes with `success: false` straight from its expiration handler) returns at once. Reports carry the caller's own trigger. `RefreshInterval` is only a request to the OS. `FeedRefreshPipeline` (Apple only) is the production `FeedRefreshing`: conditional GET with stored validators through `FeedFetchingClient`, parse, upsert into SyncStore via a `@ModelActor`, failures classified with `FeedFailureClass(FeedFetchError)`. Joining shared work is atomic on the coordinator actor (`SharedWork.join()` then `value(_:)`), and a late-finishing cancelled fetch never evicts its replacement. `FeedLibraryWriter` (the SwiftData side) lives in SyncStore behind `FeedLibraryWriting`. Known limits: feed health is in memory, so backoff resets on relaunch; permanent redirects (`permanentURL`) are not persisted; interval changes apply to the macOS scheduler and BG request at next launch. Tests: `Tests/RefreshCoordinatorTests`.

## Reader presentation (ReaderPresentation)

AUR-36. `HTMLSanitizer` cleans an item's HTML against an allowlist: scripts, styles, iframes/embeds, forms, comments, event handlers and unknown attributes are removed; structure, images and links are kept. URLs resolve against the article URL (`http(s)` only; links may also be `mailto:`/`tel:`), lazy-loader `data-src` images are promoted, all images get `loading="lazy"`, and 1x1/tracker images are dropped. `ReaderStylesheet` produces the shared CSS (`Settings.textSize` × Dynamic Type, `prefers-color-scheme` dark mode, logical properties for RTL); `ReaderDocument` wraps it with `<html dir>` (detected from content) and a no-script CSP. `ReaderWebView` (WebKit, iOS and macOS) renders it with JavaScript off and hands tapped links to `onOpenLink` (`ReaderLinkPolicy`: in-app browser or external). No full-text extraction. The module is pure Swift outside `#if canImport(WebKit)`, so `Tests/ReaderPresentationTests` also runs on Linux.
