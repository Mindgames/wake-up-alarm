# Wake up alarm

A local macOS alarm. Open `build/Wake up alarm.app`, choose a wake time and the number of minutes to play music, then select **Arm Alarm**. The app plays an original upbeat loop while the selected speaker ramps from 10% to 100%. It counts down aloud from 10 at full volume, then repeats a real rooster crow until you select **Stop**. Stop also restores the device’s previous volume and mute state. Outputs without adjustable hardware volume use an in-app ramp.

The output selector defaults to the Mac's built-in speakers when available. Choose **Refresh** if you connect another device. Arm the alarm again to apply changes to the time, delay, or output. The selected device controls all three audio stages.

**Test** uses a four-second ramp, then plays the full countdown and repeats the rooster crow until you select **Stop**. It reaches full volume on the selected output.

Keep the app open and the Mac awake, with the selected output connected and its volume turned up. The app prevents idle system sleep while armed. Closing a MacBook lid, manually sleeping, quitting, or shutting down can interrupt the alarm.

To rebuild and open the app, run `./build.sh --open` from this folder. The build uses the macOS Swift compiler and `say`.

Rooster audio by alys, released into the public domain. [Recording and license](https://commons.wikimedia.org/wiki/File:Medium_rooster_crowing.ogg).
