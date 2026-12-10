# Local Mix Mode investigation

Evidence reviewed 2026-12-07. Investigation only: no playback or feature code was changed.
This is a source/API review, not a result from Spotify or an iPhone. The existing
`automix-handoff` probe has not been run on a device (`Diagnostics/AutoMixHandoffSpike.m`,
`SGAutoMixHandoffProbeCommand`).
References to `Shared/` and `Redesigned/` below are under `tweak/Sources/`.

## Verdict

**GO-WITH-LIMITS for a hidden, fail-closed Milestone 1 prototype only. NO-GO for production use or Milestone 2 rendering until the device gates below pass.**

The codebase has a Spotify pause/resume/seek surface, ordered track identities, a read-only
Pixie M4A index, reusable portable analysis/planning/quality metrics, and an existing
debug probe that starts a private `AVAudioEngine`. These make a whole-run experiment
plausible. They do not prove that Spotify stays paused, that its audio session remains
available, that local play is reported to Spotify, or that lock-screen/CarPlay/Live
Activity controls can be redirected safely. A local run also needs to reconcile Spotify's
paused current track to the last locally played occurrence before Spotify resumes. No such
run-level handoff exists yet.

The plan/analysis layer is reusable: `RTTrackAnalyzerAnalyze` and
`RTTrackAnalyzerAnalyzeMono` are in `Shared/AutoMix/RTTrackAnalyzer.c` /
`RTTrackAnalyzer.h`; `RTMixPlannerChoose`, `RTMixPlannerSaferStyle`, and
`RTMixQualityGateMeasure` are in `RTMixPlanner.c` / `RTMixPlanner.h`.
`SGAutoMixAnalysis.m` currently analyzes indexed exports and publishes candidate plans;
`SGAutoMixPlannedOverride.m` persists/restores Spotify transition preferences; and
`SGTransitionFacts.m` publishes `RTAutoMixStateChanged`. None of these plays audio.

## Findings

### (a) Pausing, silencing, resuming, and Spotify's paused-state behavior

- The declared player API provides `pause:`, `resume:`, `seekTo:`,
  `skipToNextTrackWithOptions:`, and `skipToPreviousTrackWithOptions:` in
  `tweak/Sources/Headers/SPTPlayer.h` (`SPTPlayer`). Spotify state reports `isPaused`,
  `isPlaying`, `position`, and the current track in the same header (`SPTPlayerState`).
- The existing diagnostic probe pauses the current Spotify track, polls until that same
  track reports paused (up to 2 seconds), starts an `AVAudioEngine` player node for four
  seconds from the export, stops it, seeks Spotify forward, then resumes. Its recovery
  path resumes a paused Spotify track on some failures. It does not hand off between
  tracks or measure acoustic overlap/gap (`Diagnostics/AutoMixHandoffSpike.m`:
  `SGAutoMixHandoffProbeCommand`, `resumePausedTrack`).
- No separate Spotify “silence but keep playing” API or verified immediate output-mute
  control was found in the declared player surface or this probe. Pausing is the only
  demonstrated Spotify-side stop action in the probe. Render-buffer drain and the audible
  pause-to-engine boundary have not been measured.
- **Unverified:** no reviewed source establishes whether Spotify automatically resumes
  itself, changes its player state, or deactivates/reclaims audio while paused. The probe
  only polls state during its four-second local segment; it has never run on an iPhone.
  Do not assume a paused Spotify player remains inert for an entire run.
- A run-level hand-back is materially different from the probe: Spotify would still be
  paused at the run's first occurrence. Before resuming it must be moved to the correct
  queued occurrence and position, or left paused if the user paused locally. The API has
  skip-to-next-track and seek methods, but this precise multi-track reconciliation is not
  implemented or device-verified (`SPTPlayer.h`; probe symbol above).

### (b) Spotify audio-session category/options and engine coexistence

- No `setCategory:`, `setMode:`, or `setActive:` call was found in `tweak/Sources/Shared`;
  the app's Spotify-owned session configuration is therefore not established by this
  source review. The references to `AVAudioSession.sharedInstance` in this layer are
  route/notification consumers, not evidence of Spotify's category/options (for example,
  `Shared/Lossless/SGSourceEvents.x`, route-change observer).
- An `AVAudioEngine` uses the process audio session; it does not get a separate private
  session that can independently avoid Spotify's activation/deactivation policy. The
  handoff probe constructs and starts an engine but does not inspect category, mode,
  options, activation, interruptions, or competing Spotify activity
  (`Diagnostics/AutoMixHandoffSpike.m`: engine setup in `SGAutoMixHandoffProbeCommand`).
- **Unverified:** Spotify's actual category/options, whether it stays active while
  paused, whether starting the local engine interrupts Spotify, and whether Spotify
  later changes the session or takes output back. A device trace of session category,
  mode, options, route, interruptions, and engine start/stop is required. Coexistence
  cannot be claimed from the simulator or this code.

### (c) Now Playing, remote controls, CarPlay, Live Activity, queue, and mini player

- Spotify's `MPNowPlayingInfoCenter` setter is augmented by
  `Shared/Player/NowPlayingExtras.x` (`-[MPNowPlayingInfoCenter setNowPlayingInfo:]`).
  It preserves Spotify's dictionary, overlays registered extras, and tracks Spotify's
  elapsed-time/playback-rate clock. It does not make the local engine the metadata or
  playback-clock owner. A local-active path would need to publish the audible track,
  artwork, duration, elapsed time, and rate, and prevent later Spotify setter calls from
  replacing that projection.
- No play/pause/next/previous/seek `MPRemoteCommandCenter` handler was found in the
  tweak. `Shared/AnimatedArtwork/LockScreenStar.x` hooks the like command only. Spotify
  transport commands are used directly by the app and Live Activity; to route external
  controls to the local player, the prototype needs one verified command-dispatch
  boundary (remote-command targets or the player's transport selectors), with no
  duplicate action when the local run is active.
- `Shared/LiveActivity/LiveActivity.x` (`tick`, `SGActivityPlayerObserver`) samples
  `SGPlayerState()`, Spotify track/position/play state, queue items, and sleep-timer state
  before calling `SGLiveActivityBridge showWithView:...`. Its intent handlers
  (`runAction`, `playQueued`) call Spotify's player for play/pause/next/previous and queue
  selection. `LiveActivityShared.swift` declares those intents. These must read a local
  playback projection and dispatch to the local transport while the run owns audio.
- The Live Activity's settings documentation says it appears in CarPlay on iOS 26
  (`Shared/LiveActivity/LiveActivitySettings.m`, Live Activity explanatory footer);
  this does not establish a CarPlay Now Playing/queue integration. No CarPlay template
  or CarPlay command implementation was found in the tweak. Spotify's native CarPlay
  experience and iOS routing behavior require a device test.
- The redesigned Apple Music-style queue is still a view of Spotify's queue:
  `Redesigned/Player/PlayerQueue.m` (`SGRPlayerQueueController`, `fetchQueue`,
  `showTracks`) draws the current, next, and history rows and sends reorder operations
  back to Spotify. `Shared/Player/DJQueue.x` (`queueEditable`, `sendMove`) uses Spotify's
  private queue snapshot and setter. It must either show the local run's audible position
  while retaining Spotify's real queue or explicitly reconcile its snapshot after handback.
- The redesigned mini-player is Spotify's own now-playing row, extended by
  `Redesigned/NowPlayingBar/NowPlayingBar.x` (`styleNowPlayingBar`,
  `SGRBarNextButton`); its Next action calls `SGPlayer()`. It follows Spotify's track,
  controls, and progress, not the private engine. The same ownership issue applies to
  native Spotify UI. Existing system media metadata and controls must be tested separately
  from the redesigned UI.
- The low-level state pipeline can project a state to Spotify's own platform presentation:
  `Shared/Player/PlayerState.x` (`SGSetPlayerStateLens`, `SGPlayerProjectionChanged`,
  `drainPresentation`). This is not a general replacement for all `SGPlayerState()`
  observers or remote commands; the activity, queue, stats, and timers also consume state
  directly. It is a possible integration point, not proof that a projection alone covers
  all consumers.

### (d) Real queue, item identity, and change detection

- `SPTPlayerState.future` is documented as future occurrences in playback order, starting
  with the next occurrence; `reverse` is chronological past. `SPTPlayerTrack` exposes
  `URI`, `UID`, `provider`, title, and metadata; `SPTPlayerOptions` exposes shuffle,
  repeat-context, and repeat-track (`tweak/Sources/Headers/SPTPlayer.h`).
- `Shared/Player/PlayerState.x` (`SGPlayerUpcomingTracks`, `SGPlayerUpNextIn`) reads
  `state.future`. It skips entries that are not valid track objects or have no title/URI.
  It can provide the next N qualifying songs, but a production eligibility scan should
  reject invalid/non-track entries rather than silently treating a filtered list as the
  original queue.
- The redesigned queue uses the richer Spotify queue snapshot through
  `fetchQueue:on:` (`Redesigned/Player/PlayerQueue.m`, `SGRQueuePlayer`), with `track`,
  `nextTracks`, `prevTracks`, and a queue revision. The reorder code verifies the
  revision/current track and submits the moved Spotify track objects through
  `setQueue:options:loggingParams:` (`Shared/Player/DJQueue.x`, `movePrefix` and
  `physicalEdit`).
- `Shared/Player/PlayerState.x` calls `playerStateDidReport:` for every accepted report,
  but `playerUpNextDidChange:` is based on current and first-up-next URI. The ordinary
  state-change key includes track URI, context URI, paused/playing/loading, and shuffle;
  it does not include the full future ordering or repeat flags (`keyOf`, `publish`).
  A same-first-item reorder can therefore evade that narrow up-next notification. A run
  watcher must compare full ordered occurrence identities (URI + UID, and provider where
  relevant) from a fresh queue snapshot, and detect queue setter/context changes as well
  as track reports.
- Skips are observable as the current occurrence changing; seek, pause/resume, and
  shuffle/repeat have declared player methods and state (`SPTPlayer.h`). Repeat can be
  changed while the other state key remains the same, so inspect it on every report
  (`PlayerState.x`, `keyOf`; `SGPlayerAdvanceRepeat`). Context change is detectable from
  `contextURI`. None of these observations alone proves a race-free cancellation at the
  instant Spotify's queue is mutated.

### (e) Listening history, stats, and Spotify reporting

- Retrine's local Listening Stats recorder clocks only intervals where Spotify state is
  `isPlaying && !isPaused && !isLoading`; it accounts a play on track/playback-instance
  change or termination (`Shared/ListeningStats/ListeningStats.x`,
  `SGPlayRecorder updateState:elapsed:at:` and `finish`). If Local Mix Mode pauses Spotify
  and does not supply a local playback projection to this recorder, locally audible
  seconds will not be counted correctly by Retrine's stats.
- The Spotify player state and transport APIs reviewed here do not document a way to
  submit play progress for audio decoded by a separate engine. No source establishes
  whether Spotify's server-side listening history, play counts, or account state would
  advance while its player is paused. **Unknown; do not claim stats/account parity.**
  This is a release blocker until validated with a test account and a reliable handback
  strategy; a local-only UI projection must not fabricate Spotify server reporting.

### (f) Pixie M4A codec, sample rate, and channels

- Pixie's M4A conversion decodes its Ogg Vorbis input, restricts it to one or two channels,
  and writes genuine M4A with native AAC-LC (`NativeDownloads/src/Export/M4AExport.h`,
  `SAPExportOggToM4A`; `M4AExport.m`, `SAPM4ASettings`, `SAPM4AWrite`). It targets the
  highest supported encoder bitrate up to 320 kbps; the exact bitrate is encoder/rate/
  channel dependent, not guaranteed to be 320 kbps.
- The converter retains the input sample rate when the native AAC encoder advertises
  support for it; otherwise it selects 44,100 Hz and resamples (`M4AExport.m`,
  `SAPM4ASettings`). It preserves channel count (mono or stereo). The code does not
  explicitly assign a named channel-layout tag, so the exact layout metadata and actual
  rate/channel distribution of Pixie exports must be read from real exported assets.
- AutoMix's current index lookup explicitly asks for a `|m4a` entry and verifies a regular,
  nonempty file (`Shared/AutoMix/SGAutoMixPixieExports.m`,
  `SGPixieExportURLForTrackURI`). Current analyzer decode uses `AVAudioFile` on Apple
  (`SGAutoMixAnalysis.m`, `decodeAndAnalyze`); there is no portable M4A decoder in the C
  core. Real export decode compatibility has not been measured here.

### (g) Time-stretch and offline/manual rendering

- `Shared/Player/SGTimePitch.m` creates Apple's `kAudioUnitSubType_NewTimePitch` and
  exposes a synchronous `SGTimePitchRender` that calls `AudioUnitRender`; its current
  implementation is a real-time pull/in-place processing component, limited to two
  channels and slices of at most 4096 frames (`SGTimePitch.h`, `SGTimePitchCreate`,
  `SGTimePitchRender`). The analyzer/planner does not use it.
- The explicit render API makes offline/manual rendering a plausible investigation path,
  but no current code configures an `AVAudioEngine` manual-rendering graph or demonstrates
  this Audio Unit's offline mode, pre-render determinism, latency compensation, or the
  required rate ramps. **Feasibility is unverified.** It needs an Apple-platform harness
  and then listening/measurement on an iPhone; do not treat the current real-time pitch
  tests as proof of offline rendering.
- The current analyzer and planner are plain C and compile without Apple frameworks
  (`RTTrackAnalyzer.c`, `RTMixPlanner.c`; `harness/automix/core-check.sh`). Keep future
  portable DSP and quality-gate math in that core; Apple Accelerate/vDSP optimizations
  would need an `#if __APPLE__` path and a tested plain-C fallback. No such vDSP path is
  used by these two current C files.

## Milestone 1 gate: device evidence still required

This investigation authorizes no claim that Milestone 1 works. If it is implemented, test
the GitHub Actions build for Spotify 9.2.2 with Pixie included, install that build on an
iPhone, and use at least eight exported, indexed, analyzed downloads. Capture debug logs
and timestamps for the first Spotify-to-local and final local-to-Spotify boundaries.
Listen for overlap, silence, or duplicated audio and verify Spotify's final track,
position, and pause/playing state.

At minimum, test the run with a matched-BPM/key pair, a pair 5–8% apart, a very different
BPM pair, an abrupt-ending track, and a spoken-word track. For each, test pause, skip,
previous, seek, queue reorder, shuffle/repeat change, a nonlocal next item, and starting a
different context. Separately test lock-screen and AirPods controls, Now Playing metadata
and progress, the Live Activity and its queue/actions, the redesigned Apple Music-style
queue and mini player, Bluetooth route change, phone call/Siri interruption, backgrounding,
and the sleep timer. Repeat handback checks after every cancellation and injected failure.
Any duplicate/silent audio, lost user pause, wrong Spotify position/track, or stats/account
regression is a gate failure.

## Not verified here

- Step B's probe has not run on an iPhone; no audio-boundary latency or resume result exists.
- Spotify's audio-session configuration and behavior while paused are unknown.
- Remote command, AirPods, CarPlay, Live Activity, lock-screen, queue, and mini-player
  behavior with local playback are unknown.
- Spotify server-side play reporting during local playback is unknown; Retrine's current
  recorder would not count a run while Spotify reports paused.
- Actual Pixie M4A sample rates/channel layouts and AVAudioFile playback compatibility are
  not measured.
- Offline/manual time-stretch and the requested Milestone 2 render/quality gate are not
  implemented or tested.
- This Linux environment cannot build the tweak, run Apple frameworks, or run the iPhone
  checks. See `docs/automix-testing.md` for the validation boundary.
