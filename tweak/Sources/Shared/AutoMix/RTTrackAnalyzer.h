#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RT_ANALYSIS_MAX_DURATION_SECONDS 7200.0
#define RT_ANALYSIS_MAX_PCM_FRAMES 32000000U
#define RT_ANALYSIS_ENERGY_BINS_PER_SECOND 2

typedef enum {
    RTAnalysisOK = 0,
    RTAnalysisInvalidInput,
    RTAnalysisTooLong,
    RTAnalysisOutOfMemory
} RTAnalysisStatus;

typedef struct {
    double durationSeconds;
    double bpm;
    double bpmConfidence;
    double beatGridRegularity;
    double firstBeatSeconds;
    double downbeatSeconds;
    double silenceHeadSeconds;
    double silenceTailSeconds;
    double introEndSeconds;
    double outroStartSeconds;
    double integratedLoudnessLUFS;
    double samplePeakDBFS;
    double chroma[12];
    double keyConfidence;
    uint32_t camelotNumber;
    bool keyIsMinor;
    bool abruptEnding;
    bool likelySpokenWord;
    size_t beatCount;
    double *beatTimes;
    size_t energyCount;
    float *energy;
} RTTrackAnalysis;

// Reads interleaved float PCM. The caller owns `analysis` and releases its arrays with
// RTTrackAnalysisDestroy, including after any non-OK result.
RTAnalysisStatus RTTrackAnalyzerAnalyze(const float *interleaved, size_t frames,
                                        uint32_t sampleRate, uint32_t channels,
                                        RTTrackAnalysis *analysis);
RTAnalysisStatus RTTrackAnalyzerAnalyzeMono(const float *mono, size_t frames,
                                            uint32_t sampleRate, RTTrackAnalysis *analysis);
void RTTrackAnalysisDestroy(RTTrackAnalysis *analysis);

#ifdef __cplusplus
}
#endif
