# Conventions

Face B is an open source (MIT) macOS app that shows a 3D living room with a turntable on the desktop,
behind the icons, reacting to what plays in Deezer, Spotify or Apple Music.

## Tools

- Swift 6 and the Command Line Tools are enough: no Xcode, no `xcodebuild`, no Metal compiler, no CMake.
- SwiftPM only (tools version 6.0, platform macOS 15).
- XCTest is not available with the Command Line Tools. Use Swift Testing (`import Testing`).

## Build and test

- Tests: `scripts/test.sh [swift test arguments]`
- App: `scripts/build-app.sh` produces `build/Face B.app`.
- Set `SCRATCH=<folder>` to use another build folder than `.build`, for example to run two builds side by side.

Swift Testing only works with these flags, where `F=/Library/Developer/CommandLineTools/Library/Developer`
(`scripts/test.sh` already passes them):

```
swift test -Xswiftc -F$F/Frameworks -Xlinker -F$F/Frameworks \
  -Xlinker -rpath -Xlinker $F/Frameworks -Xlinker -rpath -Xlinker $F/usr/lib
```

## Targets

| Target | Depends on | Owns | Tests |
| --- | --- | --- | --- |
| `FaceBCore` | Foundation, simd only | shared types, settings and layout stores | `FaceBCoreTests` |
| `NowPlaying` | Core | reading and controlling the players, the Deezer queue (`Deezer/`), finding the lyrics (`LyricsFinder`); `Sources/NowPlaying/Resources` | `NowPlayingTests` |
| `RoomKit` | Core, RealityKit, Metal | the 3D room (`Room/`), the computed one (`Realistic/`), both behind `DesktopRoom`; `Sources/RoomKit/Resources` | `RoomKitTests` |
| `Editor` | Core, RoomKit | layout editing | `EditorTests` |
| `DesktopShell` | Core, AppKit, SwiftUI | desktop windows, menu, settings UI | `DesktopShellTests` |
| `FaceBApp` | all of the above | executable that wires everything together | none |

### Resources

Do not use `Bundle.module` directly: inside the packaged app it does not look in `Contents/Resources`.
Use `NowPlayingResources.bundle` / `RoomKitResources.bundle` (or `.directory`). Files keep their
`Resources/` subdirectory inside the bundle, for example
`RoomKitResources.bundle.url(forResource: "lamp", withExtension: "usdz", subdirectory: "Resources")`.

## Public types (`FaceBCore`, all `Sendable`)

- `Track`: `id`, `title`, `artist`, `album`, `duration: TimeInterval?`, `artwork: Data?`, `sourceBundleID`. `Equatable`.
- `PlaybackState`: `track: Track?`, `isPlaying`, `elapsed`, `timestamp`, `rate`;
  `position(at:)` is frozen when paused and clamped to `0...duration`.
- `PlayerCommand`: `play`, `pause`, `togglePlayPause`, `next`, `previous`, `seek(TimeInterval)`.
- `NowPlayingProviding` (`@MainActor`, class bound): `state`, `history` (most recent first, excludes the
  current track, at most 5), `onChange`, `start()`, `stop()`, `send(_:)`.
- `AmbienceMode` (`auto`, `day`, `night`): `resolved(at:calendar:) -> Ambience`; in `auto`, day lasts
  from 08:00 to 18:59.
- `Ambience` (`day`, `night`), `CameraFraming` (`wide`, `mid`, `close`, `television`), `Support` (`floor`, `furniture`, `wall`).
- `AssetDescriptor`: `id`, `name`, `file`, `category`, `support`, `defaultScale`.
- `PlacedObject` (`Identifiable`): `id: UUID`, `assetID`, `position`, `rotationY`, `scale`, `support`,
  `photoPath` (the image of a frame).
- `CameraPose`: `position`, `target`, `fieldOfView`.
- `RoomLayout`: `objects`, `customCamera`, `framePhotoPath` (older files only: `sharePhoto()` moves it to the frames).
- `AppSettings`: `ambience`, `framing`, `transparentBackground`, `isRealistic` (default true), `showsUpcoming` (default true), `showsLyrics` (default false),
  `lyricsPlaces` (one `LyricsPlace` per framing, the standard one when missing), `clickZonesEnabled` (default true),
  `allowAllApps` (default false), `players` (default Deezer only), `enabledDisplayIDs: [String]?` (nil means every display), `launchAtLogin`.
- `Lyrics`: `init(lrc:)`, `index(at:)`, `changes(in:after:)`. `LyricsStatus`: `idle`, `searching`, `found`, `missing`, `unreachable`.
- `LyricsPlace`: `x`, `y`, the centre of the block as fractions of the screen; `standard(_:)` gives the default for a framing.
- `SettingsStore`, `LayoutStore`: `init(directory:)`, `load()`, `save(_:)`. Atomic JSON writes, by default in
  `~/Library/Application Support/FaceB`. A missing file gives defaults; a corrupt one is renamed to
  `<name>.bak` and gives defaults.

When adding a field to `AppSettings` or `RoomLayout`, decode it with `decodeIfPresent` so that existing
files stay valid.

## Realistic images

- `Resources/bake/bake.py` computes them with Blender; it is bundled because the app runs it for rearranged rooms.
- `scripts/realistic/build.sh` rebuilds `Resources/realistic` for the default room. Run it after any change to
  `RoomScene.defaultLayout()`, to `Framing` or to the turntable, and update `scripts/realistic/room.json`.
- `bake/turntable.obj` is an export of `Turntable/`: export it again when the turntable changes.
- Run one Blender at a time: two of them run out of graphics memory.
- ImageIO cannot read DWA compressed EXR files: use PIZ or ZIP.

## Style

- UI text is in French.
- Code and comments are in English. Comments are rare.
- No absolute home directory paths in files.
