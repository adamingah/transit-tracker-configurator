# Transit Tracker for Mac

A Mac app for changing the settings of a [Transit Tracker](https://github.com/EastsideUrbanism/transit-tracker) over Wi-Fi or USB, with a live preview of its display. It is a personal project, not an official Eastside Urbanism release.

![Three of the night scenes](docs/night-scenes.png)

## What it does

- Finds the tracker on your network and mirrors its display with live times.
- Adds stops and routes from a map, with a travel time for each stop.
- Changes route names and colors, destination abbreviations, time labels and display options.
- Connects over USB when Wi-Fi isn't working, and can put the tracker on a new Wi-Fi network.
- Backs up every setting to a file, except the Wi-Fi password, and restores it.
- Shows the next arrivals in the Mac menu bar.

With version 2 of the [night firmware](https://github.com/adamingah/transit-tracker/tree/night-sky/firmware/custom), it also:

- Switches between sets of routes on a schedule, such as weekends or a morning commute.
- Turns trips amber when it's time to leave, and scrolls service alerts for Sound Transit and King County Metro.
- Chooses from nine night scenes and three holiday scenes, or shuffles them nightly, with real rain and snow. Any scene can be previewed on the tracker for 30 seconds.
- Installs firmware updates.
- Sets dimming times and brightness, including sunset to sunrise.

Edits show in the preview first. Nothing changes on the tracker until you click **Send to Tracker**.

## Installing

Download the app from [Releases](https://github.com/adamingah/transit-tracker-configurator/releases), unzip it and move it to Applications. It needs macOS 14 or newer. The app isn't notarized by Apple, so the first time you open it, macOS will block it. Go to System Settings > Privacy & Security and choose **Open Anyway**, or build it yourself.

## Building

Needs macOS 14 or newer and Xcode.

```bash
./scripts/build-app.sh
```

The app is written to `dist/Transit Tracker.app`. It has only an ad hoc signature.

Run the tests with `swift test`. To also test saving settings on a real tracker, set `TRACKER_HOST` to its address, or `TRACKER_USB` to its serial port; the test puts back what it changes.

## Privacy

The app talks to your tracker, the transit API server the tracker is set to use, and Apple Maps. It has no accounts or analytics. The tracker itself contacts the transit agencies when service alerts are on, open-meteo.com when real weather is on, and GitHub to check for firmware updates.

## Credit and licenses

Full notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

- The display layout is ported from the [Transit Tracker ESPHome component](https://github.com/tjhorner/esphome-transit-tracker) by TJ Horner, MIT License.
- Live times come from the [Transit Tracker API](https://github.com/tjhorner/transit-tracker-api) by TJ Horner.
- The display font is Pixolletta, under the [SIL Open Font License 1.1](https://scripts.sil.org/OFL).
- The night scenes and dimming code in `Sources/NightKit` are shared with the night firmware, under CC BY-NC-SA 4.0.
