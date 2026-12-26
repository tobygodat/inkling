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

void *ink_agent_listen(void *root, void *name, CFMessagePortCallBack callback) {
    CFMessagePortContext context = { .info = root, .retain = CFRetain, .release = CFRelease };
    Boolean unused = false;
    CFMessagePortRef port = CFMessagePortCreateLocal(NULL, name, callback, &context, &unused);
    if (!port || unused) {
        if (port) CFRelease(port);
        return NULL;
    }
    CFMessagePortSetDispatchQueue(port, dispatch_get_main_queue());
    return port;
}

void ink_agent_close(CFMessagePortRef port) {
    CFMessagePortInvalidate(port);
    CFRelease(port);
}

void *ink_agent_request(void *name, void *request) {
    CFMessagePortRef port = CFMessagePortCreateRemote(NULL, name);
    if (!port) return NULL;
    CFDataRef reply = NULL;
    CFMessagePortSendRequest(port, 1, request, 2, 15, kCFRunLoopDefaultMode, &reply);
    CFRelease(port);
    return (void *)reply;
}
#else
void *ink_note_watch(void *root, void *path, InkNoteEvents events) { return 0; }
void ink_note_stop(void *stream) {}
void *ink_agent_listen(void *root, void *name, void *callback) { return 0; }
void ink_agent_close(void *port) {}
void *ink_agent_request(void *name, void *request) { return 0; }
#endif
