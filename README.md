<div align="center">

<img src="docs/icon.png" width="112" alt="Daymark icon: an orange sun setting behind dark lines">

# Daymark

A focus timer for macOS that hides distracting apps and blocks distracting websites while you work.

[![Tests](https://github.com/YellowFoxH4XOR/daymark/actions/workflows/tests.yml/badge.svg)](https://github.com/YellowFoxH4XOR/daymark/actions/workflows/tests.yml)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-lightgrey)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/timer-dark.png">
  <img src="docs/timer-light.png" width="700" alt="The Daymark timer, with a draggable ring set to 25 minutes">
</picture>

</div>

Your sessions and notes stay on your Mac. There is no account, server or tracking.

## Features

- **Timer:** focus and break timers with a draggable ring, pause, notes and categories
- **App blocking:** a blocked app is hidden when you switch to it, but keeps running
- **Website blocking:** block a list of sites, or allow only a list, in Safari, Chrome, Arc, Brave, Edge and Vivaldi
- **Schedule:** block at set times each week, even without a timer running
- **Strict mode:** ending focus early takes a 60-second wait
- **Progress:** daily goal, long breaks, stats and searchable history
- **Quick control:** global keyboard shortcuts, a menu bar timer and Shortcuts actions
- **Apple Calendar:** see today's events beside the timer, and save finished sessions if you want
- **Backup:** export your history to a file and restore it later

<table>
  <tr>
    <td>
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/blocking-dark.png">
        <img src="docs/blocking-light.png" alt="The Blocking page, with a list of apps and websites">
      </picture>
    </td>
    <td>
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/stats-dark.png">
        <img src="docs/stats-light.png" alt="The Stats page, with a chart of focus time by day">
      </picture>
    </td>
  </tr>
</table>

## Install

There is no ready-made download yet, so you build Daymark yourself. You need macOS 14 or later and Xcode 16 or later.

```sh
git clone https://github.com/YellowFoxH4XOR/daymark.git
cd daymark
xcodebuild -project Daymark.xcodeproj -scheme Daymark -configuration Debug -derivedDataPath .build build
open .build/Build/Products/Debug/Daymark.app
```

This needs no developer account. The one limit is that Shortcuts actions only appear in an app signed with a team ID. [CONTRIBUTING.md](CONTRIBUTING.md#signing) explains how to sign with yours.

## Permissions

macOS asks for each of these only when you use the feature:

| Permission | Why Daymark needs it |
| --- | --- |
| Automation | Check open tabs in each browser and redirect blocked ones |
| Calendar | Show today's events and save finished sessions |
| Notifications | Tell you when time is almost up or finished |

## Known limits

- Firefox isn't supported for website blocking.
- Blocking works only while Daymark is open.
- Blocking is there to help you focus. It isn't a security or parental control, and someone determined can get around it.

## Contributing

Bug reports, ideas and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and please follow the [code of conduct](CODE_OF_CONDUCT.md). To report a security problem, see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
