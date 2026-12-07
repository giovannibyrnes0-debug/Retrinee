#include "RTMixPlanner.h"

#include <math.h>
#include <string.h>

static double clamp(double value, double low, double high) {
    return fmax(low, fmin(high, value));
}

static double maxStretch(RTMixStrength strength) {
    switch (strength) {
        case RTMixStrengthSubtle: return 0.08;
        case RTMixStrengthBold: return 0.12;
        case RTMixStrengthNormal:
        default: return 0.10;
    }
}

static double energyAt(const RTTrackAnalysis *analysis, size_t index) {
    if (!analysis || !analysis->energy || !analysis->energyCount) return 0.0;
    if (index >= analysis->energyCount) index = analysis->energyCount - 1;
    return analysis->energy[index];
}

static double keyDistance(uint32_t a, uint32_t b) {
    if (!a || !b || a > 12 || b > 12) return -1.0;
    unsigned direct = a > b ? a - b : b - a;
    return (double)(direct < 12 - direct ? direct : 12 - direct);
}

static bool stable(const RTTrackAnalysis *analysis) {
    return analysis && analysis->bpm > 0.0 && analysis->bpmConfidence >= 0.6 &&
           analysis->beatGridRegularity >= 0.6;
}

static double transitionDuration(const RTTrackAnalysis *outgoing, const RTTrackAnalysis *incoming,
                                 bool shortFade) {
    if (shortFade) return 3.0;
    double outEnergy = energyAt(outgoing, outgoing->energyCount ? outgoing->energyCount - 1 : 0);
    double inEnergy = energyAt(incoming, 0);
    double loudnessFactor = clamp(1.0 - fabs(outEnergy - inEnergy) * 0.35, 0.65, 1.0);
    return clamp(12.0 * loudnessFactor, 6.0, 12.0);
}

static double phraseStart(const RTTrackAnalysis *analysis, double beforeSeconds) {
    if (!analysis || analysis->bpm <= 0.0 || analysis->durationSeconds <= 0.0) return 0.0;
    double beat = 60.0 / analysis->bpm;
    double downbeat = analysis->downbeatSeconds >= 0.0 ? analysis->downbeatSeconds : analysis->firstBeatSeconds;
    const unsigned phraseBars[] = {32, 16, 8};
    for (size_t option = 0; option < sizeof(phraseBars) / sizeof(phraseBars[0]); ++option) {
        double phrase = beat * 4.0 * phraseBars[option];
        if (phrase <= 0.0 || beforeSeconds < downbeat) continue;
        double index = floor((beforeSeconds - downbeat) / phrase);
        if (index >= 0.0) return downbeat + index * phrase;
    }
    return downbeat;
}

static RTMixPlan unavailable(uint32_t reason) {
    RTMixPlan plan = {0};
    plan.style = RTMixStyleUnavailable;
    plan.fallbackReasons = reason;
    return plan;
}

RTMixPlan RTMixPlannerChoose(const RTTrackAnalysis *outgoing, const RTTrackAnalysis *incoming,
                             RTMixSettings settings) {
    if (!outgoing || !incoming || outgoing->durationSeconds <= 0.0 || incoming->durationSeconds <= 0.0)
        return unavailable(RTMixFallbackUnknownAnalysis);
    RTMixPlan plan = {0};
    plan.maxStretchDeviation = maxStretch(settings.strength);

    if (settings.albumProtection && settings.sameAlbum) {
        plan.style = RTMixStyleGapless;
        plan.fallbackReasons = RTMixFallbackAlbumProtection;
        return plan;
    }

    bool outgoingStable = stable(outgoing), incomingStable = stable(incoming);
    if (!outgoingStable || !incomingStable) plan.fallbackReasons |= RTMixFallbackUnstableGrid;
    if (settings.outgoingLive || settings.incomingLive || settings.outgoingAcoustic || settings.incomingAcoustic)
        plan.fallbackReasons |= RTMixFallbackLiveOrAcoustic;
    if (settings.outgoingSpokenWord || settings.incomingSpokenWord ||
        outgoing->likelySpokenWord || incoming->likelySpokenWord)
        plan.fallbackReasons |= RTMixFallbackSpokenWord;
    if (outgoing->abruptEnding) plan.fallbackReasons |= RTMixFallbackAbruptEnding;

    double rawOutBPM = outgoing->bpm, rawInBPM = incoming->bpm;
    if (rawOutBPM > 0.0 && rawInBPM > 0.0) {
        double outBPM = rawOutBPM, inBPM = rawInBPM;
        while (outBPM < 80.0) outBPM *= 2.0;
        while (inBPM < 80.0) inBPM *= 2.0;
        while (outBPM > 160.0) outBPM *= 0.5;
        while (inBPM > 160.0) inBPM *= 0.5;
        double ratio = fmax(outBPM, inBPM) / fmin(outBPM, inBPM);
        double deviation = sqrt(ratio) - 1.0;
        if (deviation > plan.maxStretchDeviation) {
            plan.fallbackReasons |= RTMixFallbackTempoLimit;
        } else {
            plan.mixTempoBPM = sqrt(outBPM * inBPM);
            plan.outgoingRate = plan.mixTempoBPM / outBPM;
            plan.incomingRate = plan.mixTempoBPM / inBPM;
        }
    } else {
        plan.fallbackReasons |= RTMixFallbackUnknownAnalysis;
    }

    plan.keyDistance = keyDistance(outgoing->camelotNumber, incoming->camelotNumber);
    double outEnergy = energyAt(outgoing, outgoing->energyCount ? outgoing->energyCount - 1 : 0);
    double inEnergy = energyAt(incoming, 0);
    bool highEnergyMismatch = fabs(outEnergy - inEnergy) >= 0.45;
    if (plan.keyDistance > 2.0 && highEnergyMismatch) plan.fallbackReasons |= RTMixFallbackKeyClash;

    bool severeFallback = (plan.fallbackReasons & (RTMixFallbackUnstableGrid | RTMixFallbackLiveOrAcoustic |
                           RTMixFallbackSpokenWord | RTMixFallbackAbruptEnding | RTMixFallbackTempoLimit |
                           RTMixFallbackKeyClash | RTMixFallbackUnknownAnalysis)) != 0;
    if (severeFallback) {
        plan.style = RTMixStyleSmartCrossfade;
        plan.durationSeconds = transitionDuration(outgoing, incoming, true);
        return plan;
    }

    double introLimit = clamp(settings.maxIntroSkipSeconds, 0.0, 20.0);
    double outroLimit = clamp(settings.maxOutroTrimSeconds, 0.0, 30.0);
    double introCue = incoming->introEndSeconds > 0.0 ? incoming->introEndSeconds : incoming->silenceHeadSeconds;
    if (introCue < 2.0 && incoming->beatCount && incoming->beatTimes) {
        for (size_t i = 0; i < incoming->beatCount; ++i) {
            if (incoming->beatTimes[i] >= incoming->silenceHeadSeconds) {
                introCue = incoming->beatTimes[i];
                break;
            }
        }
    }
    plan.incomingSkipSeconds = clamp(introCue, 0.0, introLimit);
    plan.outgoingTrimSeconds = clamp(outgoing->silenceTailSeconds, 0.0, outroLimit);

    plan.durationSeconds = transitionDuration(outgoing, incoming, false);
    double availableStart = fmax(0.0, outgoing->durationSeconds - plan.durationSeconds - plan.outgoingTrimSeconds);
    plan.outgoingStartSeconds = phraseStart(outgoing, availableStart);
    plan.incomingStartSeconds = plan.incomingSkipSeconds;

    if (settings.allowLoopExtend && !outgoing->abruptEnding && outgoing->energyCount > 0 &&
        outEnergy >= 0.65 && outgoing->silenceTailSeconds < 0.25) {
        plan.style = RTMixStyleLoopExtend;
    } else if (outEnergy - inEnergy >= 0.45) {
        plan.style = RTMixStyleLowPassSweep;
    } else {
        plan.style = RTMixStyleBeatmatchBassSwap;
    }
    return plan;
}

RTMixStyle RTMixPlannerSaferStyle(RTMixStyle rejected) {
    switch (rejected) {
        case RTMixStyleBeatmatchBassSwap: return RTMixStyleLowPassSweep;
        case RTMixStyleLoopExtend: return RTMixStyleSmartCrossfade;
        case RTMixStyleLowPassSweep: return RTMixStyleSmartCrossfade;
        case RTMixStyleSmartCrossfade: return RTMixStyleGapless;
        case RTMixStyleUnavailable:
        case RTMixStyleGapless:
        default: return RTMixStyleGapless;
    }
}

uint32_t RTMixQualityGateMeasure(RTMixQualityMetrics metrics) {
    uint32_t failures = RTMixQualityPass;
    if (!isfinite(metrics.downbeatMisalignmentMilliseconds) ||
        fabs(metrics.downbeatMisalignmentMilliseconds) >= 10.0) failures |= RTMixQualityMisaligned;
    if (!isfinite(metrics.truePeakDBTP) || metrics.truePeakDBTP >= -1.0) failures |= RTMixQualityClipped;
    if (!isfinite(metrics.outgoingJoinJump) || fabs(metrics.outgoingJoinJump) >= 0.02)
        failures |= RTMixQualityOutgoingDiscontinuity;
    if (!isfinite(metrics.incomingJoinJump) || fabs(metrics.incomingJoinJump) >= 0.02)
        failures |= RTMixQualityIncomingDiscontinuity;
    if (!isfinite(metrics.loudnessDeltaLU) || fabs(metrics.loudnessDeltaLU) >= 1.5)
        failures |= RTMixQualityLoudnessJump;
    if (!isfinite(metrics.maxStretchDeviation) || !isfinite(metrics.allowedStretchDeviation) ||
        metrics.maxStretchDeviation > metrics.allowedStretchDeviation)
        failures |= RTMixQualityStretchExceeded;
    return failures;
}

const char *RTMixStyleName(RTMixStyle style) {
    switch (style) {
        case RTMixStyleGapless: return "gapless";
        case RTMixStyleBeatmatchBassSwap: return "beatmatch+bass-swap";
        case RTMixStyleLowPassSweep: return "low-pass-sweep";
        case RTMixStyleLoopExtend: return "loop-extend";
        case RTMixStyleSmartCrossfade: return "smart-crossfade";
        case RTMixStyleUnavailable:
        default: return "unavailable";
    }
}
