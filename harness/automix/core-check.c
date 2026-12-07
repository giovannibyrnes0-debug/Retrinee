#include "RTMixPlanner.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static unsigned failures;

static void check(bool passed, const char *name) {
    if (!passed) {
        fprintf(stderr, "FAIL %s\n", name);
        ++failures;
    } else {
        printf("ok   %s\n", name);
    }
}

static float *clickTrack(uint32_t sampleRate, double bpm, double seconds, float amplitude) {
    size_t frames = (size_t)llround(sampleRate * seconds);
    float *samples = calloc(frames, sizeof(*samples));
    if (!samples) return NULL;
    double period = sampleRate * 60.0 / bpm;
    for (size_t beat = 0;; ++beat) {
        size_t start = (size_t)llround((double)beat * period);
        if (start >= frames) break;
        size_t length = sampleRate / 100;
        for (size_t i = 0; i < length && start + i < frames; ++i)
            samples[start + i] = amplitude * (float)exp(-(double)i / (sampleRate * 0.0015));
    }
    return samples;
}

static float *tone(uint32_t sampleRate, double frequency, double seconds, float amplitude) {
    size_t frames = (size_t)llround(sampleRate * seconds);
    float *samples = calloc(frames, sizeof(*samples));
    if (!samples) return NULL;
    for (size_t i = 0; i < frames; ++i)
        samples[i] = amplitude * (float)sin(2.0 * M_PI * frequency * i / sampleRate);
    return samples;
}

static void analyzeTempo(double bpm, double expected) {
    const uint32_t rate = 12000;
    float *samples = clickTrack(rate, bpm, 20.0, 0.8f);
    RTTrackAnalysis analysis = {0};
    RTAnalysisStatus status = RTTrackAnalyzerAnalyze(samples, rate * 20U, rate, 1, &analysis);
    char name[96];
    snprintf(name, sizeof(name), "analyze tempo %.0f -> %.0f", bpm, expected);
    if (status == RTAnalysisOK && fabs(analysis.bpm - expected) >= 1.2)
        fprintf(stderr, "  observed %.3f BPM, confidence %.3f, regularity %.3f\n",
                analysis.bpm, analysis.bpmConfidence, analysis.beatGridRegularity);
    check(status == RTAnalysisOK && fabs(analysis.bpm - expected) < 1.2, name);
    snprintf(name, sizeof(name), "tempo confidence %.0f", bpm);
    check(status == RTAnalysisOK && analysis.bpmConfidence >= 0.6 && analysis.beatCount > 10, name);
    if (status == RTAnalysisOK && analysis.beatCount > 2) {
        double period = 60.0 / bpm;
        double phaseError = 0.0;
        size_t count = analysis.beatCount < 20 ? analysis.beatCount : 20;
        for (size_t i = 0; i < count; ++i) {
            double expectedTime = i * period;
            phaseError = fmax(phaseError, fabs(analysis.beatTimes[i] - expectedTime));
        }
        snprintf(name, sizeof(name), "beat grid stable %.0f", bpm);
        if (phaseError >= 0.010) fprintf(stderr, "  grid error %.6f s, first %.6f\n", phaseError, analysis.firstBeatSeconds);
        check(phaseError < 0.010, name);
    }
    RTTrackAnalysisDestroy(&analysis);
    free(samples);
}

static void testLoudness(void) {
    const uint32_t rate = 48000;
    float *quiet = tone(rate, 440.0, 5.0, 0.2f);
    float *loud = tone(rate, 440.0, 5.0, 0.4f);
    RTTrackAnalysis a = {0}, b = {0};
    RTAnalysisStatus sa = RTTrackAnalyzerAnalyze(quiet, rate * 5U, rate, 1, &a);
    RTAnalysisStatus sb = RTTrackAnalyzerAnalyze(loud, rate * 5U, rate, 1, &b);
    double difference = b.integratedLoudnessLUFS - a.integratedLoudnessLUFS;
    check(sa == RTAnalysisOK && sb == RTAnalysisOK && fabs(difference - 6.0206) < 0.25,
          "K-weighted loudness tracks a 6 dB gain change");
    check(a.samplePeakDBFS < 0.0 && b.samplePeakDBFS < 0.0, "sample peaks remain below full scale");
    RTTrackAnalysisDestroy(&a);
    RTTrackAnalysisDestroy(&b);
    free(quiet);
    free(loud);
}

static void testMonoInput(void) {
    const uint32_t rate = 12000;
    float *samples = clickTrack(rate, 124.0, 12.0, 0.6f);
    RTTrackAnalysis analysis = {0};
    RTAnalysisStatus status = RTTrackAnalyzerAnalyzeMono(samples, rate * 12U, rate, &analysis);
    check(status == RTAnalysisOK && fabs(analysis.bpm - 124.0) < 1.2 && analysis.beatCount > 10,
          "pre-downmixed mono PCM uses the same analysis path");
    RTTrackAnalysisDestroy(&analysis);
    free(samples);
}

static void testKey(void) {
    const uint32_t rate = 12000;
    size_t frames = rate * 8U;
    float *samples = calloc(frames, sizeof(*samples));
    const double notes[] = {261.625565, 329.627557, 391.995436};
    for (size_t i = 0; i < frames; ++i) {
        double value = 0.0;
        for (size_t note = 0; note < 3; ++note)
            value += sin(2.0 * M_PI * notes[note] * i / rate) / 3.0;
        samples[i] = (float)value;
    }
    RTTrackAnalysis analysis = {0};
    RTAnalysisStatus status = RTTrackAnalyzerAnalyze(samples, frames, rate, 1, &analysis);
    check(status == RTAnalysisOK && analysis.camelotNumber == 8 && !analysis.keyIsMinor,
          "C major chord maps to 8B");
    RTTrackAnalysisDestroy(&analysis);
    free(samples);
}

static RTTrackAnalysis fixture(double bpm, double energy, uint32_t key) {
    RTTrackAnalysis value = {0};
    value.durationSeconds = 240.0;
    value.bpm = bpm;
    value.bpmConfidence = 0.95;
    value.beatGridRegularity = 0.95;
    value.firstBeatSeconds = 0.0;
    value.downbeatSeconds = 0.0;
    value.introEndSeconds = 4.0;
    value.silenceHeadSeconds = 4.0;
    value.silenceTailSeconds = 0.0;
    value.energyCount = 2;
    value.energy = calloc(2, sizeof(*value.energy));
    value.energy[0] = (float)energy;
    value.energy[1] = (float)energy;
    value.camelotNumber = key;
    value.beatCount = 1;
    value.beatTimes = calloc(1, sizeof(*value.beatTimes));
    return value;
}

static void testPlanner(void) {
    RTTrackAnalysis out = fixture(120.0, 0.8, 8);
    RTTrackAnalysis in = fixture(124.0, 0.8, 9);
    RTMixSettings settings = {.strength = RTMixStrengthNormal, .maxIntroSkipSeconds = 20,
                              .maxOutroTrimSeconds = 30, .allowLoopExtend = false};
    RTMixPlan plan = RTMixPlannerChoose(&out, &in, settings);
    check(plan.style == RTMixStyleBeatmatchBassSwap && plan.incomingSkipSeconds <= 20.0 &&
          plan.outgoingTrimSeconds <= 30.0 && plan.outgoingRate > 0.9 && plan.incomingRate > 0.9,
          "stable nearby pair selects beatmatch and bounded cues");

    settings.sameAlbum = true;
    settings.albumProtection = true;
    plan = RTMixPlannerChoose(&out, &in, settings);
    check(plan.style == RTMixStyleGapless && (plan.fallbackReasons & RTMixFallbackAlbumProtection),
          "album protection selects gapless");
    settings.sameAlbum = false;
    settings.albumProtection = false;

    RTTrackAnalysis unstable = fixture(120.0, 0.8, 8);
    unstable.bpmConfidence = 0.59;
    plan = RTMixPlannerChoose(&unstable, &in, settings);
    check(plan.style == RTMixStyleSmartCrossfade && (plan.fallbackReasons & RTMixFallbackUnstableGrid),
          "low bpm confidence selects short crossfade");
    RTTrackAnalysisDestroy(&unstable);

    RTTrackAnalysis far = fixture(150.0, 0.8, 8);
    plan = RTMixPlannerChoose(&out, &far, settings);
    check(plan.style == RTMixStyleSmartCrossfade && (plan.fallbackReasons & RTMixFallbackTempoLimit),
          "stretch over strength limit selects short crossfade");
    RTTrackAnalysisDestroy(&far);

    RTTrackAnalysis clash = fixture(120.0, 0.1, 2);
    in.energy[0] = in.energy[1] = 0.9f;
    plan = RTMixPlannerChoose(&out, &clash, settings);
    check(plan.style == RTMixStyleSmartCrossfade && (plan.fallbackReasons & RTMixFallbackKeyClash),
          "distant key with energy mismatch selects short crossfade");
    RTTrackAnalysisDestroy(&clash);
    in.energy[0] = in.energy[1] = 0.8f;

    RTTrackAnalysis abrupt = fixture(120.0, 0.8, 8);
    abrupt.abruptEnding = true;
    plan = RTMixPlannerChoose(&abrupt, &in, settings);
    check(plan.style == RTMixStyleSmartCrossfade && (plan.fallbackReasons & RTMixFallbackAbruptEnding),
          "abrupt ending selects short crossfade");
    RTTrackAnalysisDestroy(&abrupt);

    settings.outgoingLive = true;
    plan = RTMixPlannerChoose(&out, &in, settings);
    check(plan.style == RTMixStyleSmartCrossfade && (plan.fallbackReasons & RTMixFallbackLiveOrAcoustic),
          "live recording selects short crossfade");
    settings.outgoingLive = false;
    settings.incomingSpokenWord = true;
    plan = RTMixPlannerChoose(&out, &in, settings);
    check(plan.style == RTMixStyleSmartCrossfade && (plan.fallbackReasons & RTMixFallbackSpokenWord),
          "spoken word selects short crossfade");
    settings.incomingSpokenWord = false;

    out.energy[1] = 0.9f;
    in.energy[0] = 0.2f;
    plan = RTMixPlannerChoose(&out, &in, settings);
    check(plan.style == RTMixStyleLowPassSweep, "outgoing energy drop selects low-pass sweep");
    settings.allowLoopExtend = true;
    out.silenceTailSeconds = 0.0;
    plan = RTMixPlannerChoose(&out, &in, settings);
    check(plan.style == RTMixStyleLoopExtend, "eligible energetic tail selects loop-extend");

    check(RTMixPlannerSaferStyle(RTMixStyleBeatmatchBassSwap) == RTMixStyleLowPassSweep &&
          RTMixPlannerSaferStyle(RTMixStyleLowPassSweep) == RTMixStyleSmartCrossfade &&
          RTMixPlannerSaferStyle(RTMixStyleLoopExtend) == RTMixStyleSmartCrossfade &&
          RTMixPlannerSaferStyle(RTMixStyleSmartCrossfade) == RTMixStyleGapless,
          "style fallback chain monotonically becomes safer");

    RTMixQualityMetrics metrics = {.downbeatMisalignmentMilliseconds = 9.9, .truePeakDBTP = -1.1,
        .outgoingJoinJump = 0.01, .incomingJoinJump = -0.01, .loudnessDeltaLU = 1.4,
        .maxStretchDeviation = 0.08, .allowedStretchDeviation = 0.08};
    check(RTMixQualityGateMeasure(metrics) == RTMixQualityPass, "quality gate accepts within thresholds");
    metrics.downbeatMisalignmentMilliseconds = 10.0;
    check(RTMixQualityGateMeasure(metrics) & RTMixQualityMisaligned, "quality gate rejects 10 ms misalignment");
    metrics.downbeatMisalignmentMilliseconds = 0.0;
    metrics.truePeakDBTP = -0.99;
    check(RTMixQualityGateMeasure(metrics) & RTMixQualityClipped, "quality gate rejects peak at or above -1 dBTP");
    metrics.truePeakDBTP = -1.1;
    metrics.outgoingJoinJump = 0.02;
    check(RTMixQualityGateMeasure(metrics) & RTMixQualityOutgoingDiscontinuity,
          "quality gate rejects outgoing join discontinuity");
    metrics.outgoingJoinJump = 0.0;
    metrics.incomingJoinJump = 0.02;
    check(RTMixQualityGateMeasure(metrics) & RTMixQualityIncomingDiscontinuity,
          "quality gate rejects incoming join discontinuity");
    metrics.incomingJoinJump = 0.0;
    metrics.loudnessDeltaLU = 1.5;
    check(RTMixQualityGateMeasure(metrics) & RTMixQualityLoudnessJump, "quality gate rejects loudness jump");
    metrics.loudnessDeltaLU = 0.0;
    metrics.maxStretchDeviation = 0.081;
    check(RTMixQualityGateMeasure(metrics) & RTMixQualityStretchExceeded, "quality gate rejects excess stretch");

    RTTrackAnalysisDestroy(&out);
    RTTrackAnalysisDestroy(&in);
}

int main(void) {
    const double tempos[] = {100, 120, 124, 128};
    for (size_t i = 0; i < sizeof(tempos) / sizeof(tempos[0]); ++i) {
        analyzeTempo(tempos[i], tempos[i]);
        analyzeTempo(tempos[i] / 2.0, tempos[i]);
        analyzeTempo(tempos[i] * 2.0, tempos[i]);
    }
    testLoudness();
    testMonoInput();
    testKey();
    testPlanner();
    printf(failures ? "%u failure(s)\n" : "all passed\n", failures);
    return failures != 0;
}
