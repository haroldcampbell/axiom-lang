#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static int32_t payload = 42;
static int32_t allocations;
static int32_t releases;
static int32_t uses;

__attribute__((constructor))
static void record_load(void) {
    const char *path = getenv("AXIOM_FFI_LOAD_MARKER");
    if (path) {
        FILE *marker = fopen(path, "w");
        if (marker) {
            fputs("loaded\n", marker);
            fclose(marker);
        }
    }
}

int32_t signed_identity(int32_t input) { return input; }
uint32_t unsigned_max(void) { return UINT32_MAX; }
uint32_t unsigned_identity(uint32_t input) { return input; }
int32_t release_count(void) { return releases; }
int32_t use_count(void) { return uses; }

int32_t *acquire(void) {
    if (allocations != releases) {
        return NULL;
    }
    ++allocations;
    return &payload;
}

int32_t *acquire_null(void) { return NULL; }

int32_t read_owned(const int32_t *value) {
    ++uses;
    return *value;
}

void release(int32_t **value) {
    if (*value == &payload) {
        ++releases;
        *value = NULL;
    }
}
