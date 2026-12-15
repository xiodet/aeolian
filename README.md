# Aeolian

A volume mixer for the macOS menu bar: a volume slider and a mute button for every app that plays sound.

<img src="docs/screenshot.png" width="320" alt="The Aeolian window: sound output, notifications and app volumes">

## What it does

- A volume and a mute button for each app, with a live level meter.
- Choice of the sound output, with the device volume. The choice holds when AirPods try to take the sound.
- A device of its own for any app, for example music on the speakers and a call in AirPods.
- Notification sounds: their volume and the device they play on.
- Microphone: the chosen microphone holds when headphones connect, so AirPods keep high-quality sound in calls.
- Volume keys control the device chosen in Aeolian.
- Starts at login if you turn it on in Settings.
- English, Ukrainian and Russian.

Aeolian uses only public macOS APIs (Core Audio process taps). It installs no drivers and needs no administrator password. Sound is not recorded, saved or sent anywhere.

## Requirements

macOS 14.4 or later.

## Install

1. Download `Aeolian.zip` from [Releases](../../releases) and unzip it.
2. Move `Aeolian.app` to the Applications folder.
3. Open it. Aeolian is not signed with a paid Apple certificate, so macOS stops it the first time. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Aeolian, then confirm.

The harp sign appears in the menu bar. There is no Dock icon.

Updates keep the permissions: a new version from Releases does not ask for them again.

## Permissions

- **Screen & System Audio Recording** (audio only): needed to change the volume of other apps. macOS asks the first time an app plays sound. If it was declined, Aeolian shows a button to the right page of System Settings.
- **Accessibility**: only for volume keys while the output chosen in Aeolian differs from the one macOS uses. Asked when first needed; everything else works without it.

## Privacy

Sound never leaves your Mac. Anonymous statistics are off by default. If you turn them on in Settings, once a day Aeolian sends to TelemetryDeck: its version, the macOS version, the Mac model (like `Mac16,13`), the processor architecture, the interface language, its average and peak processor load, its memory, the number of apps it controls and the number of audio errors. No names of apps or devices, nothing about you. **What is sent…** in Settings shows the exact data.

## Known limitations

- Right after Aeolian starts, an app that has been paused for over 3 seconds may play for about 0.02 s at its own volume when it resumes.
- While Aeolian restarts (update), apps play at their own volume for a fraction of a second.
- An app sent to a device of its own still opens its sound on the main output. When that device changes its mode (AirPods entering or leaving a call), the app pauses for about 0.1–0.6 s. To avoid it, set the main output to the speakers and send the call app to the AirPods.

## Uninstall

Quit Aeolian from its window and move `Aeolian.app` to the Trash. To remove its settings too:

```bash
defaults delete io.github.xiodet.aeolian
```

## Building

Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) are needed.

```bash
./scripts/gen.sh
./scripts/build.sh
```

## License

[MIT](LICENSE)
