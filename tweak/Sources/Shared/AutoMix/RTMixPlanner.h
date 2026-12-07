#pragma once

#include "RTTrackAnalyzer.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    RTMixStyleUnavailable = 0,
    RTMixStyleGapless,
    RTMixStyleBeatmatchBassSwap,
    RTMixStyleLowPassSweep,
    RTMixStyleLoopExtend,
    RTMixStyleSmartCrossfade
} RTMixStyle;

typedef enum {
    RTMixStrengthSubtle = 0,
    RTMixStrengthNormal,
    RTMixStrengthBold
} RTMixStrength;

typedef struct {
    RTMixStrength strength;
    double maxIntroSkipSeconds;
    double maxOutroTrimSeconds;
    bool allowLoopExtend;
    bool albumProtection;
    bool sameAlbum;
    bool outgoingLive;
    bool incomingLive;
    bool outgoingAcoustic;
    bool incomingAcoustic;
    bool outgoingSpokenWord;
    bool incomingSpokenWord;
} RTMixSettings;

enum {
    RTMixFallbackNone = 0,
    RTMixFallbackAlbumProtection = 1u << 0,
    RTMixFallbackUnstableGrid = 1u << 1,
    RTMixFallbackTempoLimit = 1u << 2,
    RTMixFallbackKeyClash = 1u << 3,
    RTMixFallbackAbruptEnding = 1u << 4,
    RTMixFallbackLiveOrAcoustic = 1u << 5,
    RTMixFallbackSpokenWord = 1u << 6,
    RTMixFallbackUnknownAnalysis = 1u << 7
};

typedef struct {
    RTMixStyle style;
    uint32_t fallbackReasons;
    double durationSeconds;
    double mixTempoBPM;
    double outgoingRate;
    double incomingRate;
    double maxStretchDeviation;
    double outgoingStartSeconds;
    double incomingStartSeconds;
    double outgoingTrimSeconds;
    double incomingSkipSeconds;
    double keyDistance;
} RTMixPlan;

typedef struct {
    double downbeatMisalignmentMilliseconds;
    double truePeakDBTP;
    double outgoingJoinJump;
    double incomingJoinJump;
    double loudnessDeltaLU;
    double maxStretchDeviation;
    double allowedStretchDeviation;
} RTMixQualityMetrics;

enum {
    RTMixQualityPass = 0,
    RTMixQualityMisaligned = 1u << 0,
    RTMixQualityClipped = 1u << 1,
    RTMixQualityOutgoingDiscontinuity = 1u << 2,
    RTMixQualityIncomingDiscontinuity = 1u << 3,
    RTMixQualityLoudnessJump = 1u << 4,
    RTMixQualityStretchExceeded = 1u << 5
};

RTMixPlan RTMixPlannerChoose(const RTTrackAnalysis *outgoing, const RTTrackAnalysis *incoming,
                             RTMixSettings settings);
RTMixStyle RTMixPlannerSaferStyle(RTMixStyle rejected);
uint32_t RTMixQualityGateMeasure(RTMixQualityMetrics metrics);
const char *RTMixStyleName(RTMixStyle style);

#ifdef __cplusplus
}
#endif
