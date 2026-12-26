// SPDX-License-Identifier: MIT
// Only a translation-unit type assertion. All exported functions are
// resolved from the actual full, pinned FNA3D static target, not this file.
#include <stdint.h>
_Static_assert(sizeof(uint32_t) == 4, "The FNA C API requires 32-bit uint32_t");
