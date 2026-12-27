// Loaded only by races.sh into a snapshot build, on the Mac or an iPhone simulator. Opens the demo
// library's pages one after another, off screen. RACES_LATE=1 holds the main thread's next use of a page's
// job until the worker is filling it, which is what a busy Mac does by chance. On the iPhone
// it lays the list out again at that moment, as a finished sync does. RACES_LATE=0 leaves the timing alone.
#import <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#else
#import <AppKit/AppKit.h>
#endif
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static double now(void) { return CACurrentMediaTime()*1000; }
static _Atomic(int) filling;
static int held, met;
#if TARGET_OS_IPHONE
static UIView *root;
static NSMutableDictionary *db;
#endif

#if __has_feature(thread_sanitizer)
#import <execinfo.h>
// The app is built without the sanitizer, which drops a clash it has no callers for. This gives it them.
extern void __tsan_func_entry(void *); extern void __tsan_func_exit(void);
#define ENTER void *pc[14]; int n = backtrace(pc,14); for (int i = n-1; i>=1; i--) __tsan_func_entry(pc[i])
#define LEAVE for (int i = n-1; i>=1; i--) __tsan_func_exit()
__attribute__((constructor,no_sanitize("thread"),disable_sanitizer_instrumentation)) static void callers(void) {
    @autoreleasepool {
        Class c = object_getClass([NSMutableDictionary dictionary]);
        SEL get = @selector(objectForKey:), put = @selector(setObject:forKey:), drop = @selector(removeObjectForKey:);
        void *(*got)(id,SEL,void *) = (void *)class_getMethodImplementation(c,get);
        void (*puts)(id,SEL,void *,void *) = (void *)class_getMethodImplementation(c,put);
        void (*drops)(id,SEL,void *) = (void *)class_getMethodImplementation(c,drop);
        method_setImplementation(class_getInstanceMethod(c,get),imp_implementationWithBlock(^void *(__unsafe_unretained id d, void *k) { ENTER; void *r = got(d,get,k); LEAVE; return r; }));
        method_setImplementation(class_getInstanceMethod(c,put),imp_implementationWithBlock(^(__unsafe_unretained id d, void *v, void *k) { ENTER; puts(d,put,v,k); LEAVE; }));
        method_setImplementation(class_getInstanceMethod(c,drop),imp_implementationWithBlock(^(__unsafe_unretained id d, void *k) { ENTER; drops(d,drop,k); LEAVE; }));
    }
}
#endif

// Hold the main thread until the worker is in the middle of filling a page.
static void late(void) {
    held++;
    atomic_store(&filling,0);
    double end = now()+250;
    while (!atomic_load(&filling) && now()<end) {}
    if (atomic_load(&filling)) met++;
}

static void instrument(void) {
    Class c = object_getClass([NSMutableDictionary dictionary]);
    SEL s = @selector(setObject:forKey:);
    Method m = class_getInstanceMethod(c,s);
    void (*old)(id,SEL,id,id) = (void (*)(id,SEL,id,id))method_getImplementation(m);
    method_setImplementation(m,imp_implementationWithBlock(^(__unsafe_unretained id d, __unsafe_unretained id v, __unsafe_unretained id k) {
        if ([k isKindOfClass:NSString.class]) {
            if (!NSThread.isMainThread) {
                if ([k hasPrefix:@"reader.start"]) atomic_store(&filling,1);
#if TARGET_OS_IPHONE
                // The list is laid out again while the worker fills the page it is waiting for.
                if ([k isEqualToString:@"reader.start0"]) {
                    dispatch_async(dispatch_get_main_queue(),^{ held++; db[@"layoutWidth"] = @0; [root setNeedsLayout]; [root layoutIfNeeded]; });
                    usleep(3000);
                }
#endif
            }
            else if ([k isEqualToString:@"reader.since"]) late();
        }
        old(d,s,v,k);
    }));
}

#if TARGET_OS_IPHONE
static UIView *shell(UIView *v) {
    if ([v isKindOfClass:NSClassFromString(@"InkShell")]) return v;
    for (UIView *c in v.subviews) { UIView *found = shell(c); if (found) return found; }
    return nil;
}
static void act(NSInteger tag) {
    dispatch_sync(dispatch_get_main_queue(),^{ UIButton *b = [UIButton new]; b.tag = tag; ((void (*)(id,SEL,id))objc_msgSend)(root,sel_registerName("act:"),b); });
}
static BOOL wait_for(BOOL (^there)(void)) {
    double end = now()+5000;
    for (;;) {
        __block BOOL yes;
        dispatch_sync(dispatch_get_main_queue(),^{ yes = there(); });
        if (yes || now()>end) return yes;
        usleep(4000);
    }
}
// Every third page comes from Browse, which sets it ahead of time, as the first row of a list does.
static void run(void) {
    NSInteger opens = [NSProcessInfo.processInfo.environment[@"RACES_OPENS"] integerValue], missed = 0;
    sleep(4);
    dispatch_sync(dispatch_get_main_queue(),^{
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)s).windows) root = root ?: shell(w);
        db = objc_getAssociatedObject(root,sel_registerName("inkStore"));
        if ([NSProcessInfo.processInfo.environment[@"RACES_LATE"] integerValue]) instrument();
    });
    BOOL (^open)(void) = ^{ return (BOOL)([db[@"page"] doubleValue]==1 && db[@"reader.ticket"] && db[@"reader.model"][@"reader.ticket"]==db[@"reader.ticket"]); };
    BOOL (^shut)(void) = ^{ return (BOOL)([db[@"page"] doubleValue]==0 && [db[@"slide"] doubleValue]==0); };
    for (NSInteger i = 0; i<opens; i++) @autoreleasepool {
        BOOL browse = i%3==2;
        if (browse) { act(1); act(130); usleep(i%2 ? 600000 : 20000); act(133); }
        else {
            act(1+(i/6)%2);
            __block NSInteger rows;
            dispatch_sync(dispatch_get_main_queue(),^{ rows = [db[[NSString stringWithFormat:@"items%d",[db[@"tab"] intValue]]] count]; });
            act(1000+i%MAX(rows,1));
        }
        if (!wait_for(open)) missed++;
        act(20);
        if (!wait_for(shut)) missed++;
        if (browse) { act(131); usleep(400000); }
        if (i%10==9) { fprintf(stderr,"%ld opened\n",(long)i+1); }
    }
    fprintf(stderr,"done %ld opened, %ld never came, laid out %d times while a page was filled\n",(long)opens,(long)missed,held);
    _exit(missed ? 3 : 0);
}
__attribute__((constructor)) static void begin(void) {
    if (getenv("RACES_OPENS")) [NSThread detachNewThreadWithBlock:^{ run(); }];
}
#else
@interface InkFilm : NSObject
@end
@implementation InkFilm
+ (void)run:(NSMutableDictionary *)db {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSInteger opens = [env[@"RACES_OPENS"] integerValue];
    NSView *root = [db[@"panel"] window].contentView, *frame = root.superview;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    db[@"film.live"] = @1;
    if ([env[@"RACES_LATE"] integerValue]) instrument();
    void (^act)(NSInteger) = ^(NSInteger tag) { NSButton *b = [NSButton new]; b.tag = tag; [NSApp sendAction:@selector(act:) to:root from:b]; };
    BOOL (^there)(NSDictionary *) = ^BOOL(NSDictionary *item) {
        return !db[@"reader.ahead"] && db[@"reader.item"]==item && db[@"reader.ticket"] && db[@"reader.model"][@"reader.ticket"]==db[@"reader.ticket"];
    };
    NSInteger missed = 0;
    for (NSInteger i = 0; i<opens; i++) @autoreleasepool {
        // Two lists in turn, so that no page is ever the one already open.
        if (i%20==0) act(1+(i/20)%2);
        NSArray *items = db[[NSString stringWithFormat:@"items%d",[db[@"tab"] intValue]]];
        NSInteger row = i%items.count;
        act(1000+row);
        double end = now()+3000;
        while (!there(items[row]) && now()<end) {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
            [frame layoutSubtreeIfNeeded];
        }
        if (!there(items[row])) missed++;
        if (i%100==99) { printf("%ld opened\n",(long)i+1); fflush(stdout); }
    }
    printf("done %ld opened, %ld never came, main held %d times, met the worker %d times\n",(long)opens,(long)missed,held,met);
    fflush(stdout);
    _exit(missed ? 3 : 0);
}
@end
#endif
