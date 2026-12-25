// Loaded only by film.sh with INKLING_DELIGHT_ACCESS=1, into the simulator app. When the tour asks,
// it writes what VoiceOver would land on, in its order, with what XCUITest leaves out: headings,
// hints, row actions, adjustable controls and what the app has announced since the last screen.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

static NSMutableString *said;
static NSString *folder;

static NSString *one(id v) {
    NSString *s = [v isKindOfClass:NSAttributedString.class] ? [v string] : [v isKindOfClass:NSString.class] ? v : v ? [v description] : @"";
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"⏎"];
    return s.length > 160 ? [[s substringToIndex:160] stringByAppendingString:@"…"] : s;
}

static void posted(UIAccessibilityNotifications name, id argument) {
    NSString *what = name == UIAccessibilityAnnouncementNotification ? @"say" : name == UIAccessibilityScreenChangedNotification ? @"screen" : name == UIAccessibilityLayoutChangedNotification ? @"layout" : nil;
    if (what) {
        NSString *to = [argument isKindOfClass:NSString.class] || !argument ? one(argument) : [NSString stringWithFormat:@"%@ %@ “%@”",[argument class],[argument respondsToSelector:@selector(accessibilityIdentifier)] ? [argument accessibilityIdentifier] : @"",one([argument accessibilityLabel])];
        @synchronized (said) { [said appendFormat:@"! %@ %@\n",what,to]; }
    }
    UIAccessibilityPostNotification(name, argument);
}
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *new, *old; } swap = {(const void *)posted, (const void *)UIAccessibilityPostNotification};

static void line(NSMutableString *out, NSObject *e) {
    static const struct { UIAccessibilityTraits bit; const char *name; } *names;
    static struct { UIAccessibilityTraits bit; const char *name; } table[18];
    if (!names) {
        int n = 0;
#define T(t, s) table[n].bit = t; table[n++].name = s;
        T(UIAccessibilityTraitButton,"button") T(UIAccessibilityTraitLink,"link") T(UIAccessibilityTraitHeader,"heading") T(UIAccessibilityTraitSelected,"selected")
        T(UIAccessibilityTraitNotEnabled,"off") T(UIAccessibilityTraitAdjustable,"adjustable") T(UIAccessibilityTraitImage,"image") T(UIAccessibilityTraitStaticText,"text")
        T(UIAccessibilityTraitSearchField,"search") T(UIAccessibilityTraitUpdatesFrequently,"updates") T(UIAccessibilityTraitTabBar,"tabbar") T(UIAccessibilityTraitToggleButton,"toggle")
        T(UIAccessibilityTraitAllowsDirectInteraction,"direct") T(UIAccessibilityTraitCausesPageTurn,"pages") T(UIAccessibilityTraitSummaryElement,"summary") T(1ull<<18,"field") T(1ull<<27,"back")
        names = table;
    }
    UIAccessibilityTraits traits = e.accessibilityTraits;
    NSMutableArray *kinds = [NSMutableArray new];
    for (int i = 0; i < 18 && table[i].name; i++) if (traits & table[i].bit) [kinds addObject:@(table[i].name)];
    CGRect r = e.accessibilityFrame;
    NSString *ident = [e respondsToSelector:@selector(accessibilityIdentifier)] ? [(id)e accessibilityIdentifier] : @"";
    [out appendFormat:@"[%@] “%@”",[kinds componentsJoinedByString:@" "],one(e.accessibilityLabel)];
    if (one(e.accessibilityValue).length) [out appendFormat:@" = “%@”",one(e.accessibilityValue)];
    if (e.accessibilityHint.length) [out appendFormat:@" (%@)",e.accessibilityHint];
    if (e.accessibilityCustomActions.count) [out appendFormat:@" {%@}",[[e.accessibilityCustomActions valueForKey:@"name"] componentsJoinedByString:@", "]];
    [out appendFormat:@" #%@ %d,%d %dx%d %@\n",ident ?: @"",(int)r.origin.x,(int)r.origin.y,(int)r.size.width,(int)r.size.height,[e class]];
}

/// UIKit's own walk, the one VoiceOver swipes through.
static void dump(NSString *name) {
    NSMutableString *out = [NSMutableString new];
    @synchronized (said) { [out appendString:said]; [said setString:@""]; }
    id options = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"UIAccessibilityElementTraversalOptions"),NSSelectorFromString(@"defaultVoiceOverOptions"));
    SEL leaves = NSSelectorFromString(@"_accessibilityLeafDescendantsWithOptions:");
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) for (UIWindow *w in scene.windows) {
        if (w.hidden) continue;
        [out appendFormat:@"— %@%@\n",[w class],w.keyWindow ? @" key" : @""];
        for (NSObject *e in ((NSArray *(*)(id, SEL, id))objc_msgSend)(w,leaves,options)) line(out,e);
    }
    [out writeToFile:[folder stringByAppendingPathComponent:[name stringByAppendingString:@".tree"]] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

/// Escape as a hardware keyboard sends it. XCUITest types letters but never delivers this key.
static void escape(void) {
    CFTypeRef (*make)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, Boolean, uint32_t) = dlsym(RTLD_DEFAULT,"IOHIDEventCreateKeyboardEvent");
    if (!make) make = dlsym(dlopen("/System/Library/Frameworks/IOKit.framework/IOKit",RTLD_NOW),"IOHIDEventCreateKeyboardEvent");
    void (*aim)(CFTypeRef, uint32_t, uint8_t, uint8_t, CFStringRef, CFTimeInterval, float) = dlsym(dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices",RTLD_NOW),"BKSHIDEventSetDigitizerInfo");
    UIWindow *key = nil;
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) key = scene.keyWindow ?: key;
    uint32_t context = ((uint32_t (*)(id, SEL))objc_msgSend)(key,NSSelectorFromString(@"_contextId"));
    for (int down = 1; down >= 0; down--) {
        CFTypeRef event = make(NULL,mach_absolute_time(),7,41,down,0);
        aim(event,context,0,0,NULL,0,0);
        ((void (*)(id, SEL, CFTypeRef))objc_msgSend)(UIApplication.sharedApplication,NSSelectorFromString(@"_enqueueHIDEvent:"),event);
        CFRelease(event);
    }
}

__attribute__((constructor)) static void start(void) {
    said = [NSMutableString new];
    folder = NSProcessInfo.processInfo.environment[@"INKLING_ACCESS_DIR"];
    if (!folder) return;
    NSString *ask = [folder stringByAppendingPathComponent:@"ask"];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTimer *t = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
            NSString *name = [NSString stringWithContentsOfFile:ask encoding:NSUTF8StringEncoding error:nil];
            if (!name) return;
            [NSFileManager.defaultManager removeItemAtPath:ask error:nil];
            @try { if ([name isEqual:@"escape"]) escape(); else dump(name); } @catch (NSException *e) { [[e description] writeToFile:[folder stringByAppendingPathComponent:[name stringByAppendingString:@".tree"]] atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
        }];
        [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
    });
}
