/*
 * launcher.c: run VoiceHD on a KV260 cluster board via kv-submit.
 *
 * kv-submit only sends one executable to the board, and only stdout comes
 * back. So scripts/make_job.sh appends a bundle (voicehd + the ISOLET
 * dataset) to the end of this launcher. On the board, the launcher:
 *   1. reads the bundle from the end of its own file (/proc/self/exe),
 *   2. writes the bundled files into the job's working directory,
 *   3. runs voicehd on them, passing along any extra kv-submit arguments,
 *   4. prints the model files and golden dump to stdout between markers,
 *      which scripts/split_output.sh turns back into separate files.
 *
 * Bundle layout (all integers little-endian), appended after the ELF:
 *   repeated:  u32 name_len | name | u32 mode | u64 size | data
 *   then:      u32 0                         (end of entries)
 *   trailer:   u64 payload_len | "HDCJOB01"  (last 16 bytes of the file)
 */
#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MAGIC "HDCJOB01"
#define CHUNK (1 << 16)

static char buf[CHUNK];

static int read_exact(FILE *f, void *dst, size_t n) {
    return fread(dst, 1, n, f) == n ? 0 : -1;
}

/* Copy exactly n bytes from in to out. */
static int copy_bytes(FILE *in, FILE *out, uint64_t n) {
    while (n > 0) {
        size_t want = n < CHUNK ? (size_t)n : CHUNK;
        if (fread(buf, 1, want, in) != want) return -1;
        if (fwrite(buf, 1, want, out) != want) return -1;
        n -= want;
    }
    return 0;
}

/* Write every bundled file into the current directory. */
static int extract_bundle(void) {
    FILE *self = fopen("/proc/self/exe", "rb");
    if (!self) { perror("launcher: open /proc/self/exe"); return -1; }

    uint64_t payload_len;
    char magic[8];
    if (fseeko(self, -16, SEEK_END) != 0 ||
        read_exact(self, &payload_len, 8) != 0 ||
        read_exact(self, magic, 8) != 0 ||
        memcmp(magic, MAGIC, 8) != 0) {
        fprintf(stderr, "launcher: no bundle found (build with make_job.sh)\n");
        fclose(self);
        return -1;
    }
    if (fseeko(self, -16 - (off_t)payload_len, SEEK_END) != 0) {
        fprintf(stderr, "launcher: bad bundle size\n");
        fclose(self);
        return -1;
    }

    for (;;) {
        uint32_t name_len, mode;
        uint64_t size;
        char name[256];

        if (read_exact(self, &name_len, 4) != 0) goto corrupt;
        if (name_len == 0) break;  /* end of entries */
        if (name_len >= sizeof(name) ||
            read_exact(self, name, name_len) != 0) goto corrupt;
        name[name_len] = '\0';
        /* Plain file names only: never write outside the job directory. */
        if (strchr(name, '/') || strcmp(name, ".") == 0 ||
            strcmp(name, "..") == 0) goto corrupt;
        if (read_exact(self, &mode, 4) != 0 ||
            read_exact(self, &size, 8) != 0) goto corrupt;

        FILE *out = fopen(name, "wb");
        if (!out) { perror(name); fclose(self); return -1; }
        int err = copy_bytes(self, out, size);
        fclose(out);
        if (err) goto corrupt;
        chmod(name, mode & 0777);
        fprintf(stderr, "launcher: extracted %s (%llu bytes)\n",
                name, (unsigned long long)size);
    }
    fclose(self);
    return 0;

corrupt:
    fprintf(stderr, "launcher: bundle is corrupt or truncated\n");
    fclose(self);
    return -1;
}

/* Print one result file between ===FILE name=== / ===END name=== markers. */
static void print_file(const char *name) {
    FILE *f = fopen(name, "rb");
    if (!f) { printf("===MISSING %s===\n", name); return; }

    printf("===FILE %s===\n", name);
    size_t n;
    int last = '\n';
    while ((n = fread(buf, 1, CHUNK, f)) > 0) {
        fwrite(buf, 1, n, stdout);
        last = buf[n - 1];
    }
    if (last != '\n') putchar('\n');  /* markers must start a new line */
    printf("===END %s===\n", name);
    fclose(f);
}

int main(int argc, char *argv[]) {
    if (extract_bundle() != 0) return 1;

    /* voicehd <4 dataset files> --save-model . --dump golden_dump.txt
     *         <extra args given to kv-submit after "--", e.g. -d 8192> */
    const char *fixed[] = {
        "./voicehd",
        "train_data.txt", "train_labels.txt",
        "test_data.txt",  "test_labels.txt",
        "--save-model", ".",
        "--dump", "golden_dump.txt",
    };
    const int n_fixed = sizeof(fixed) / sizeof(fixed[0]);
    char **args = calloc(n_fixed + argc, sizeof(char *));
    if (!args) { perror("launcher: calloc"); return 1; }
    for (int i = 0; i < n_fixed; i++) args[i] = (char *)fixed[i];
    for (int i = 1; i < argc; i++) args[n_fixed + i - 1] = argv[i];

    fprintf(stderr, "launcher: running");
    for (int i = 0; args[i]; i++) fprintf(stderr, " %s", args[i]);
    fprintf(stderr, "\n");

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);

    fflush(stdout);
    fflush(stderr);
    pid_t pid = fork();
    if (pid < 0) { perror("launcher: fork"); return 1; }
    if (pid == 0) {
        execv(args[0], args);
        perror("launcher: exec voicehd");
        _exit(127);
    }

    int status = 0;
    waitpid(pid, &status, 0);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    int code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
    double secs = (t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) / 1e9;
    printf("launcher: voicehd exited with %d after %.1f s (train + test)\n",
           code, secs);

    const char *results[] = { "im.txt", "cim.txt", "am.txt", "golden_dump.txt" };
    for (size_t i = 0; i < sizeof(results) / sizeof(results[0]); i++) {
        print_file(results[i]);
    }
    printf("===EXIT %d===\n", code);
    fflush(stdout);

    free(args);
    return code;
}
