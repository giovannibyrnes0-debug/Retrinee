#include "RTTrackAnalyzer.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

enum {
    RTFrameMilliseconds = 5,
    RTFFTSize = 4096,
    RTMaxChannels = 8,
};

typedef struct {
    double b0, b1, b2, a1, a2;
    double x1, x2, y1, y2;
} RTBiquad;

typedef struct {
    double real, imag;
} RTComplex;

static double clamp(double value, double low, double high) {
    return fmax(low, fmin(high, value));
}

static double biquadProcess(RTBiquad *filter, double input) {
    double output = filter->b0 * input + filter->b1 * filter->x1 + filter->b2 * filter->x2
                  - filter->a1 * filter->y1 - filter->a2 * filter->y2;
    filter->x2 = filter->x1;
    filter->x1 = input;
    filter->y2 = filter->y1;
    filter->y1 = output;
    return output;
}

static RTBiquad highPass(double sampleRate, double frequency, double q) {
    double omega = 2.0 * M_PI * frequency / sampleRate;
    double cosine = cos(omega), alpha = sin(omega) / (2.0 * q);
    double a0 = 1.0 + alpha;
    RTBiquad result = {
        .b0 = ((1.0 + cosine) * 0.5) / a0,
        .b1 = -(1.0 + cosine) / a0,
        .b2 = ((1.0 + cosine) * 0.5) / a0,
        .a1 = (-2.0 * cosine) / a0,
        .a2 = (1.0 - alpha) / a0,
    };
    return result;
}

static RTBiquad highShelf(double sampleRate, double frequency, double gainDB, double q) {
    double amplitude = pow(10.0, gainDB / 40.0);
    double omega = 2.0 * M_PI * frequency / sampleRate;
    double cosine = cos(omega), sine = sin(omega);
    double alpha = sine / (2.0 * q), root = 2.0 * sqrt(amplitude) * alpha;
    double a0 = (amplitude + 1.0) - (amplitude - 1.0) * cosine + root;
    RTBiquad result = {
        .b0 = (amplitude * ((amplitude + 1.0) + (amplitude - 1.0) * cosine + root)) / a0,
        .b1 = (-2.0 * amplitude * ((amplitude - 1.0) + (amplitude + 1.0) * cosine)) / a0,
        .b2 = (amplitude * ((amplitude + 1.0) + (amplitude - 1.0) * cosine - root)) / a0,
        .a1 = (2.0 * ((amplitude - 1.0) - (amplitude + 1.0) * cosine)) / a0,
        .a2 = ((amplitude + 1.0) - (amplitude - 1.0) * cosine - root) / a0,
    };
    return result;
}

static double foldedTempo(double bpm) {
    while (bpm < 80.0) bpm *= 2.0;
    while (bpm > 160.0) bpm *= 0.5;
    return bpm;
}

static double envelopeAt(const float *envelope, size_t count, double position) {
    if (position <= 0.0) return envelope[0];
    if (position >= (double)(count - 1)) return envelope[count - 1];
    size_t left = (size_t)position;
    double fraction = position - (double)left;
    return envelope[left] * (1.0 - fraction) + envelope[left + 1] * fraction;
}

static double correlationAt(const float *envelope, size_t count, size_t lag) {
    double cross = 0.0, leftPower = 0.0, rightPower = 0.0;
    for (size_t i = lag; i < count; ++i) {
        double a = envelope[i], b = envelope[i - lag];
        cross += a * b;
        leftPower += a * a;
        rightPower += b * b;
    }
    double denominator = sqrt(leftPower * rightPower);
    return denominator > 0.0 ? cross / denominator : 0.0;
}

static int compareDouble(const void *left, const void *right) {
    double a = *(const double *)left, b = *(const double *)right;
    return (a > b) - (a < b);
}

static double onsetPeriod(const float *envelope, size_t count, double *confidence) {
    double maximum = 0.0;
    for (size_t i = 0; i < count; ++i) maximum = fmax(maximum, envelope[i]);
    if (maximum <= 0.0) return 0.0;
    size_t *peaks = malloc(count * sizeof(*peaks));
    double *intervals = count > 1 ? malloc((count - 1) * sizeof(*intervals)) : NULL;
    if (!peaks || (count > 1 && !intervals)) {
        free(peaks);
        free(intervals);
        return 0.0;
    }

    size_t peakCount = 0;
    double threshold = maximum * 0.15;
    for (size_t i = 1; i + 1 < count; ++i) {
        if (envelope[i] < threshold || envelope[i] < envelope[i - 1] || envelope[i] < envelope[i + 1])
            continue;
        if (peakCount && i - peaks[peakCount - 1] < 6) {
            if (envelope[i] > envelope[peaks[peakCount - 1]]) peaks[peakCount - 1] = i;
            continue;
        }
        peaks[peakCount++] = i;
    }
    if (peakCount < 4) {
        free(peaks);
        free(intervals);
        return 0.0;
    }
    for (size_t i = 1; i < peakCount; ++i) intervals[i - 1] = (double)(peaks[i] - peaks[i - 1]);
    size_t intervalCount = peakCount - 1;
    qsort(intervals, intervalCount, sizeof(*intervals), compareDouble);
    double median = intervals[intervalCount / 2];
    for (size_t i = 0; i < intervalCount; ++i) intervals[i] = fabs(intervals[i] - median);
    qsort(intervals, intervalCount, sizeof(*intervals), compareDouble);
    double mad = intervals[intervalCount / 2];

    double bestPeriod = 0.0, bestScore = -1.0;
    const double multipliers[] = {0.5, 1.0, 2.0};
    for (size_t i = 0; i < sizeof(multipliers) / sizeof(multipliers[0]); ++i) {
        double candidate = median * multipliers[i];
        double bpm = 1.0 / (candidate * RTFrameMilliseconds / 60000.0);
        if (bpm < 40.0 || bpm > 260.0) continue;
        double score = correlationAt(envelope, count, (size_t)lround(candidate));
        if (score > bestScore + 0.002) {
            bestScore = score;
            bestPeriod = candidate;
        }
    }
    free(peaks);
    free(intervals);
    if (bestPeriod <= 0.0) return 0.0;
    double regularity = clamp(1.0 - mad / fmax(median * 0.12, 1.0), 0.0, 1.0);
    *confidence = clamp(bestScore * regularity, 0.0, 1.0);
    return bestPeriod * RTFrameMilliseconds / 1000.0;
}

static double estimatePeriod(const float *envelope, size_t count, double *confidence) {
    double eventConfidence = 0.0;
    double eventPeriod = onsetPeriod(envelope, count, &eventConfidence);
    if (eventPeriod > 0.0) {
        *confidence = eventConfidence;
        return eventPeriod;
    }

    const double frameSeconds = (double)RTFrameMilliseconds / 1000.0;
    size_t minLag = (size_t)ceil(60.0 / (260.0 * frameSeconds));
    size_t maxLag = (size_t)floor(60.0 / (40.0 * frameSeconds));
    if (maxLag >= count) maxLag = count > 1 ? count - 1 : 0;
    if (minLag < 2) minLag = 2;
    if (maxLag <= minLag) {
        *confidence = 0.0;
        return 0.0;
    }

    size_t bestLag = 0;
    double best = 0.0, sum = 0.0, squareSum = 0.0;
    size_t tested = 0;
    for (size_t lag = minLag; lag <= maxLag; ++lag) {
        double score = correlationAt(envelope, count, lag);
        sum += score;
        squareSum += score * score;
        ++tested;
        if (score > best) {
            best = score;
            bestLag = lag;
        }
    }
    if (!bestLag || best <= 0.0) {
        *confidence = 0.0;
        return 0.0;
    }

    double left = correlationAt(envelope, count, bestLag - 1);
    double right = correlationAt(envelope, count, bestLag + 1);
    double divisor = left - 2.0 * best + right;
    double offset = fabs(divisor) > 1e-12 ? clamp(0.5 * (left - right) / divisor, -0.5, 0.5) : 0.0;
    double mean = sum / (double)tested;
    double variance = fmax(0.0, squareSum / (double)tested - mean * mean);
    double contrast = (best - mean) / fmax(best, 1e-9);
    double significance = (best - mean) / fmax(3.0 * sqrt(variance), 1e-9);
    *confidence = clamp(contrast * fmin(1.0, significance), 0.0, 1.0);
    return ((double)bestLag + offset) * frameSeconds;
}

static double estimatePhase(const float *envelope, size_t count, double periodFrames) {
    double bestPhase = 0.0, bestScore = -1.0;
    double step = 0.2;
    for (double phase = 0.0; phase < periodFrames; phase += step) {
        double score = 0.0;
        for (double beat = phase; beat < (double)count; beat += periodFrames)
            score += envelopeAt(envelope, count, beat);
        if (score > bestScore) {
            bestScore = score;
            bestPhase = phase;
        }
    }
    return bestPhase;
}

static double firstOnsetPhase(const float *envelope, size_t count) {
    double maximum = 0.0;
    for (size_t i = 0; i < count; ++i) maximum = fmax(maximum, envelope[i]);
    if (maximum <= 0.0) return -1.0;
    double threshold = maximum * 0.05;
    for (size_t i = 0; i < count; ++i)
        if (envelope[i] >= threshold) return (double)i;
    return -1.0;
}

static void refineGrid(const float *envelope, size_t count, double *periodFrames, double *phaseFrames) {
    for (unsigned pass = 0; pass < 2; ++pass) {
        double sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
        size_t used = 0;
        double phase = *phaseFrames;
        double period = *periodFrames;
        for (size_t beat = 0; phase + (double)beat * period < (double)count; ++beat) {
            double expected = phase + (double)beat * period;
            long center = lround(expected);
            long radius = 4;
            long bestFrame = center;
            double bestScore = -1.0;
            for (long frame = center - radius; frame <= center + radius; ++frame) {
                if (frame < 0 || (size_t)frame >= count) continue;
                if (envelope[frame] > bestScore) {
                    bestScore = envelope[frame];
                    bestFrame = frame;
                }
            }
            if (bestScore <= 0.03) continue;
            double x = (double)beat, y = (double)bestFrame;
            sx += x; sy += y; sxx += x * x; sxy += x * y;
            ++used;
        }
        double denominator = (double)used * sxx - sx * sx;
        if (used < 3 || fabs(denominator) < 1e-9) break;
        double refinedPeriod = ((double)used * sxy - sx * sy) / denominator;
        if (refinedPeriod > 1.0) {
        *periodFrames = refinedPeriod;
        *phaseFrames = (sy - refinedPeriod * sx) / (double)used;
        }
    }
}

static double estimateRegularity(const float *envelope, size_t count, double periodFrames,
                                 double phaseFrames, double *downbeatOffset) {
    double phaseEnergy[4] = {0}, phaseCount[4] = {0};
    double timingError = 0.0;
    size_t beats = 0;
    for (size_t beat = 0; phaseFrames + (double)beat * periodFrames < (double)count; ++beat) {
        double expected = phaseFrames + (double)beat * periodFrames;
        long center = lround(expected);
        long bestFrame = center;
        double bestScore = -1.0;
        for (long frame = center - 4; frame <= center + 4; ++frame) {
            if (frame < 0 || (size_t)frame >= count) continue;
            if (envelope[frame] > bestScore) {
                bestScore = envelope[frame];
                bestFrame = frame;
            }
        }
        if (bestScore <= 0.03) continue;
        double error = ((double)bestFrame - expected) * (double)RTFrameMilliseconds / 1000.0;
        timingError += error * error;
        size_t barBeat = beat % 4;
        phaseEnergy[barBeat] += bestScore;
        phaseCount[barBeat] += 1.0;
        ++beats;
    }
    if (!beats) {
        *downbeatOffset = 0.0;
        return 0.0;
    }
    double meanSquare = timingError / (double)beats;
    double regularity = clamp(1.0 - sqrt(meanSquare) / 0.04, 0.0, 1.0);
    size_t strongest = 0;
    double strongestMean = -1.0;
    for (size_t i = 0; i < 4; ++i) {
        double mean = phaseCount[i] > 0.0 ? phaseEnergy[i] / phaseCount[i] : 0.0;
        if (mean > strongestMean) {
            strongestMean = mean;
            strongest = i;
        }
    }
    *downbeatOffset = (double)strongest * periodFrames;
    return regularity;
}

static void fft(RTComplex *values, size_t count) {
    for (size_t i = 1, j = 0; i < count; ++i) {
        size_t bit = count >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) {
            RTComplex temp = values[i];
            values[i] = values[j];
            values[j] = temp;
        }
    }
    for (size_t length = 2; length <= count; length <<= 1) {
        double angle = -2.0 * M_PI / (double)length;
        double stepReal = cos(angle), stepImag = sin(angle);
        for (size_t base = 0; base < count; base += length) {
            double twiddleReal = 1.0, twiddleImag = 0.0;
            size_t half = length >> 1;
            for (size_t i = 0; i < half; ++i) {
                RTComplex even = values[base + i];
                RTComplex odd = values[base + i + half];
                double rotatedReal = odd.real * twiddleReal - odd.imag * twiddleImag;
                double rotatedImag = odd.real * twiddleImag + odd.imag * twiddleReal;
                values[base + i].real = even.real + rotatedReal;
                values[base + i].imag = even.imag + rotatedImag;
                values[base + i + half].real = even.real - rotatedReal;
                values[base + i + half].imag = even.imag - rotatedImag;
                double nextReal = twiddleReal * stepReal - twiddleImag * stepImag;
                twiddleImag = twiddleReal * stepImag + twiddleImag * stepReal;
                twiddleReal = nextReal;
            }
        }
    }
}

static bool analyzeChroma(const float *mono, size_t frames, uint32_t sampleRate, RTTrackAnalysis *analysis) {
    RTComplex *spectrum = calloc(RTFFTSize, sizeof(*spectrum));
    if (!spectrum) return false;
    size_t hop = sampleRate * 2U;
    if (hop < RTFFTSize) hop = RTFFTSize;
    double frequencies[RTFFTSize / 2];
    for (size_t bin = 1; bin < RTFFTSize / 2; ++bin) frequencies[bin] = (double)bin * sampleRate / RTFFTSize;

    for (size_t start = 0; start + RTFFTSize <= frames; start += hop) {
        for (size_t i = 0; i < RTFFTSize; ++i) {
            double window = 0.5 - 0.5 * cos(2.0 * M_PI * (double)i / (RTFFTSize - 1));
            spectrum[i].real = mono[start + i] * window;
            spectrum[i].imag = 0.0;
        }
        fft(spectrum, RTFFTSize);
        for (size_t bin = 2; bin < RTFFTSize / 2; ++bin) {
            double frequency = frequencies[bin];
            if (frequency < 55.0 || frequency > 5000.0) continue;
            double midi = 69.0 + 12.0 * log2(frequency / 440.0);
            int pitchClass = ((int)lround(midi) % 12 + 12) % 12;
            double magnitude = hypot(spectrum[bin].real, spectrum[bin].imag);
            analysis->chroma[pitchClass] += magnitude / sqrt(frequency);
        }
    }
    free(spectrum);

    double total = 0.0;
    for (size_t i = 0; i < 12; ++i) total += analysis->chroma[i];
    if (total <= 0.0) return true;
    for (size_t i = 0; i < 12; ++i) analysis->chroma[i] /= total;

    static const double major[12] = {6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88};
    static const double minor[12] = {6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17};
    static const uint8_t majorCamelot[12] = {8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1};
    static const uint8_t minorCamelot[12] = {5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10};
    double best = -2.0, second = -2.0;
    uint32_t bestCamelot = 0;
    bool bestMinor = false;
    for (unsigned mode = 0; mode < 2; ++mode) {
        const double *profile = mode ? minor : major;
        for (unsigned tonic = 0; tonic < 12; ++tonic) {
            double dot = 0.0, profilePower = 0.0;
            for (unsigned note = 0; note < 12; ++note) {
                double weight = profile[(note + 12 - tonic) % 12];
                dot += analysis->chroma[note] * weight;
                profilePower += weight * weight;
            }
            double score = dot / sqrt(profilePower);
            if (score > best) {
                second = best;
                best = score;
                bestCamelot = mode ? minorCamelot[tonic] : majorCamelot[tonic];
                bestMinor = mode != 0;
            } else if (score > second) {
                second = score;
            }
        }
    }
    analysis->keyConfidence = clamp((best - second) / fmax(best, 1e-9), 0.0, 1.0);
    if (analysis->keyConfidence >= 0.025) {
        analysis->camelotNumber = bestCamelot;
        analysis->keyIsMinor = bestMinor;
    }
    return true;
}

static bool analyzeLoudness(const float *mono, size_t frames, uint32_t sampleRate,
                            double *lufs, double *peakDBFS) {
    RTBiquad shelf = highShelf(sampleRate, 1681.974450955533, 3.999843853973347, 0.7071752369554196);
    RTBiquad high = highPass(sampleRate, 38.13547087602444, 0.5003270373238773);
    size_t block = (size_t)sampleRate * 2 / 5;
    size_t hop = sampleRate / 10;
    if (block == 0) block = 1;
    if (hop == 0) hop = 1;
    size_t possible = frames >= block ? (frames - block) / hop + 1 : 0;
    double *powers = possible ? calloc(possible, sizeof(*powers)) : NULL;
    double *ring = calloc(block, sizeof(*ring));
    if ((possible && !powers) || !ring) {
        free(powers);
        free(ring);
        return false;
    }
    size_t used = 0;
    double runningPower = 0.0;
    double peak = 0.0;
    for (size_t i = 0; i < frames; ++i) {
        double input = mono[i];
        peak = fmax(peak, fabs(input));
        double filtered = biquadProcess(&high, biquadProcess(&shelf, input));
        double power = filtered * filtered;
        size_t slot = i % block;
        if (i >= block) runningPower -= ring[slot];
        ring[slot] = power;
        runningPower += power;
        if (powers && i + 1 >= block && (i + 1 - block) % hop == 0)
            powers[used++] = runningPower / (double)block;
    }
    free(ring);
    if (!used) {
        *lufs = -200.0;
    } else {
        double absoluteGatePower = pow(10.0, (-70.0 + 0.691) / 10.0);
        double mean = 0.0;
        size_t count = 0;
        for (size_t i = 0; i < used; ++i) {
            if (powers[i] >= absoluteGatePower) {
                mean += powers[i];
                ++count;
            }
        }
        if (!count) {
            *lufs = -200.0;
        } else {
            mean /= (double)count;
            double relativeGate = mean * 0.1;
            double gated = 0.0;
            count = 0;
            for (size_t i = 0; i < used; ++i) {
                if (powers[i] >= fmax(absoluteGatePower, relativeGate)) {
                    gated += powers[i];
                    ++count;
                }
            }
            *lufs = count ? -0.691 + 10.0 * log10(gated / (double)count) : -200.0;
        }
    }
    *peakDBFS = peak > 0.0 ? 20.0 * log10(peak) : -200.0;
    free(powers);
    return true;
}

static bool analyzeEnergy(const float *mono, size_t frames, uint32_t sampleRate, RTTrackAnalysis *analysis) {
    size_t binFrames = sampleRate / RT_ANALYSIS_ENERGY_BINS_PER_SECOND;
    if (!binFrames) binFrames = 1;
    analysis->energyCount = (frames + binFrames - 1) / binFrames;
    analysis->energy = calloc(analysis->energyCount, sizeof(*analysis->energy));
    if (!analysis->energy) {
        analysis->energyCount = 0;
        return false;
    }
    double maximum = 0.0;
    for (size_t bin = 0; bin < analysis->energyCount; ++bin) {
        size_t start = bin * binFrames, end = start + binFrames;
        if (end > frames) end = frames;
        double power = 0.0;
        for (size_t i = start; i < end; ++i) power += (double)mono[i] * mono[i];
        double rms = end > start ? sqrt(power / (double)(end - start)) : 0.0;
        analysis->energy[bin] = (float)rms;
        maximum = fmax(maximum, rms);
    }
    if (maximum <= 0.0) return true;
    double threshold = maximum * 0.01;
    size_t first = 0, last = analysis->energyCount;
    while (first < analysis->energyCount && analysis->energy[first] < threshold) ++first;
    while (last > first && analysis->energy[last - 1] < threshold) --last;
    analysis->silenceHeadSeconds = (double)first / RT_ANALYSIS_ENERGY_BINS_PER_SECOND;
    analysis->silenceTailSeconds = (double)(analysis->energyCount - last) / RT_ANALYSIS_ENERGY_BINS_PER_SECOND;
    analysis->introEndSeconds = analysis->silenceHeadSeconds;
    analysis->outroStartSeconds = (double)last / RT_ANALYSIS_ENERGY_BINS_PER_SECOND;
    if (last > first) {
        double finalEnergy = analysis->energy[last - 1];
        analysis->abruptEnding = analysis->silenceTailSeconds < 0.25 && finalEnergy > maximum * 0.1;
    }
    return true;
}

void RTTrackAnalysisDestroy(RTTrackAnalysis *analysis) {
    if (!analysis) return;
    free(analysis->beatTimes);
    free(analysis->energy);
    memset(analysis, 0, sizeof(*analysis));
}

static RTAnalysisStatus analyzeMono(const float *mono, size_t frames, uint32_t sampleRate,
                                    RTTrackAnalysis *analysis) {
    if (!analysis) return RTAnalysisInvalidInput;
    memset(analysis, 0, sizeof(*analysis));
    if (!mono || !frames || sampleRate < 8000 || sampleRate > 192000) return RTAnalysisInvalidInput;
    double duration = (double)frames / sampleRate;
    if (!isfinite(duration) || duration <= 0.0) return RTAnalysisInvalidInput;
    if (duration > RT_ANALYSIS_MAX_DURATION_SECONDS || frames > RT_ANALYSIS_MAX_PCM_FRAMES)
        return RTAnalysisTooLong;
    if (frames > SIZE_MAX / sizeof(float)) return RTAnalysisTooLong;
    for (size_t frame = 0; frame < frames; ++frame)
        if (!isfinite(mono[frame])) return RTAnalysisInvalidInput;

    analysis->durationSeconds = duration;
    if (!analyzeEnergy(mono, frames, sampleRate, analysis) ||
        !analyzeLoudness(mono, frames, sampleRate, &analysis->integratedLoudnessLUFS, &analysis->samplePeakDBFS) ||
        !analyzeChroma(mono, frames, sampleRate, analysis)) {
        RTTrackAnalysisDestroy(analysis);
        return RTAnalysisOutOfMemory;
    }

    size_t hop = (size_t)sampleRate * RTFrameMilliseconds / 1000;
    if (!hop) hop = 1;
    size_t envelopeCount = (frames + hop - 1) / hop;
    float *envelope = calloc(envelopeCount, sizeof(*envelope));
    if (!envelope) {
        RTTrackAnalysisDestroy(analysis);
        return RTAnalysisOutOfMemory;
    }
    double previousRMS = 0.0, maximumOnset = 0.0;
    for (size_t index = 0; index < envelopeCount; ++index) {
        size_t start = index * hop, end = start + hop;
        if (end > frames) end = frames;
        double power = 0.0;
        for (size_t i = start; i < end; ++i) power += (double)mono[i] * mono[i];
        double rms = end > start ? sqrt(power / (double)(end - start)) : 0.0;
        double onset = fmax(0.0, rms - previousRMS);
        envelope[index] = (float)onset;
        maximumOnset = fmax(maximumOnset, onset);
        previousRMS = rms;
    }
    if (maximumOnset > 0.0) {
        for (size_t i = 0; i < envelopeCount; ++i) envelope[i] = (float)(envelope[i] / maximumOnset);
        for (size_t i = 1; i + 1 < envelopeCount; ++i)
            envelope[i] = envelope[i - 1] * 0.25f + envelope[i] * 0.5f + envelope[i + 1] * 0.25f;
    }

    double confidence = 0.0;
    double periodSeconds = estimatePeriod(envelope, envelopeCount, &confidence);
    if (periodSeconds > 0.0) {
        double periodFrames = periodSeconds * 1000.0 / RTFrameMilliseconds;
        double phaseFrames = firstOnsetPhase(envelope, envelopeCount);
        if (phaseFrames < 0.0) phaseFrames = estimatePhase(envelope, envelopeCount, periodFrames);
        refineGrid(envelope, envelopeCount, &periodFrames, &phaseFrames);
        double downbeatOffset = 0.0;
        analysis->beatGridRegularity = estimateRegularity(envelope, envelopeCount, periodFrames,
                                                           phaseFrames, &downbeatOffset);
        double bpm = 60.0 / (periodFrames * RTFrameMilliseconds / 1000.0);
        analysis->bpm = foldedTempo(bpm);
        analysis->bpmConfidence = confidence * analysis->beatGridRegularity;
        analysis->firstBeatSeconds = fmax(0.0, phaseFrames * RTFrameMilliseconds / 1000.0);
        analysis->downbeatSeconds = fmax(0.0, (phaseFrames + downbeatOffset) * RTFrameMilliseconds / 1000.0);
        if (phaseFrames < (double)envelopeCount) {
            analysis->beatCount = (size_t)floor(((double)envelopeCount - phaseFrames) / periodFrames) + 1;
            if (analysis->beatCount > 300000) analysis->beatCount = 300000;
            analysis->beatTimes = calloc(analysis->beatCount, sizeof(*analysis->beatTimes));
            if (!analysis->beatTimes) {
                free(envelope);
                RTTrackAnalysisDestroy(analysis);
                return RTAnalysisOutOfMemory;
            }
            for (size_t i = 0; i < analysis->beatCount; ++i)
                analysis->beatTimes[i] = (phaseFrames + (double)i * periodFrames) * RTFrameMilliseconds / 1000.0;
        }
    }
    analysis->likelySpokenWord = analysis->bpmConfidence < 0.20 && analysis->keyConfidence < 0.08 &&
                                 analysis->durationSeconds >= 10.0 && analysis->silenceHeadSeconds < analysis->durationSeconds * 0.5;
    free(envelope);
    return RTAnalysisOK;
}

RTAnalysisStatus RTTrackAnalyzerAnalyzeMono(const float *mono, size_t frames,
                                            uint32_t sampleRate, RTTrackAnalysis *analysis) {
    return analyzeMono(mono, frames, sampleRate, analysis);
}

RTAnalysisStatus RTTrackAnalyzerAnalyze(const float *interleaved, size_t frames,
                                        uint32_t sampleRate, uint32_t channels,
                                        RTTrackAnalysis *analysis) {
    if (!analysis) return RTAnalysisInvalidInput;
    memset(analysis, 0, sizeof(*analysis));
    if (!interleaved || !frames || !channels || channels > RTMaxChannels ||
        frames > SIZE_MAX / channels / sizeof(float)) return RTAnalysisInvalidInput;
    if (sampleRate < 8000 || sampleRate > 192000) return RTAnalysisInvalidInput;
    if ((double)frames / sampleRate > RT_ANALYSIS_MAX_DURATION_SECONDS ||
        frames > RT_ANALYSIS_MAX_PCM_FRAMES) return RTAnalysisTooLong;

    float *mono = malloc(frames * sizeof(*mono));
    if (!mono) return RTAnalysisOutOfMemory;
    for (size_t frame = 0; frame < frames; ++frame) {
        double sum = 0.0;
        for (uint32_t channel = 0; channel < channels; ++channel) {
            float value = interleaved[frame * channels + channel];
            if (!isfinite(value)) {
                free(mono);
                return RTAnalysisInvalidInput;
            }
            sum += value;
        }
        mono[frame] = (float)(sum / channels);
    }
    RTAnalysisStatus status = analyzeMono(mono, frames, sampleRate, analysis);
    free(mono);
    return status;
}
