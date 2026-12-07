# AutoMix local-audio handoff spike

## Question

Can Retrine pause Spotify, play a short segment from the current track's Pixie M4A export through a private `AVAudioEngine`, then seek and resume Spotify on the same track?

This is a narrow lifecycle probe for direct local-audio-to-Spotify handoff. It is not a two-deck transition and does not establish a seamless audible join.

## Probe

`tweak/Sources/Diagnostics/AutoMixHandoffSpike.m` implements the `automix-handoff` command, exposed only by the `SG_DRIVER` diagnostics driver in `tweak/Sources/Diagnostics/Driver.m`.

Run on a test iPhone with a FLEX build open in the foreground, local Spotify playback, and an indexed Pixie M4A export for the current song:

```sh
make install FLEX=1
scripts/phone.py automix-handoff
```

The command pauses Spotify, opens the indexed export, waits for Spotify to report that it is paused, plays four seconds starting at Spotify's reported position, stops the private engine, seeks Spotify forward by the same four seconds, and resumes it. It reports whether local non-silent audio rendered, the first-render delay, rendered frame count, and whether Spotify resumed near the requested position.

**This is disruptive:** the probe pauses and seeks the currently playing Spotify track. Use a disposable test session. If the export is missing or any step fails, it attempts to resume the same track when it is still paused; this recovery has not been validated on-device.

## Result

**NO-GO for Step C pending a device run.** This probe has not been built with an Apple SDK or run on an iPhone in the current environment. No measured latency, audio-boundary result, or playback-continuity result is available.

Even a successful command result would prove only that a private engine rendered samples and Spotify later reported a resumed position. It does not measure an acoustic gap or overlap; test Now Playing ownership, lock-screen/AirPods controls, Live Activity, queue state, interruptions, route changes, backgrounding, and failure recovery separately. The probe does not test local-to-local track handoff or a mixed segment.

## Evidence required before Step C

On Spotify 9.2.2, record the command output and device log for repeated runs with different indexed M4A exports. Listen to both boundaries and verify the actual playback position, Now Playing/lock-screen state, Live Activity and controls before and after the probe. Repeat after a manual interruption (pause/skip) during local playback and after a route change. Any failure to restore normal Spotify playback, any stuck pause, duplicate audio, or unexplained position jump is a NO-GO. Do not infer the Step C two-track handoff from this single-track probe.
