<img src="icon.png" alt="Sideclamp logo" align="right" width="160">

# Sideclamp

[![Sideclamp Build Status](https://github.com/cjdbarlow/sideclamp/actions/workflows/release.yml/badge.svg)](https://github.com/cjdbarlow/sideclamp/actions/workflows/release.yml)

A small macOS menu bar app that starts Sidecar automatically when your iPad is plugged in. This removes the exhausting tax of tediously picking it from the Display menu each time.

## Requirements

- A Mac and iPad that already work together with Sidecar
- macOS 13 or later

## Installation

1. Download a version from the [Releases page](https://github.com/cjdbarlow/sideclamp/releases).
2. Drag `Sideclamp.app` into `/Applications`.
3. Open it. An iPad icon appears in the menu bar.

## Build with Xcode

Only needed if you want to build it yourself. Requires Xcode.

1. Open `Sideclamp.xcodeproj` in Xcode.
2. Choose **Product > Build** (⌘B).
3. Choose **Product > Show Build Folder in Finder**. The app is at `Products/Debug/Sideclamp.app`.
4. Drag `Sideclamp.app` into `/Applications` and open it.

Or build an optimised copy from the terminal:

```sh
xcodebuild -project Sideclamp.xcodeproj -scheme Sideclamp -configuration Release -derivedDataPath build
```

The app is then at `build/Build/Products/Release/Sideclamp.app`.

The project is set to "Sign to Run Locally", so no Apple developer account is needed to build and run it on your own Mac. To sign it for other people, set your own team and bundle identifier under **Signing & Capabilities**.

## Using it

When active, Sideclamp shows an iPad icon in the menu bar with:

- The current state (e.g. "Connected to My iPad")
- **Connect now** / **Disconnect**
- **Auto-connect when plugged in** (on by default)
- **Launch at login** (move the app to `/Applications` before turning this on)

It tries to connect when:

- An iPad is plugged in via USB
- The Mac wakes from sleep (for an iPad that is connected when the computer starts)
- The Mac's screen is unlocked

After one of these events occurs, Sideclamp retries every 3 seconds for up to 60 seconds.
Sideclamp does not reconnect on a timer. If you disconnect by hand, Sidecar stays off until the next trigger above.

## Troubleshooting

Run the app with `--status` to print what it can see, then exit:

```sh
/Applications/Sideclamp.app/Contents/MacOS/Sideclamp --status
```

## Limitations

- Sideclamp calls Apple's private `SidecarCore` framework, so a macOS update could break it  
If that happens the menu bar *should* show "Sidecar framework not found on this macOS".
- Sideclamp does not work if the iPad is paired over Wi-Fi. This is intentional.
- I have only tested it for me
