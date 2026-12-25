# Transit Tracker for Mac

A Mac app for changing the settings of a [Transit Tracker](https://github.com/EastsideUrbanism/transit-tracker) over Wi-Fi, with a live preview of its display. It is a personal project, not an official Eastside Urbanism release.

![Three of the night scenes](docs/night-scenes.png)

## What it does

- Finds the tracker on your network and mirrors its display with live times.
- Adds stops and routes from a map, with a travel time for each stop.
- Changes route names and colors, destination abbreviations, time labels and display options.
- Chooses from nine night scenes, or shuffles them nightly, and previews any of them on the tracker for 30 seconds.
- Sets dimming times and brightness, including sunset to sunrise. Night scenes and dimming need the [night firmware](https://github.com/adamingah/transit-tracker/tree/night-sky/firmware/custom).

Edits show in the preview first. Nothing changes on the tracker until you click **Send to Tracker**.

## Installing

Download the app from [Releases](https://github.com/adamingah/transit-tracker-configurator/releases), unzip it and move it to Applications. It needs macOS 14 or newer. The app isn't notarized by Apple, so the first time you open it, macOS will block it. Go to System Settings > Privacy & Security and choose **Open Anyway**, or build it yourself.

## Building

Needs macOS 14 or newer and Xcode.

```bash
./scripts/build-app.sh
```

The app is written to `dist/Transit Tracker.app`. It has only an ad hoc signature.

Run the tests with `swift test`. To also test saving settings on a real tracker, set `TRACKER_HOST` to its address; the test puts back what it changes.

## Privacy

The app talks to your tracker, the transit API server the tracker is set to use, and Apple Maps. It has no accounts or analytics.

## Credit and licenses

Full notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

- The display layout is ported from the [Transit Tracker ESPHome component](https://github.com/tjhorner/esphome-transit-tracker) by TJ Horner, MIT License.
- Live times come from the [Transit Tracker API](https://github.com/tjhorner/transit-tracker-api) by TJ Horner.
- The display font is Pixolletta, under the [SIL Open Font License 1.1](https://scripts.sil.org/OFL).
- The night scenes and dimming code in `Sources/NightKit` are shared with the night firmware, under CC BY-NC-SA 4.0.
