// eko-local-stt: transcribes 16 kHz mono float32 PCM with transcribe.cpp, in its own process.
//
// Eko runs this helper instead of loading the speech library into the app: the library is downloaded
// (not part of Eko) and ad-hoc signed, so only this helper is allowed to load it (its signature carries
// com.apple.security.cs.disable-library-validation; the app keeps library validation), and a crash in
// native speech code cannot take a running recording down with it.
//
// usage: eko-local-stt <libtranscribe.dylib> <model.gguf> <audio.f32> <language>
//
// stdout, one line per word:  <start ms>\t<end ms>\t<word>
// then a last line:           END\t<words>\t<status>
// <status> is "ok", "truncated" or "repetition" (the last two: part of the audio is missing). Exit 0 then.
// Errors go to stderr as "error: …" with exit status 1 (2 for wrong arguments).

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "transcribe.h"

#define LOAD(name)                                                       \
    __typeof__(&name) p_##name = (__typeof__(&name))dlsym(lib, #name);   \
    if (!p_##name) { fprintf(stderr, "error: %s missing from the library\n", #name); return 1; }

static void on_log(transcribe_log_level level, const char *msg, void *userdata) {
    (void)userdata;
    if (level == TRANSCRIBE_LOG_LEVEL_WARN || level == TRANSCRIBE_LOG_LEVEL_ERROR) fprintf(stderr, "%s", msg);
}

static float *read_pcm(const char *path, int *count) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long bytes = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (bytes <= 0 || bytes % 4 != 0 || bytes / 4 > 0x7fffffffL) { fclose(f); return NULL; }
    float *pcm = malloc((size_t)bytes);
    if (pcm && fread(pcm, 1, (size_t)bytes, f) != (size_t)bytes) { free(pcm); pcm = NULL; }
    fclose(f);
    *count = (int)(bytes / 4);
    return pcm;
}

// Words never contain tabs or newlines in practice; replace them anyway so each word stays one line.
static void print_word(long long t0, long long t1, const char *text) {
    printf("%lld\t%lld\t", t0, t1);
    for (const char *c = text; *c; c++) putchar(*c == '\t' || *c == '\n' || *c == '\r' ? ' ' : *c);
    putchar('\n');
}

int main(int argc, char **argv) {
    if (argc != 5) {
        fprintf(stderr, "usage: eko-local-stt <libtranscribe.dylib> <model.gguf> <audio.f32> <language>\n");
        return 2;
    }
    const char *lib_path = argv[1], *model_path = argv[2], *pcm_path = argv[3], *language = argv[4];

    void *lib = dlopen(lib_path, RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "error: cannot load %s: %s\n", lib_path, dlerror()); return 1; }
    LOAD(transcribe_status_string)
    LOAD(transcribe_log_set)
    LOAD(transcribe_init_backends_default)
    LOAD(transcribe_model_load_params_init)
    LOAD(transcribe_model_load_file)
    LOAD(transcribe_model_free)
    LOAD(transcribe_session_init)
    LOAD(transcribe_session_free)
    LOAD(transcribe_run_params_init)
    LOAD(transcribe_run)
    LOAD(transcribe_n_words)
    LOAD(transcribe_word_init)
    LOAD(transcribe_get_word)

    p_transcribe_log_set(on_log, NULL);
    transcribe_status st = p_transcribe_init_backends_default();
    if (st != TRANSCRIBE_OK) { fprintf(stderr, "error: backends: %s\n", p_transcribe_status_string(st)); return 1; }

    int n_samples = 0;
    float *pcm = read_pcm(pcm_path, &n_samples);
    if (!pcm) { fprintf(stderr, "error: cannot read audio %s\n", pcm_path); return 1; }

    struct transcribe_run_params run;
    p_transcribe_run_params_init(&run);
    run.task = TRANSCRIBE_TASK_TRANSCRIBE;
    run.timestamps = TRANSCRIBE_TIMESTAMPS_WORD;
    run.language = language;
    run.transcript_style = TRANSCRIBE_TRANSCRIPT_STYLE_VERBATIM;

    // GPU first. A backend error is recoverable by reloading on the CPU (transcribe.h, transcribe_run).
    transcribe_backend_request backends[] = {TRANSCRIBE_BACKEND_AUTO, TRANSCRIBE_BACKEND_CPU};
    struct transcribe_model *model = NULL;
    struct transcribe_session *session = NULL;
    for (int i = 0; i < 2; i++) {
        struct transcribe_model_load_params load;
        p_transcribe_model_load_params_init(&load);
        load.backend = backends[i];
        st = p_transcribe_model_load_file(model_path, &load, &model);
        if (st == TRANSCRIBE_OK) st = p_transcribe_session_init(model, NULL, &session);
        if (st == TRANSCRIBE_OK) st = p_transcribe_run(session, pcm, n_samples, &run);
        if (st != TRANSCRIBE_ERR_BACKEND || i == 1) break;
        fprintf(stderr, "warning: GPU backend failed, retrying on the CPU\n");
        p_transcribe_session_free(session);
        p_transcribe_model_free(model);
        session = NULL;
        model = NULL;
    }
    free(pcm);

    const char *status = "ok";
    if (st == TRANSCRIBE_ERR_OUTPUT_TRUNCATED) status = "truncated";
    else if (st == TRANSCRIBE_ERR_OUTPUT_REPETITION) status = "repetition";
    else if (st != TRANSCRIBE_OK) {
        fprintf(stderr, "error: %s\n", p_transcribe_status_string(st));
        return 1;
    }

    int n = p_transcribe_n_words(session);
    for (int i = 0; i < n; i++) {
        struct transcribe_word w;
        p_transcribe_word_init(&w);
        if (p_transcribe_get_word(session, i, &w) == TRANSCRIBE_OK && w.text) print_word(w.t0_ms, w.t1_ms, w.text);
    }
    printf("END\t%d\t%s\n", n, status);
    fflush(stdout);
    p_transcribe_session_free(session);
    p_transcribe_model_free(model);
    return 0;
}
