// Loaded only by pace.sh into a simulator build of either app, Blood or Swift. Touches the screen
// where a finger would and times every turn of the main run loop: how long it was held, and how
// much of that was its own work, which a busy Mac changes far less.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <sys/sysctl.h>
#import <time.h>

typedef struct { double at, held, cpu; } Turn;
static Turn turns[200000];
static volatile int count;
static double woke, woke_cpu, born;
static int counted[200000];
static volatile BOOL launching = YES, waiting;
static volatile double shown;
static FILE *out;

static double now(void) { return CACurrentMediaTime()*1000; }
static double cpu(void) { struct timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t); return t.tv_sec*1e3+t.tv_nsec/1e6; }
static double footprint(void) {
    task_vm_info_data_t info; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&n);
    return info.phys_footprint/1048576.0;
}
static UIWindow *window(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class])
        for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) return w;
    return nil;
}
static int drawn(CALayer *l) {
    if (l.hidden || l.opacity==0) return 0;
    int n = l.contents!=nil;
    for (CALayer *c in l.sublayers) n += drawn(c);
    return n;
}
static void every(UIView *v, void (^use)(UIView *)) {
    if (v.hidden || v.alpha<0.01) return;
    use(v);
    for (UIView *c in v.subviews) every(c,use);
}
// The largest scroll view on screen, or the page's text alone.
static UIScrollView *scroller(BOOL page) {
    __block UIScrollView *best = nil;
    UIWindow *w = window();
    every(w,^(UIView *v) {
        if (![v isKindOfClass:UIScrollView.class] || (page && ![v isKindOfClass:UITextView.class])) return;
        CGRect r = CGRectIntersection([v convertRect:v.bounds toView:w],w.bounds);
        if (r.size.height<300 || r.size.width<200) return;
        if (page && ((UITextView *)v).textStorage.length<200) return;
        if (!best || [v isKindOfClass:UITextView.class] || v.bounds.size.height>best.bounds.size.height) best = (UIScrollView *)v;
    });
    return best;
}

static void watch(CFRunLoopObserverRef o, CFRunLoopActivity what, void *x) {
    if (what==kCFRunLoopBeforeWaiting && woke>0 && count<200000) {
        turns[count] = (Turn){ woke, now()-woke, cpu()-woke_cpu };
        if (launching) counted[count] = drawn(window().layer);
        count++;
        if (waiting && scroller(YES)) { shown = now(); waiting = NO; }
    }
    woke = now(); woke_cpu = cpu();
}

typedef CFTypeRef (*Digitizer)(CFAllocatorRef,uint64_t,uint32_t,uint32_t,uint32_t,uint32_t,uint32_t,double,double,double,double,double,Boolean,Boolean,uint32_t);
typedef CFTypeRef (*DigitizerFinger)(CFAllocatorRef,uint64_t,uint32_t,uint32_t,uint32_t,double,double,double,double,double,double,double,double,double,double,Boolean,Boolean,uint32_t);
#define SEND(type,o,s,...) ((type)objc_msgSend)(o,NSSelectorFromString(s),##__VA_ARGS__)
static UITouch *finger;
static void touch(CGPoint p, UITouchPhase phase) {
    UIWindow *w = window();
    if (phase==UITouchPhaseBegan) {
        finger = [UITouch new];
        SEND(void (*)(id,SEL,id),finger,@"setWindow:",w);
        SEND(void (*)(id,SEL,NSUInteger),finger,@"setTapCount:",1);
        SEND(void (*)(id,SEL,CGPoint,BOOL),finger,@"_setLocationInWindow:resetPrevious:",p,YES);
        SEND(void (*)(id,SEL,id),finger,@"setView:",[w hitTest:p withEvent:nil]);
        if ([finger respondsToSelector:NSSelectorFromString(@"_setIsFirstTouchForView:")]) SEND(void (*)(id,SEL,BOOL),finger,@"_setIsFirstTouchForView:",YES);
    } else SEND(void (*)(id,SEL,CGPoint,BOOL),finger,@"_setLocationInWindow:resetPrevious:",p,NO);
    SEND(void (*)(id,SEL,NSInteger),finger,@"setPhase:",phase);
    SEND(void (*)(id,SEL,double),finger,@"setTimestamp:",NSProcessInfo.processInfo.systemUptime);
    void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit",RTLD_LAZY);
    Digitizer hand = dlsym(kit,"IOHIDEventCreateDigitizerEvent");
    DigitizerFinger one = dlsym(kit,"IOHIDEventCreateDigitizerFingerEventWithQuality");
    void (*append)(CFTypeRef,CFTypeRef,uint32_t) = dlsym(kit,"IOHIDEventAppendEvent");
    BOOL down = phase!=UITouchPhaseEnded;
    CFTypeRef whole = hand(0,mach_absolute_time(),3,0,0,2,0,0,0,0,0,0,0,down,0);
    CFTypeRef tip = one(0,mach_absolute_time(),1,2,phase==UITouchPhaseMoved ? 4 : 3,p.x,p.y,0,0,0,5,5,1,1,1,down,down,0);
    append(whole,tip,0);
    SEND(void (*)(id,SEL,CFTypeRef),finger,@"_setHidEvent:",tip);
    UIEvent *e = SEND(id (*)(id,SEL),UIApplication.sharedApplication,@"_touchesEvent");
    SEND(void (*)(id,SEL),e,@"_clearTouches");
    SEND(void (*)(id,SEL,CFTypeRef),e,@"_setHIDEvent:",whole);
    SEND(void (*)(id,SEL,id,BOOL),e,@"_addTouch:forDelayedDelivery:",finger,NO);
    [UIApplication.sharedApplication sendEvent:e];
    CFRelease(tip); CFRelease(whole);
}
// SwiftUI ignores these touches, so press what VoiceOver would press there.
static id element(id o, CGPoint p, int depth) {
    if (depth>40 || ([o isKindOfClass:UIView.class] && ([o isHidden] || [o alpha]<0.01))) return nil;
    NSMutableArray *kids = [NSMutableArray array];
    if ([o accessibilityElements]) [kids addObjectsFromArray:[o accessibilityElements]];
    else { NSInteger n = [o accessibilityElementCount]; if (n!=NSNotFound) for (NSInteger i = 0; i<MIN(n,300); i++) { id k = [o accessibilityElementAtIndex:i]; if (k) [kids addObject:k]; } }
    if ([o isKindOfClass:UIView.class]) [kids addObjectsFromArray:[o subviews]];
    for (id k in kids.reverseObjectEnumerator) { id found = element(k,p,depth+1); if (found) return found; }
    return [o isAccessibilityElement] && CGRectContainsPoint([o accessibilityFrame],p) ? o : nil;
}
static void (^speak)(int);
static BOOL swift(void) { return !NSClassFromString(@"InkShell"); }
static void on_main(void (^work)(void)) { dispatch_sync(dispatch_get_main_queue(),work); }
static void rest(double ms) { usleep(ms*1000); }

// What the main thread did since then: longest hold, longest and second longest work, all its work,
// and how many turns were over a 120 Hz frame.
static void report(NSString *name, int from, double since, double seen) {
    double held = 0, first = 0, second = 0, all = 0; int over = 0;
    for (int i = from; i<count; i++) {
        double c = turns[i].cpu;
        held = MAX(held,turns[i].held); all += c;
        if (c>first) { second = first; first = c; } else second = MAX(second,c);
        over += c>8.33;
    }
    fprintf(out,"%s\t%.2f\t%.2f\t%.2f\t%.2f\t%d\t%.1f\t%.1f\n",name.UTF8String,held,first,second,all,over,seen>0 ? seen-since : -1,footprint());
    fflush(out);
}
static void tap(NSString *name, CGPoint p, double settle, BOOL page) {
    BOOL ask = !swift() && [name hasPrefix:@"ask-"];
    if (ask) {
        CGPoint inbox = CGPointMake(80,809);
        on_main(^{ touch(inbox,UITouchPhaseBegan); });
        rest(850);
        on_main(^{ touch(inbox,UITouchPhaseEnded); });
        rest(450);
        p = CGPointMake(90,706);
    }
    __block id press = nil;
    on_main(^{ if (swift()) press = element(window(),p,0); else touch(p,UITouchPhaseBegan); });
    if (swift() && !press) fprintf(out,"# nothing to press for %s\n",name.UTF8String);
    rest(60);
    __block int from; __block double since;
    on_main(^{ from = count; since = now(); shown = 0; waiting = page; if (swift()) [press accessibilityActivate]; else touch(p,UITouchPhaseEnded); });
    rest(settle);
    on_main(^{ waiting = NO; });
    if (ask) {
        __block BOOL open = NO;
        on_main(^{ every(window(), ^(UIView *v) { if ([v.accessibilityIdentifier isEqual:@"ask-field"]) open = YES; }); });
        if (!open) { fprintf(out,"# did not open Ask for %s\n",name.UTF8String); return; }
    }
    if (name) report(name,from,since,shown);
}

@interface Glide : NSObject { @public UIScrollView *view; double step; int left; dispatch_semaphore_t done; }
@end
@implementation Glide
- (void)step:(CADisplayLink *)link {
    double top = -view.adjustedContentInset.top, foot = MAX(top,view.contentSize.height-view.bounds.size.height+view.adjustedContentInset.bottom);
    double y = MIN(foot,MAX(top,view.contentOffset.y+step));
    if (left--<=0) { [link invalidate]; dispatch_semaphore_signal(done); return; }
    view.contentOffset = CGPointMake(view.contentOffset.x,y);
}
@end
static void scroll(NSString *name, double step, int frames) {
    Glide *g = [Glide new];
    __block int from; __block double y;
    on_main(^{ g->view = scroller(NO); });
    if (!g->view) return;
    on_main(^{
        g->view = scroller(NO); g->step = step; g->left = frames; g->done = dispatch_semaphore_create(0);
        from = count; y = g->view.contentOffset.y;
        [[CADisplayLink displayLinkWithTarget:g selector:@selector(step:)] addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    });
    dispatch_semaphore_wait(g->done,DISPATCH_TIME_FOREVER);
    rest(30);
    __block double went;
    on_main(^{ went = g->view.contentOffset.y-y; });
    if (name) report(name,from,0,0);
    if (fabs(went)<fabs(step)*frames*0.5) fprintf(out,"# %s went only %.0f of %.0f\n",name.UTF8String,went,step*frames);
}

static void run(void) {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    out = fopen([env[@"PACE_OUT"] UTF8String],"a");
    rest(2500);
    launching = NO;
    __block int last = 0;
    on_main(^{ last = count; });
    int most = 0, i = 0;
    for (int k = 0; k<last; k++) most = MAX(most,counted[k]);
    while (i<last && counted[i]<most*0.9) i++;
    double work = 0, worst = 0;
    for (int k = 0; k<=i && k<last; k++) { work += turns[k].cpu; worst = MAX(worst,turns[k].cpu); }
    fprintf(out,"launch\t%.2f\t%.2f\t0\t%.2f\t0\t%.1f\t%.1f\n",worst,worst,work,turns[i].at+turns[i].held-born,footprint());
    fflush(out);
    if (swift()) { on_main(^{ speak(1); }); rest(1000); }
    // A script is words apart: tap:NAME:x,y:settle  page:NAME:x,y:settle  scroll:NAME:step:frames  still:NAME:ms  rest:ms
    // warn:-:ms is a memory warning, and away:-:ms the app put away and brought back.
    for (NSString *word in [env[@"PACE_SCRIPT"] componentsSeparatedByString:@" "]) {
        NSArray *p = [word componentsSeparatedByString:@":"];
        if (p.count<2) continue;
        NSString *name = [p[1] length] && ![p[1] isEqual:@"-"] ? p[1] : nil;
        if ([p[0] isEqual:@"rest"]) rest([p[1] doubleValue]);
        else if ([p[0] isEqual:@"still"]) { int from = count; rest([p[2] doubleValue]); report(name,from,0,0); }
        else if ([p[0] isEqual:@"warn"]) { on_main(^{ SEND(void (*)(id,SEL),UIApplication.sharedApplication,@"_performMemoryWarning"); }); rest([p[2] doubleValue]); }
        else if ([p[0] isEqual:@"away"]) {
            NSNotificationCenter *c = NSNotificationCenter.defaultCenter; UIApplication *me = UIApplication.sharedApplication;
            on_main(^{ [c postNotificationName:UIApplicationWillResignActiveNotification object:me]; [c postNotificationName:UIApplicationDidEnterBackgroundNotification object:me]; });
            rest([p[2] doubleValue]);
            on_main(^{ [c postNotificationName:UIApplicationWillEnterForegroundNotification object:me]; [c postNotificationName:UIApplicationDidBecomeActiveNotification object:me]; });
        }
        else if ([p[0] isEqual:@"scroll"]) scroll(name,[p[2] doubleValue],[p[3] intValue]);
        else {
            NSArray *xy = [p[2] componentsSeparatedByString:@","];
            tap(name,CGPointMake([xy[0] doubleValue],[xy[1] doubleValue]),[p[3] doubleValue],[p[0] isEqual:@"page"]);
        }
    }
    fprintf(out,"end\t0\t0\t0\t0\t0\t0\t%.1f\n",footprint());
    fclose(out);
    if (swift()) on_main(^{ speak(0); });
    if (!env[@"PACE_STAY"]) _exit(0);
}

__attribute__((constructor)) static void begin(void) {
    struct kinfo_proc me; size_t n = sizeof me; int mib[4] = { CTL_KERN,KERN_PROC,KERN_PROC_PID,getpid() };
    sysctl(mib,4,&me,&n,0,0);
    struct timeval t; gettimeofday(&t,0);
    born = now()-((t.tv_sec-me.kp_proc.p_starttime.tv_sec)*1e3+(t.tv_usec-me.kp_proc.p_starttime.tv_usec)/1e3);
    if (!getenv("PACE_OUT")) return;
    woke = now(); woke_cpu = cpu();
    CFRunLoopAddObserver(CFRunLoopGetMain(),CFRunLoopObserverCreate(0,kCFRunLoopAfterWaiting,true,LONG_MIN,watch,0),kCFRunLoopCommonModes);
    CFRunLoopAddObserver(CFRunLoopGetMain(),CFRunLoopObserverCreate(0,kCFRunLoopBeforeWaiting,true,LONG_MAX,watch,0),kCFRunLoopCommonModes);
    void *ax = dlopen("/usr/lib/libAccessibility.dylib",RTLD_LAZY);
    void (*on)(int) = dlsym(ax,"_AXSSetAutomationEnabled"), (*app)(int) = dlsym(ax,"_AXSApplicationAccessibilitySetEnabled");
    // It costs a launch time of its own and outlives the app, so it comes on after and goes off again.
    speak = ^(int yes) { on(yes); app(yes); };
    [NSThread detachNewThreadWithBlock:^{ run(); }];
}
