// SPDX-License-Identifier: MIT
#ifndef TMLI_PROBE_RESULT_H
#define TMLI_PROBE_RESULT_H
void TMLIProbeBegin(void);
void TMLIProbeLine(const char *format, ...) __attribute__((format(printf,1,2)));
void TMLIProbeFinish(int passed, const char *stage, int swaps, int readbacks, unsigned errors);
#endif
