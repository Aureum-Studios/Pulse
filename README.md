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
