# Matboard

A free photo widget for iPhone and iPad, with no ads and no tracking. Each widget picks its own photos and its own look, and your photos are never uploaded. If you turn on place captions, Apple looks up the place name from the photo's location.

## What it does

- Home Screen widgets in small, medium, and large sizes, plus extra large on iPad. The small widget also works in StandBy.
- Each widget draws from one source: a hand-picked set, any album (Favorites and the other system albums included), the whole library, or On This Day.
- Photos change every 15 or 30 minutes, every 1, 3, or 6 hours, daily at a time you choose, or only when you tap Next. They can be shuffled with no repeats until every photo has been shown, or shown newest or oldest first.
- Fill crops follow faces and the most eye-catching part of the photo, or a focus point you set by hand. Fit shows the whole photo.
- Mats in white, black, or a blur of the photo itself, filters (mono, warm, cool, fade), and an optional date and place caption.
- Save a look as a named preset and use it on any widget.
- Tap a widget to see the photo full screen, then move on, add it to Favorites, or share it.

## How it works

The app prepares each widget's photos while it is open: it picks them, crops and filters them at the widget's exact size, and saves them where the widget can read them. The widget only shows those prepared files, so it stays fast and light on memory and battery. Open Matboard now and then to bring in fresh photos.

## Building

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
MATBOARD_DEV_TEAM=<team id> xcodegen generate
xcodebuild -project Matboard.xcodeproj -scheme Matboard -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```

The app and the unit tests need no team in the simulator. Widget settings do: without one, iOS ignores what you choose in the widget and shows the whole library. To try them, or to run the `testDeletedPhoto` and `testDeletedLargePhoto` UI tests, build first, sign the result, then test it:

```sh
xcodebuild -project Matboard.xcodeproj -scheme Matboard -derivedDataPath build -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build-for-testing
scripts/sign-simulator.sh build/Build/Products/Debug-iphonesimulator/Matboard.app "<Apple Development certificate>"
xcodebuild -project Matboard.xcodeproj -scheme Matboard -derivedDataPath build -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test-without-building
```

The deployment target is iOS 17.

## License

Apache 2.0. See [LICENSE](LICENSE).
