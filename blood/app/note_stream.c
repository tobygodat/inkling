#include <TargetConditionals.h>
#include <stdbool.h>
#include <stdint.h>

typedef void (*InkNoteEvents)(void *, void *, bool);

#if TARGET_OS_OSX
#include <CoreServices/CoreServices.h>

typedef struct {
    CFTypeRef root;
    InkNoteEvents events;
} InkNoteWatch;

static void release_watch(const void *info) {
    const InkNoteWatch *watch = info;
    CFRelease(watch->root);
    free((void *)watch);
}

static void changed(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    InkNoteWatch *watch = info;
    const unsigned int gap = kFSEventStreamEventFlagMustScanSubDirs |
        kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUserDropped |
        kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped |
        kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagItemIsDir;
    bool rescan = count > 32;
    for (size_t i = 0; i < count && !rescan; i++) rescan = (flags[i] & gap) != 0;
    watch->events((void *)watch->root, paths, rescan);
}

void *ink_note_watch(void *root, void *path, InkNoteEvents events) {
    InkNoteWatch *watch = malloc(sizeof(*watch));
    if (!watch) return NULL;
    *watch = (InkNoteWatch){ CFRetain(root), events };
    FSEventStreamContext context = { .info = watch, .release = release_watch };
    CFArrayRef paths = CFArrayCreate(NULL, (const void **)&path, 1, &kCFTypeArrayCallBacks);
    FSEventStreamRef stream = FSEventStreamCreate(NULL, changed, &context, paths,
        kFSEventStreamEventIdSinceNow, .05, kFSEventStreamCreateFlagUseCFTypes |
        kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer |
        kFSEventStreamCreateFlagWatchRoot);
    CFRelease(paths);
    if (!stream) {
        release_watch(watch);
        return NULL;
    }
    FSEventStreamSetDispatchQueue(stream, dispatch_get_main_queue());
    if (FSEventStreamStart(stream)) return stream;
    FSEventStreamInvalidate(stream);
    FSEventStreamRelease(stream);
    return NULL;
}

void ink_note_stop(void *stream) {
    FSEventStreamStop(stream);
    FSEventStreamInvalidate(stream);
    FSEventStreamRelease(stream);
}
#else
void *ink_note_watch(void *root, void *path, InkNoteEvents events) { return 0; }
void ink_note_stop(void *stream) {}
#endif
