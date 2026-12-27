# Daymark

A focus timer for macOS that hides distracting apps and blocks distracting websites while you work. Sessions and notes are stored on your Mac, with no account or server.

## Features

- Focus and break timers with a draggable ring, pause, notes and categories
- App blocking, and website blocking in Safari, Chrome, Arc, Brave, Edge and Vivaldi
- Blocking on a weekly schedule, even without a timer running
- Strict mode, which adds a 60-second wait before you can end focus early
- Daily goal, long breaks, stats and searchable history
- Global keyboard shortcuts, a menu bar timer and Shortcuts actions
- Today's Apple Calendar events beside the timer, with optional saving of finished sessions
- Dark mode, and backup and restore

Firefox isn't supported for website blocking.

## Build

You need macOS 14 or later and Xcode.

```sh
git clone https://github.com/YellowFoxH4XOR/daymark.git
cd daymark
xcodebuild -project Daymark.xcodeproj -scheme Daymark -configuration Debug -derivedDataPath .build build
open .build/Build/Products/Debug/Daymark.app
```

Debug builds need no developer account. Shortcuts actions only register in an app signed with a team ID. For that, set your own `DEVELOPMENT_TEAM` and signing identity in `project.yml`, run `xcodegen generate` ([XcodeGen](https://github.com/yonaskolb/XcodeGen)), and build the Release configuration.

## Test

```sh
xcodebuild -project Daymark.xcodeproj -scheme Daymark -destination 'platform=macOS' -derivedDataPath .build test
```

## Permissions

macOS asks for each of these only when you use the feature:

- **Automation**, to check and redirect tabs in each browser
- **Calendar**, to show events and save sessions
- **Notifications**, for timer alerts
