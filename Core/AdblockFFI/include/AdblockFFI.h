#pragma once
#include <stddef.h>
#include <stdint.h>

// Each string holds one compact WebKit rule per line. Free the result once.
typedef struct {
    const char *blocks;
    const char *exceptions;
    const char *hides;
    size_t skipped;
} XenonRules;

XenonRules xenon_convert_filters(const uint8_t *text, size_t length);
void xenon_free_rules(XenonRules rules);
