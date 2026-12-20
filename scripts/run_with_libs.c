#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

/*
 * Minimal service launcher for the donor AIDL perf2/uniperf/qnextgen services.
 * The donor binaries need a private library directory (they must not overwrite
 * the base HIDL perf 2.3 stack in /vendor/lib64), but init's setenv/env
 * LD_LIBRARY_PATH did not reach the dynamic linker for these services.
 * Setting the variable in-process before execv() makes the target's linker
 * pick up the private directory reliably.
 */
int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "usage: %s <LD_LIBRARY_PATH> <program> [args...]\n", argv[0]);
        return 2;
    }
    if (setenv("LD_LIBRARY_PATH", argv[1], 1) != 0) {
        perror("setenv LD_LIBRARY_PATH");
        return 3;
    }
    execv(argv[2], &argv[2]);
    perror(argv[2]);
    return 127;
}
