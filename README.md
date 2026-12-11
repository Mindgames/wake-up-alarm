# Wake up alarm

A local macOS alarm. Open `build/Wake up alarm.app`, choose a wake time and the number of minutes to play music, then select **Arm Alarm**. The app plays an original upbeat loop while the selected speaker ramps from 10% to 100%. It counts down aloud from 10 at full volume, then repeats your selected alarm sound until you select **Stop**. Stop also restores the device’s previous volume and mute state. Outputs without adjustable hardware volume use an in-app ramp.

## Screenshots

### Alarm setup

![Wake up alarm's retro radio console with rooster artwork, a large mint clock, and music, alarm, and audio output controls](screenshots/setup.png)

### Alarm armed

![Wake up alarm showing the upcoming alarm, time remaining, and Re-arm and Disarm buttons](screenshots/armed.png)

## Using the alarm

The output selector defaults to the Mac's built-in speakers when available. Choose **Refresh** if you connect another device. Arm the alarm again to apply changes to the time, delay, or output. The selected device controls all three audio stages.

Choose from five original music loops and five final alarms, including the real rooster. Arm again to apply sound changes to a scheduled alarm.

**Test** is available while disarmed and uses a four-second ramp, then plays the full countdown and repeats the selected alarm sound until you select **Stop**. It reaches full volume on the selected output.

The menu bar alarm icon shows the current status and lets you reopen the window, disarm, or stop. Closing the window keeps the alarm armed. The app remembers the last wake time and music duration you armed. While an alarm is playing, press Escape in the alarm window or select **Stop**.

Keep the app running and the Mac awake, with the selected output connected and its volume turned up. The app prevents idle system sleep while armed. Closing a MacBook lid, manually sleeping, quitting, or shutting down can interrupt the alarm.

To rebuild and open the app, run `./build.sh --open` from this folder. Build with the macOS 26 SDK or later. The app uses Liquid Glass on macOS 26 and later and standard controls on macOS 13–15. The build uses the macOS Swift compiler and `say`.

Rooster audio by alys, released into the public domain. [Recording and license](https://commons.wikimedia.org/wiki/File:Medium_rooster_crowing.ogg).
