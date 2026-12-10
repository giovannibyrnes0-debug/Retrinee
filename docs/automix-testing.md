# AutoMix analysis and handoff testing

The current implementation is analysis/planning plus a debug-only handoff probe. It does not render or play an AutoMix transition.

## Where each check runs

| Environment | Checks |
|---|---|
| Linux or macOS with a C compiler | `sh harness/automix/core-check.sh`: portable C analyzer, planner, quality-metric predicates, and Adaptive timing. This does not decode M4A, render a transition, or exercise Apple audio APIs. |
| macOS with Xcode and an iOS Simulator SDK | `sh harness/automix/analysis-check.sh` builds the UIKit/Foundation/SQLite export-index and analysis-cache harness; add a Simulator UDID to install and launch it. Apple-framework builds, `AVAudioFile`, `AVAudioEngine`, MediaPlayer/ActivityKit integration, and simulator-only harnesses require macOS. A simulator is not evidence of iPhone routing, Bluetooth, interruptions, or Spotify handoff behavior. |
| iPhone with the supported Spotify build and a Pixie-enabled Retrine build | Spotify-private player behavior, the `automix-handoff` diagnostic, actual Pixie M4A decoding/playback, audio-session coexistence, audible transitions, remote/AirPods/lock-screen controls, CarPlay, Live Activity, route changes, interruptions, backgrounding, and final Spotify state. Mark every result **needs device test** until it has been run and recorded on hardware. |

The portable C core is the only AutoMix validation available on Linux. Keep analysis,
planner, rendering math, and quality-gate measurements free of Apple dependencies so they
remain testable there; put Apple DSP accelerations behind `#if __APPLE__` with a tested
plain-C fallback. Objective-C wrappers and Apple frameworks cannot be validated in this
Linux/Codespaces environment. Do not infer device behavior from a passing portable harness.

## Step A: analysis and planning

On Linux or macOS, run the portable analyzer/planner tests:

```sh
sh harness/automix/core-check.sh
```

They cover synthetic click tracks at 100, 120, 124 and 128 BPM and half/double time, beat-grid stability, loudness response, key classification, planner fallbacks, and quality-gate metric thresholds. The quality-gate tests exercise the portable measurement predicate; they do not render audio or prove audible quality.

On macOS with Xcode and an iOS Simulator, build the export-index/cache harness:

```sh
sh harness/automix/analysis-check.sh
sh harness/automix/analysis-check.sh <SIMULATOR-UDID>
```

The first command builds the app; the second also installs and launches it. This harness tests the read-only Pixie export-index lookup, path validation, cache round-trip, and source-fingerprint invalidation. Its fixture is not valid audio, so it does not test `AVAudioFile` decoding or analysis of a real export.

The app's analysis is opportunistic: AutoMix must be enabled; Spotify must be playing locally in the foreground; both tracks must have indexed Pixie M4A exports; Low Power Mode must be off and thermal state below serious. Missing exports, decode errors, or unavailable analysis leave Spotify's transition unchanged. In Adaptive style, a valid non-gapless planner duration is used only for the exact analyzed pair when `SGTransitionFacts` also has a known-time Crossfade; otherwise the existing Spotify-metadata/duration heuristic remains the fallback.

The queue's “Planned: …” label is a candidate plan, not an active mix. The optional “Show transition indicator” setting is off by default. When enabled, the full player pill and mini-player glyph follow the reported position inside a known Crossfade window. This is a timing inference from Spotify's configured crossfade duration and track position, not an audio-level measurement of Spotify's mixer. Spotify AutoMix cue points do not expose a proven fade window, so they never show as active.

Adaptive's analyzed-pair duration is a temporary override. Before applying it, AutoMix persists the current three Spotify transition values. It restores them at the matching transition end, when AutoMix or Adaptive is turned off, when that pair has no usable analysis, or at launch if a previous process left an override marker. The metadata-based Adaptive duration remains the fallback after the planned override is cleared. `sh harness/automix/check.sh` includes cases for each restore path, pair matching, persisted recovery, and a failed restore write.

On device, use Adaptive with an analyzed Pixie M4A pair and a distinctive pre-plan crossfade value. Confirm the pre-plan values return after the incoming window ends; pausing or seeking inside that window must not be mistaken for completion. Then test turning AutoMix off mid-plan, changing to a pair without usable analysis, and force-quitting while a plan marker exists followed by relaunch. AutoMix-off must finish by restoring its original pre-AutoMix settings; startup must clear any stale plan marker.

On a test device, with Adaptive selected and AutoMix enabled:

1. Enable “Show transition indicator” and “Transitions in the queue”; use a local playlist with both current and next tracks exported by Pixie and indexed as M4A.
2. Confirm the queue can show “Planned: …” before the transition, while the Now Playing pill and mini-player glyph stay hidden.
3. During a known-time Crossfade window, confirm the pill appears in the full player and the glyph appears on the mini player; confirm both disappear when the window ends or playback is paused.
4. Repeat with a missing export, an unanalyzed pair, a gapless plan, an album context, and Spotify AutoMix metadata with unknown timing. No planner duration override or active indicator should appear for an ineligible pair; Spotify's existing transition behavior remains the fallback.
5. Disable “Show transition indicator” during playback and confirm both UI elements disappear immediately.

## Step B: direct local-audio handoff probe

See [automix-spike.md](./automix-spike.md) for the probe's procedure, limitations, and current verdict. Run it only on a test device with a FLEX build and a track whose seek position can safely be changed. The probe pauses Spotify, plays four seconds from the current Pixie M4A through a private `AVAudioEngine`, then seeks and resumes Spotify; it is not safe to treat as a transparent playback test.

## Not covered yet

There is no production transition renderer, two-deck engine, loop extender, per-deck processing, or handoff state machine. The active UI reflects only known-time Spotify Crossfade windows; it does not prove sample-level overlap or provide a local-engine transition. Those behaviors belong to the deferred Step C and must not be inferred from these tests. The simulator and device behaviors still require Apple-platform validation; the portable harness alone is not a release qualification.
