/* Thin C11 bridge over ONNX Runtime's C API (v1.31.0 / ORT_API_VERSION 31).
 * Matches ffi/src/kokoro.rs's session and run options, but for the Mac's threads.
 */
#include <TargetConditionals.h>
#include <stdatomic.h>
#include <pthread.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#define INK_ORT_API_VERSION 31u

typedef struct OrtEnv OrtEnv;
typedef struct OrtStatus OrtStatus;
typedef struct OrtMemoryInfo OrtMemoryInfo;
typedef struct OrtSession OrtSession;
typedef struct OrtValue OrtValue;
typedef struct OrtRunOptions OrtRunOptions;
typedef struct OrtTensorTypeAndShapeInfo OrtTensorTypeAndShapeInfo;
typedef struct OrtSessionOptions OrtSessionOptions;
typedef struct OrtAllocator OrtAllocator;

typedef struct OrtApiBase {
    const void *const *(*GetApi)(uint32_t version);
    const char *(*GetVersionString)(void);
} OrtApiBase;

extern const OrtApiBase *OrtGetApiBase(void);

/* Slot indices in OrtApi for non-Windows, non-Wasm, ORT_API_VERSION 31. */
enum {
    SLOT_CREATE_ENV = 3,
    SLOT_DISABLE_TELEMETRY = 6,
    SLOT_CREATE_SESSION = 7,
    SLOT_RUN = 9,
    SLOT_CREATE_SESSION_OPTIONS = 10,
    SLOT_DISABLE_MEM_PATTERN = 17,
    SLOT_ENABLE_CPU_MEM_ARENA = 18,
    SLOT_SET_INTRA_OP_NUM_THREADS = 24,
    SLOT_SESSION_GET_INPUT_COUNT = 30,
    SLOT_SESSION_GET_OUTPUT_COUNT = 31,
    SLOT_SESSION_GET_INPUT_NAME = 36,
    SLOT_SESSION_GET_OUTPUT_NAME = 37,
    SLOT_CREATE_RUN_OPTIONS = 39,
    SLOT_RUN_OPTIONS_SET_TERMINATE = 46,
    SLOT_RUN_OPTIONS_UNSET_TERMINATE = 47,
    SLOT_CREATE_TENSOR_WITH_DATA = 49,
    SLOT_GET_TENSOR_MUTABLE_DATA = 51,
    SLOT_GET_TENSOR_ELEMENT_TYPE = 60,
    SLOT_GET_TENSOR_SHAPE_ELEMENT_COUNT = 64,
    SLOT_GET_TENSOR_TYPE_AND_SHAPE = 65,
    SLOT_CREATE_CPU_MEMORY_INFO = 69,
    SLOT_ALLOCATOR_FREE = 76,
    SLOT_GET_ALLOCATOR_DEFAULT = 78,
    SLOT_RELEASE_STATUS = 93,
    SLOT_RELEASE_MEMORY_INFO = 94,
    SLOT_RELEASE_SESSION = 95,
    SLOT_RELEASE_VALUE = 96,
    SLOT_RELEASE_RUN_OPTIONS = 97,
    SLOT_RELEASE_TENSOR_TYPE_AND_SHAPE_INFO = 99,
    SLOT_RELEASE_SESSION_OPTIONS = 100,
    SLOT_ADD_SESSION_CONFIG_ENTRY = 130,
    SLOT_ADD_RUN_CONFIG_ENTRY = 165,
    SLOT_SESSION_OPTIONS_SET_EP_POLICY = 305,
};

typedef OrtStatus *(*FnCreateEnv)(int level, const char *logid, OrtEnv **out);
typedef OrtStatus *(*FnDisableTelemetry)(const OrtEnv *env);
typedef OrtStatus *(*FnCreateSession)(const OrtEnv *env, const char *path, const OrtSessionOptions *opts, OrtSession **out);
typedef OrtStatus *(*FnRun)(OrtSession *sess, const OrtRunOptions *run_opts, const char *const *in_names,
                            const OrtValue *const *inputs, size_t in_len, const char *const *out_names,
                            size_t out_len, OrtValue **outputs);
typedef OrtStatus *(*FnCreateSessionOptions)(OrtSessionOptions **out);
typedef OrtStatus *(*FnSessionOpt)(OrtSessionOptions *opts);
typedef OrtStatus *(*FnSetThreads)(OrtSessionOptions *opts, int threads);
typedef OrtStatus *(*FnSessionCount)(const OrtSession *sess, size_t *out);
typedef OrtStatus *(*FnSessionName)(const OrtSession *sess, size_t idx, OrtAllocator *alloc, char **out);
typedef OrtStatus *(*FnCreateRunOptions)(OrtRunOptions **out);
typedef OrtStatus *(*FnRunOpt)(OrtRunOptions *opts);
typedef OrtStatus *(*FnCreateTensor)(const OrtMemoryInfo *info, void *data, size_t data_len,
                                     const int64_t *shape, size_t shape_len, int elem_type, OrtValue **out);
typedef OrtStatus *(*FnGetTensorData)(OrtValue *val, void **out);
typedef OrtStatus *(*FnGetTensorElemType)(const OrtTensorTypeAndShapeInfo *info, int *out);
typedef OrtStatus *(*FnGetTensorElemCount)(const OrtTensorTypeAndShapeInfo *info, size_t *out);
typedef OrtStatus *(*FnGetTensorTypeAndShape)(const OrtValue *val, OrtTensorTypeAndShapeInfo **out);
typedef OrtStatus *(*FnCreateCpuMemInfo)(int alloc_type, int mem_type, OrtMemoryInfo **out);
typedef OrtStatus *(*FnAllocatorFree)(OrtAllocator *alloc, void *p);
typedef OrtStatus *(*FnGetDefaultAlloc)(OrtAllocator **out);
typedef void (*FnRelease)(void *p);
typedef OrtStatus *(*FnAddSessionConfig)(OrtSessionOptions *opts, const char *k, const char *v);
typedef OrtStatus *(*FnAddRunConfig)(OrtRunOptions *opts, const char *k, const char *v);
typedef OrtStatus *(*FnSetEpPolicy)(OrtSessionOptions *opts, int policy);

static const void *const *g_api = NULL;
static OrtEnv *g_env = NULL;
static pthread_once_t g_env_once = PTHREAD_ONCE_INIT;

static int ort_ok(const void *const *api, OrtStatus *st) {
    if (!st) return 1;
    ((FnRelease)api[SLOT_RELEASE_STATUS])(st);
    return 0;
}

static void init_env(void) {
    const OrtApiBase *base = OrtGetApiBase();
    if (!base || !base->GetApi) return;
    const void *const *api = base->GetApi(INK_ORT_API_VERSION);
    if (!api) return;
    OrtEnv *env = NULL;
    /* ORT_LOGGING_LEVEL_ERROR = 3 */
    if (!ort_ok(api, ((FnCreateEnv)api[SLOT_CREATE_ENV])(3, "inkling", &env))) return;
    if (!ort_ok(api, ((FnDisableTelemetry)api[SLOT_DISABLE_TELEMETRY])(env))) {
        ((FnRelease)api[92])(env);
        return;
    }
    g_api = api;
    g_env = env;
}

typedef struct InkOrtSession {
    const void *const *api;
    OrtSession *session;
    OrtMemoryInfo *mem_info;
    OrtRunOptions *run_opts;
    OrtAllocator *alloc;
    char *in_names[3];
    char *out_name;
} InkOrtSession;

void ink_ort_close(void *handle) {
    if (!handle) return;
    InkOrtSession *s = (InkOrtSession *)handle;
    const void *const *api = s->api;
    FnRelease rel_val = (FnRelease)api[SLOT_RELEASE_VALUE];
    (void)rel_val;
    if (s->alloc) {
        FnAllocatorFree afree = (FnAllocatorFree)api[SLOT_ALLOCATOR_FREE];
        for (int i = 0; i < 3; i++) {
            if (s->in_names[i]) (void)ort_ok(api, afree(s->alloc, s->in_names[i]));
        }
        if (s->out_name) (void)ort_ok(api, afree(s->alloc, s->out_name));
    }
    if (s->run_opts) ((FnRelease)api[SLOT_RELEASE_RUN_OPTIONS])(s->run_opts);
    if (s->mem_info) ((FnRelease)api[SLOT_RELEASE_MEMORY_INFO])(s->mem_info);
    if (s->session) ((FnRelease)api[SLOT_RELEASE_SESSION])(s->session);
    free(s);
}

/* Held while the library is at work. Leaving `exit` to take it apart under a thread that still uses
 * it crashes, so quitting takes this and keeps it. */
static pthread_mutex_t g_busy = PTHREAD_MUTEX_INITIALIZER;

static void *open_session(const uint8_t *path_bytes, size_t path_len) {
    if (!path_bytes || path_len == 0 || path_len > 4096) return NULL;
    if (memchr(path_bytes, 0, path_len) != NULL) return NULL;
    char *model_path = (char *)malloc(path_len + 1);
    if (!model_path) return NULL;
    memcpy(model_path, path_bytes, path_len);
    model_path[path_len] = '\0';
    pthread_once(&g_env_once, init_env);
    if (!g_api || !g_env) { free(model_path); return NULL; }
    const void *const *api = g_api;

    OrtSessionOptions *opts = NULL;
    if (!ort_ok(api, ((FnCreateSessionOptions)api[SLOT_CREATE_SESSION_OPTIONS])(&opts))) {
        free(model_path);
        return NULL;
    }

    /* Same session options as ffi/src/kokoro.rs:
     * PreferCPU (1), CPU arena enabled, mem pattern disabled, no intra spinning.
     * A Mac has more than two fast cores, so it takes four threads to Swift's three. The samples are the same.
     */
#if TARGET_OS_OSX
    int threads = 4;
#else
    int threads = 3;
#endif
    int ok = ort_ok(api, ((FnSetEpPolicy)api[SLOT_SESSION_OPTIONS_SET_EP_POLICY])(opts, 1))
          && ort_ok(api, ((FnSessionOpt)api[SLOT_ENABLE_CPU_MEM_ARENA])(opts))
          && ort_ok(api, ((FnSessionOpt)api[SLOT_DISABLE_MEM_PATTERN])(opts))
          && ort_ok(api, ((FnSetThreads)api[SLOT_SET_INTRA_OP_NUM_THREADS])(opts, threads))
          && ort_ok(api, ((FnAddSessionConfig)api[SLOT_ADD_SESSION_CONFIG_ENTRY])(opts, "session.intra_op.allow_spinning", "0"));

    OrtSession *session = NULL;
    if (ok) {
        ok = ort_ok(api, ((FnCreateSession)api[SLOT_CREATE_SESSION])(g_env, model_path, opts, &session));
    }
    free(model_path);
    ((FnRelease)api[SLOT_RELEASE_SESSION_OPTIONS])(opts);
    if (!ok || !session) return NULL;

    InkOrtSession *s = (InkOrtSession *)calloc(1, sizeof(InkOrtSession));
    if (!s) {
        ((FnRelease)api[SLOT_RELEASE_SESSION])(session);
        return NULL;
    }
    s->api = api;
    s->session = session;

    size_t n_in = 0, n_out = 0;
    if (!ort_ok(api, ((FnSessionCount)api[SLOT_SESSION_GET_INPUT_COUNT])(session, &n_in))
        || !ort_ok(api, ((FnSessionCount)api[SLOT_SESSION_GET_OUTPUT_COUNT])(session, &n_out))
        || n_in != 3 || n_out < 1) {
        ink_ort_close(s);
        return NULL;
    }

    if (!ort_ok(api, ((FnGetDefaultAlloc)api[SLOT_GET_ALLOCATOR_DEFAULT])(&s->alloc))) {
        ink_ort_close(s);
        return NULL;
    }
    for (size_t i = 0; i < 3; i++) {
        if (!ort_ok(api, ((FnSessionName)api[SLOT_SESSION_GET_INPUT_NAME])(session, i, s->alloc, &s->in_names[i]))) {
            ink_ort_close(s);
            return NULL;
        }
    }
    if (!ort_ok(api, ((FnSessionName)api[SLOT_SESSION_GET_OUTPUT_NAME])(session, 0, s->alloc, &s->out_name))) {
        ink_ort_close(s);
        return NULL;
    }
    /* OrtArenaAllocator = 1, OrtMemTypeDefault = 0 */
    if (!ort_ok(api, ((FnCreateCpuMemInfo)api[SLOT_CREATE_CPU_MEMORY_INFO])(1, 0, &s->mem_info))) {
        ink_ort_close(s);
        return NULL;
    }
    if (!ort_ok(api, ((FnCreateRunOptions)api[SLOT_CREATE_RUN_OPTIONS])(&s->run_opts))
        || !ort_ok(api, ((FnAddRunConfig)api[SLOT_ADD_RUN_CONFIG_ENTRY])(s->run_opts, "memory.enable_memory_arena_shrinkage", "cpu:0"))) {
        ink_ort_close(s);
        return NULL;
    }
    return s;
}

void *ink_ort_open(const uint8_t *path_bytes, size_t path_len) {
    pthread_mutex_lock(&g_busy);
    void *s = open_session(path_bytes, path_len);
    pthread_mutex_unlock(&g_busy);
    return s;
}

/* A take nobody is waiting for any more ends within a layer, so the next one can start. One thread
 * runs takes; any thread may stop them. Until it is called with 0, new takes fail at once. */
static pthread_mutex_t g_stop_lock = PTHREAD_MUTEX_INITIALIZER;
static int g_stopped = 0;
static InkOrtSession *g_running = NULL;

void ink_ort_stop(int32_t stop) {
    pthread_mutex_lock(&g_stop_lock);
    g_stopped = stop != 0;
    if (g_stopped && g_running) {
        (void)ort_ok(g_running->api, ((FnRunOpt)g_running->api[SLOT_RUN_OPTIONS_SET_TERMINATE])(g_running->run_opts));
    }
    pthread_mutex_unlock(&g_stop_lock);
}

/* The app is about to exit. A running take ends within milliseconds; a model being loaded, within
 * a third of a second. Whatever asks for the voice after this waits for the end. */
void ink_ort_quit(void) {
    static atomic_flag asked = ATOMIC_FLAG_INIT;
    if (atomic_flag_test_and_set(&asked)) return; /* A second notice would wait on itself. */
    ink_ort_stop(1);
    pthread_mutex_lock(&g_busy);
}

static int run_begins(InkOrtSession *s) {
    pthread_mutex_lock(&g_stop_lock);
    int ok = !g_stopped && ort_ok(s->api, ((FnRunOpt)s->api[SLOT_RUN_OPTIONS_UNSET_TERMINATE])(s->run_opts));
    if (ok) g_running = s;
    pthread_mutex_unlock(&g_stop_lock);
    return ok;
}

static void run_ends(void) {
    pthread_mutex_lock(&g_stop_lock);
    g_running = NULL;
    pthread_mutex_unlock(&g_stop_lock);
}

int64_t ink_ort_run(void *handle, const int64_t *ids, size_t ids_len,
                    const float *style, size_t style_len, float speed,
                    uint64_t *out_buf, size_t out_buf_len) {
    if (!handle || !ids || ids_len == 0 || !style || style_len != 256 || !out_buf || out_buf_len < 1) {
        return -1;
    }
    out_buf[0] = 0;
    InkOrtSession *s = (InkOrtSession *)handle;
    const void *const *api = s->api;
    FnCreateTensor mk_tensor = (FnCreateTensor)api[SLOT_CREATE_TENSOR_WITH_DATA];
    FnRelease rel_val = (FnRelease)api[SLOT_RELEASE_VALUE];

    OrtValue *in_vals[3] = { NULL, NULL, NULL };
    OrtValue *out_val = NULL;
    int64_t ids_shape[2] = { 1, (int64_t)ids_len };
    int64_t style_shape[2] = { 1, 256 };
    int64_t speed_shape[1] = { 1 };
    float speed_val = speed;

    /* ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64 = 7, FLOAT = 1 */
    int ok = ort_ok(api, mk_tensor(s->mem_info, (void *)ids, ids_len * sizeof(int64_t), ids_shape, 2, 7, &in_vals[0]))
          && ort_ok(api, mk_tensor(s->mem_info, (void *)style, 256 * sizeof(float), style_shape, 2, 1, &in_vals[1]))
          && ort_ok(api, mk_tensor(s->mem_info, (void *)&speed_val, sizeof(float), speed_shape, 1, 1, &in_vals[2]));

    pthread_mutex_lock(&g_busy);
    if (ok) ok = run_begins(s);
    if (ok) {
        const char *in_names[3] = { s->in_names[0], s->in_names[1], s->in_names[2] };
        const char *out_names[1] = { s->out_name };
        ok = ort_ok(api, ((FnRun)api[SLOT_RUN])(s->session, s->run_opts, in_names,
                                                (const OrtValue *const *)in_vals, 3,
                                                out_names, 1, &out_val));
        run_ends();
    }
    pthread_mutex_unlock(&g_busy);

    int64_t count_out = -1;
    if (ok && out_val) {
        OrtTensorTypeAndShapeInfo *info = NULL;
        int elem_type = 0;
        size_t count = 0;
        void *data = NULL;
        if (ort_ok(api, ((FnGetTensorTypeAndShape)api[SLOT_GET_TENSOR_TYPE_AND_SHAPE])(out_val, &info))
            && ort_ok(api, ((FnGetTensorElemType)api[SLOT_GET_TENSOR_ELEMENT_TYPE])(info, &elem_type))
            && elem_type == 1
            && ort_ok(api, ((FnGetTensorElemCount)api[SLOT_GET_TENSOR_SHAPE_ELEMENT_COUNT])(info, &count))
            && count > 0 && count <= (size_t)24000 * 600
            && ort_ok(api, ((FnGetTensorData)api[SLOT_GET_TENSOR_MUTABLE_DATA])(out_val, &data))
            && data != NULL) {
            float *copy = (float *)malloc(count * sizeof(float));
            if (copy) {
                memcpy(copy, data, count * sizeof(float));
                out_buf[0] = (uint64_t)(uintptr_t)copy;
                count_out = (int64_t)count;
            }
        }
        if (info) ((FnRelease)api[SLOT_RELEASE_TENSOR_TYPE_AND_SHAPE_INFO])(info);
    }

    if (out_val) rel_val(out_val);
    for (int i = 0; i < 3; i++) {
        if (in_vals[i]) rel_val(in_vals[i]);
    }
    return count_out;
}

void ink_ort_copy_and_free(uint64_t buf_bits, float *dst, size_t len) {
    float *src = (float *)(uintptr_t)buf_bits;
    if (!src) return;
    if (dst && len > 0) {
        memcpy(dst, src, len * sizeof(float));
    }
    free(src);
}
