// cc -I../../tweak/Sources/Shared/AutoMix adaptive-check.c -lm -o /tmp/adaptive-check && /tmp/adaptive-check
#include <stdio.h>
#include <stdlib.h>
#include "AutoMixAdaptive.h"

static int failures;
static void expect(const char *name, long got, long want) {
    if (got != want) { printf("FAIL %s: got %ld, want %ld\n", name, got, want); failures++; }
    else printf("ok   %s = %ld ms\n", name, got);
}

int main(void) {
    expect("fold 70 -> 140", lround(SGAdaptiveFoldTempo(70)), 140);
    expect("fold 175 -> 88", lround(SGAdaptiveFoldTempo(175)), 88);
    expect("fold unknown", lround(SGAdaptiveFoldTempo(0)), 0);
    // 128 BPM, four bars = 7.5 s, whole seconds: 8 (3:30 songs, so the 15% cap of 31 s does not bind).
    expect("128 -> 128", SGAdaptiveBlendMilliseconds(128, 128, 210000, 210000), 8000);
    // 100 BPM: 9.6 s -> 10 s
    expect("100 -> 100", SGAdaptiveBlendMilliseconds(100, 100, 240000, 240000), 10000);
    // 85 BPM folds to 85: 11.3 s -> 11 s
    expect("85 -> 85", SGAdaptiveBlendMilliseconds(85, 85, 240000, 240000), 11000);
    // 128 into 120: ratio 1.067, same bars
    expect("128 -> 120", SGAdaptiveBlendMilliseconds(128, 120, 210000, 210000), 8000);
    // 128 into 110: ratio 1.16, two bars = 3.75 s -> 4 s
    expect("128 -> 110", SGAdaptiveBlendMilliseconds(128, 110, 210000, 210000), 4000);
    // 128 into 90: ratio 1.42, quick fade
    expect("128 -> 90", SGAdaptiveBlendMilliseconds(128, 90, 210000, 210000), 3000);
    // half-time counts as the same groove: 70 into 140
    expect("70 -> 140", SGAdaptiveBlendMilliseconds(70, 140, 210000, 210000), 7000);
    // no tempo, 3:30 songs: 4% of 210 s = 8.4 s -> capped at 8 s
    expect("unknown tempo, long songs", SGAdaptiveBlendMilliseconds(0, 0, 210000, 210000), 8000);
    // no tempo, 1:20 song into 3:30: 4% of 80 s = 3.2 s -> 3 s
    expect("unknown tempo, short song", SGAdaptiveBlendMilliseconds(0, 0, 80000, 210000), 3000);
    // nothing known
    expect("nothing known", SGAdaptiveBlendMilliseconds(0, 0, 0, 0), 6000);
    // a 40 s interlude: the 15% cap is 6 s, 128 BPM wants 7.5 s
    expect("interlude cap", SGAdaptiveBlendMilliseconds(128, 128, 210000, 40000), 6000);
    // a 10 s skit: 15% is 1.5 s, raised to the 2 s floor
    expect("floor", SGAdaptiveBlendMilliseconds(128, 128, 210000, 10000), 2000);
    expect("planned 4.5 s", SGAdaptivePlanBlendMilliseconds(4.5), 5000);
    expect("planned minimum", SGAdaptivePlanBlendMilliseconds(0.1), 2000);
    expect("planned invalid zero", SGAdaptivePlanBlendMilliseconds(0), 0);
    expect("planned invalid over limit", SGAdaptivePlanBlendMilliseconds(13), 0);
    expect("planned invalid NaN", SGAdaptivePlanBlendMilliseconds(NAN), 0);
    // always whole seconds within 2..12 s
    for (int bpm = 40; bpm <= 220; bpm += 3)
        for (int ratio = 0; ratio < 4; ratio++) {
            long ms = SGAdaptiveBlendMilliseconds(bpm, bpm * (1 + 0.1 * ratio), 200000, 200000);
            if (ms % 1000 || ms < 2000 || ms > 12000) { printf("FAIL range %d bpm ratio %d: %ld\n", bpm, ratio, ms); failures++; }
        }
    printf(failures ? "%d failure(s)\n" : "all passed\n", failures);
    return failures != 0;
}
