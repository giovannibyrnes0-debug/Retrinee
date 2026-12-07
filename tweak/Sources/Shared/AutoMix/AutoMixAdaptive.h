// The Adaptive style's fallback blend length (AutoMix.x applies it, once per song pair). An exact analyzed plan
// may replace it only when its duration is valid and the transition facts have a known-time Crossfade.
//
// Apple Music's AutoMix looks at the music, not a timer. Spotify's player core cannot be asked to time-stretch or
// re-key a song, so what is done here is the part that can be: the crossfade length is chosen per transition,
// from the outgoing song's tempo, in whole bars, and shortened or dropped to a quick fade when the two songs'
// tempos cannot be lined up. Plain C, no frameworks, so harness/automix/adaptive-check.c builds it on any machine.
//
// Tempos are BPM, durations milliseconds, 0 for unknown. The result is whole seconds, 2 to 12 s (Spotify's slider
// runs 1 to 12 s and stores milliseconds).
#pragma once
#include <math.h>

enum {
    SGAdaptiveShortestMs = 2000,
    SGAdaptiveLongestMs = 12000,
    SGAdaptiveQuickFadeMs = 3000,   // tempos too far apart to blend on the beat
    SGAdaptiveUnknownMs = 6000,     // nothing known about either song
};

// A tempo as it is felt: 70 and 140 BPM are the same groove, so both fold into 80...160.
static inline double SGAdaptiveFoldTempo(double bpm) {
    if (!(bpm > 0) || !isfinite(bpm)) return 0;
    while (bpm < 80) bpm *= 2;
    while (bpm > 160) bpm /= 2;
    return bpm;
}

static inline long SGAdaptiveClampWholeSeconds(double milliseconds) {
    long seconds = lround(milliseconds / 1000.0);
    long ms = seconds * 1000;
    if (ms < SGAdaptiveShortestMs) ms = SGAdaptiveShortestMs;
    if (ms > SGAdaptiveLongestMs) ms = SGAdaptiveLongestMs;
    return ms;
}

// A planned, analyzed transition can replace the metadata heuristic only when its duration is usable.
// Zero tells the caller to keep the existing adaptive fallback.
static inline long SGAdaptivePlanBlendMilliseconds(double seconds) {
    if (!isfinite(seconds) || seconds <= 0 || seconds > SGAdaptiveLongestMs / 1000.0) return 0;
    return SGAdaptiveClampWholeSeconds(seconds * 1000.0);
}

static inline long SGAdaptiveBlendMilliseconds(double outTempo, double inTempo, double outDurationMs, double inDurationMs) {
    double milliseconds;
    double out = SGAdaptiveFoldTempo(outTempo), in = SGAdaptiveFoldTempo(inTempo);
    if (out > 0) {
        double bars = 4;   // four bars of the outgoing song's felt tempo
        if (in > 0) {
            double ratio = out > in ? out / in : in / out;
            if (ratio > 1.25) return SGAdaptiveQuickFadeMs;   // cannot be lined up: a short plain fade
            if (ratio > 1.10) bars = 2;                        // close, not equal: blend less of it
        }
        milliseconds = bars * 4 * 60000.0 / out;
    } else {
        // No tempo: a fraction of the shorter song, so a two-minute track is not half blended away.
        double shortest = outDurationMs > 0 && inDurationMs > 0 ? fmin(outDurationMs, inDurationMs)
                        : (outDurationMs > 0 ? outDurationMs : inDurationMs);
        milliseconds = shortest > 0 ? fmax(3000, fmin(8000, shortest * 0.04)) : SGAdaptiveUnknownMs;
    }
    // Never more than 15% of the shorter song when its length is known.
    double shortest = outDurationMs > 0 && inDurationMs > 0 ? fmin(outDurationMs, inDurationMs) : 0;
    if (shortest > 0) milliseconds = fmin(milliseconds, shortest * 0.15);
    return SGAdaptiveClampWholeSeconds(milliseconds);
}
