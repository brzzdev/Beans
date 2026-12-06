# Beans

A macOS menu bar app that prevents your display from sleeping.

A modern alternative to [Caffeine](https://intelliscapesolutions.com/apps/caffeine), [KeepingYouAwake](https://keepingyouawake.app), and similar utilities — built with SwiftUI and [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture).

## Features

- Prevent idle display sleep indefinitely or on a timer (30 min, 1 hr, 2 hr, 4 hr)
- Stay awake with the lid closed while plugged in, turning itself off when the lid reopens
- Middle-click the menu bar icon to toggle Stay Awake with Lid Closed
- Activate on launch
- Launch at login
- Notarized and signed for direct distribution
- Survives menu bar icon hiding (macOS 26+)

## Install

Download the latest release from the [Releases](https://github.com/brzzdev/Beans/releases) page, unzip, and drag `Beans.app` to `/Applications`.

### Build from source

```bash
just build    # build
just test     # run tests
just install  # archive, sign with Developer ID, install to /Applications
```

Requires Xcode 26+ and [mise](https://mise.jdx.dev). `mise install` provides [just](https://github.com/casey/just) and the rest of the tooling.

## How it works

Beans holds an `IOPMAssertionCreateWithName` power assertion of type `PreventUserIdleDisplaySleep`. This prevents the display from dimming or sleeping due to inactivity. Closing the lid or manually sleeping the Mac still works normally, unless you turn on Stay Awake with Lid Closed.

### Stay Awake with Lid Closed

A power assertion can't stop a MacBook sleeping when its lid closes, so this option uses a helper that runs as root and sets the system-wide `SleepDisabled` setting. The first time you use it, macOS asks you to allow the helper in System Settings › General › Login Items & Extensions. The option appears only on Macs with a lid and works only while plugged in.

The override lasts for one lid close. The helper ends it, then sleeps the Mac if the lid is still shut, when:

- the lid reopens
- the Mac switches to battery
- the Mac runs hot
- Beans quits, crashes, or stops responding
- you turn the option off or deactivate Beans

If turning the option on also started keeping the display awake, that stops with the override. Beans never restores the override on relaunch. Remove Helper in the menu unregisters the helper.

## License

MIT
