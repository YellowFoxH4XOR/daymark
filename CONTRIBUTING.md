# Contributing to Daymark

Thanks for helping. Small fixes can go straight to a pull request. For a new feature or a large change, open an issue first so we can agree on the approach before you spend time on it.

## Set up

You need macOS 14 or later and Xcode 16 or later. Open `Daymark.xcodeproj`, choose the Daymark scheme and run it.

The Xcode project is generated from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen). If you add, move or remove a file, or change a build setting, edit `project.yml` if needed and regenerate:

```sh
brew install xcodegen
xcodegen generate
```

Commit the regenerated project along with your change.

## Protect your own data

Daymark keeps its history in `~/Library/Application Support/Daymark`. While developing, point it at another folder so you don't touch your real sessions:

```sh
.build/Build/Products/Debug/Daymark.app/Contents/MacOS/Daymark -storeDirectory /tmp/daymark-dev
```

In Xcode, add the same argument under Product > Scheme > Edit Scheme > Run > Arguments.

## Test

```sh
xcodebuild -project Daymark.xcodeproj -scheme Daymark -destination 'platform=macOS' -derivedDataPath .build test
```

The same tests run on GitHub for every pull request. They cover the timer, schedules, blocking rules and backups. Hiding apps, redirecting tabs, permissions and layout aren't covered, so check those by hand when you change them, in both light and dark mode.

## Where things are

| File | What it does |
| --- | --- |
| `DayStore.swift` | Timer state, strict mode, and when blocking applies |
| `Interval.swift` | Stored sessions and settings |
| `Enforcer.swift` | Hides apps and redirects browser tabs |
| `BlockWindow.swift` | Weekly blocking schedule |
| `CalendarService.swift` | Apple Calendar |
| `HotKeys.swift` | Global keyboard shortcuts |
| `Backup.swift` | Export file format |
| `Intents.swift` | Shortcuts actions |
| `*Page.swift`, `LibraryPages.swift` | The app's screens |

## Stored data

People's history has to survive updates. Give every new property on `Interval` or `Preferences` a default value, and check that a store made by the previous version still opens. If you change the backup format, raise `Backup.currentVersion` and keep reading older files.

## Signing

Debug builds are signed locally and need no account. Shortcuts actions only register in an app signed with a team ID. To test them, set `DEVELOPMENT_TEAM` and `CODE_SIGN_IDENTITY` for Release in `project.yml` to your own, regenerate the project and build the Release configuration. Please leave those signing changes out of your pull request.

## Pull requests

- Keep each pull request to one change.
- Explain what changes for the person using the app, and how you checked it.
- Add a test when you fix a bug or add logic that can be tested.
- Include a screenshot for visible changes.
- Add a line to `CHANGELOG.md` if people will notice the change.

By contributing, you agree that your work is released under the [MIT license](LICENSE).
