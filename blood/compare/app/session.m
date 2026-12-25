// Loaded only by session.sh into the unsigned snapshot build. Presses whatever a person could press,
// in a random order from a seed, types, scrolls, resizes and goes to the background, then leaves in
// the middle of it. AppKit never orders a window on screen, and nothing reaches the real desktop.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <objc/runtime.h>
#import <time.h>

static double now(void) { return CACurrentMediaTime()*1000; }
static double cpu(void) { struct timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t); return t.tv_sec*1e3+t.tv_nsec/1e6; }
static double footprint(void) {
    task_vm_info_data_t info; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&n);
    return info.phys_footprint/1048576.0;
}
static double heap(void) { malloc_statistics_t s; malloc_zone_statistics(NULL,&s); return s.size_in_use/1048576.0; }
static int threads(void) {
    thread_act_array_t list; mach_msg_type_number_t n = 0;
    if (task_threads(mach_task_self(),&list,&n)) return 0;
    for (unsigned i = 0; i<n; i++) mach_port_deallocate(mach_task_self(),list[i]);
    vm_deallocate(mach_task_self(),(vm_address_t)list,n*sizeof *list);
    return n;
}
static uint64_t state;
static uint32_t dice(uint32_t n) { state += 0x9e3779b97f4a7c15ull; uint64_t z = state; z = (z^z>>30)*0xbf58476d1ce4e5b9ull; z = (z^z>>27)*0x94d049bb133111ebull; return n ? (uint32_t)((z^z>>31)%n) : 0; }
static void swap(Class c, SEL s, id block) { method_setImplementation(class_getInstanceMethod(c,s),imp_implementationWithBlock(block)); }
static void every(NSView *v, void (^use)(NSView *)) { if (v.hidden) return; use(v); for (NSView *c in [v.subviews copy]) every(c,use); }
static void display(CALayer *l) { [l displayIfNeeded]; for (CALayer *c in l.sublayers) display(c); }

@interface InkFilm : NSObject
@end
@implementation InkFilm
+ (void)run:(NSMutableDictionary *)db {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSInteger moves = [env[@"SESSION_MOVES"] integerValue];
    state = strtoull([env[@"SESSION_SEED"] UTF8String],NULL,10);
    NSView *root = [db[@"panel"] window].contentView, *frame = root.superview;
    NSWindow *win = root.window;
    db[@"film.live"] = @1;
    // What would leave the app, or wait for a person, is answered here.
    swap(NSWorkspace.class,@selector(openURL:),^BOOL(id w, NSURL *u) { return YES; });
    swap(NSOpenPanel.class,@selector(runModal),^NSInteger(id p) { return NSModalResponseCancel; });
    swap(NSAlert.class,@selector(runModal),^NSInteger(id a) { return dice(2) ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn; });
    swap(NSApplication.class,@selector(isActive),^BOOL(id a) { return YES; });
    swap(NSResponder.class,@selector(noResponderFor:),^(id r, SEL what) {});
    swap(NSMenu.class,@selector(popUpMenuPositioningItem:atLocation:inView:),^BOOL(NSMenu *m, id item, NSPoint p, id v) {
        if (m.numberOfItems && dice(3)) { NSInteger i = dice((uint32_t)m.numberOfItems); if (m.itemArray[i].enabled && m.itemArray[i].action) [m performActionForItemAtIndex:i]; }
        return YES;
    });
    // Nothing may reach the screen or take focus: Settings, sheets, popovers, and the window's own buttons all would.
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    for (NSString *show in @[@"makeKeyAndOrderFront:",@"orderFront:",@"orderBack:",@"orderFrontRegardless",@"makeKeyWindow",@"miniaturize:",@"performMiniaturize:",@"zoom:",@"performZoom:",@"toggleFullScreen:"])
        swap(NSWindow.class,NSSelectorFromString(show),^(id w) {});
    swap(NSWindow.class,@selector(orderWindow:relativeTo:),^(id w, NSWindowOrderingMode m, NSInteger n) {});
    swap(NSWindow.class,@selector(addChildWindow:ordered:),^(id w, id c, NSWindowOrderingMode m) {});
    swap(NSWindow.class,@selector(beginSheet:completionHandler:),^(id w, id s, id then) {});
    swap(NSAlert.class,@selector(beginSheetModalForWindow:completionHandler:),^(id a, id w, id then) {});
    swap(NSPopover.class,@selector(showRelativeToRect:ofView:preferredEdge:),^(id p, NSRect r, id v, NSRectEdge e) {});
    Class theirs = NSClassFromString(@"_NSThemeWidget");
    FILE *log = fopen([env[@"SESSION_LOG"] UTF8String],"w");
    setvbuf(log,NULL,_IOLBF,0);
    void (^act)(id, NSInteger) = ^(id from, NSInteger tag) { [from setTag:tag]; [NSApp sendAction:@selector(act:) to:root from:from]; };
    NSArray *words = @[@"The light came down through the alders. ",@"i dont think ",@"teh ",@"\n\n",@"**bold** and *",@"# ",@"- a\n- b\n",@"```\n",@"[a](",@"👩‍👩‍👧‍👦 ",@"é\u0301",@"\u202eabc\u202c",[NSString stringWithFormat:@"%C",(unichar)0],@"العربية ",@"> ",@"1. ",@"|a|b|\n|-|-|\n"];
    void (^key)(unichar, unsigned short, NSEventModifierFlags) = ^(unichar c, unsigned short code, NSEventModifierFlags f) {
        NSString *s = [NSString stringWithCharacters:&c length:1];
        [win sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:f timestamp:0 windowNumber:win.windowNumber context:nil characters:s charactersIgnoringModifiers:s isARepeat:NO keyCode:code]];
    };
    NSNotificationCenter *centre = NSNotificationCenter.defaultCenter;
    void (^done)(void *) = dlsym(RTLD_DEFAULT,"ink_job_complete") ? ^(void *job) { ((void (*)(void *))dlsym(RTLD_DEFAULT,"ink_job_complete"))(job); } : nil;
    // One move. Returns what it did, for the log and the timings.
    NSString *(^move)(void) = ^NSString *{
        uint32_t k = dice(100);
        if (k<18) { // A row of the list, which opens a book, an article, a PDF or a draft.
            act([NSButton new],1+dice(3));
            NSUInteger n = [db[@"visible"] count];
            if (!n) return @"section";
            act([NSButton new],1000+dice((uint32_t)n));
            return @"open";
        }
        if (k<62) { // Any control on screen, in the page, its popover or Settings.
            NSMutableArray *all = [NSMutableArray array];
            NSView *pop = db[@"reader.popoverView"];
            NSView *from = pop && dice(2) ? pop : dice(6) ? frame : db[@"preferences"];
            every(from,^(NSView *v) { if ([v isKindOfClass:NSControl.class] && ![v isKindOfClass:NSTextField.class] && [(NSControl *)v isEnabled] && [(NSControl *)v action] && [(NSControl *)v target] && ([v tag]!=610 || getenv("SESSION_SYNC")) && ![v isKindOfClass:theirs]) [all addObject:v]; });
            if (!all.count) return @"nothing";
            NSControl *c = all[dice((uint32_t)all.count)];
            NSString *name = [NSString stringWithFormat:@"press %@ #%ld",c.accessibilityIdentifier ?: @"",(long)c.tag];
            fprintf(log,"  %s\n",name.UTF8String);
            [NSApp sendAction:c.action to:c.target from:c];
            return name;
        }
        if (k<66) { NSInteger t[] = {200,201,202,203,204,205,207,794,795,22,23,70,400,612,24,20}; act([NSMenuItem new],t[dice(16)]); return @"menu"; }
        if (k<72) { // Listening, wherever the page is.
            NSInteger t[] = {300,301,302,303,304,305,306}; act([NSButton new],t[dice(7)]); return @"listen";
        }
        if (k<77) { // A question, sent, and perhaps left before its answer.
            if ([db[@"asking"] doubleValue]==0) act([NSButton new],500);
            id f = db[@"ask.field"];
            NSString *q = words[dice((uint32_t)words.count)];
            if ([f isKindOfClass:NSTextView.class]) { [f setString:q]; [centre postNotificationName:NSTextDidChangeNotification object:f]; } else { [f setStringValue:q]; [centre postNotificationName:NSControlTextDidChangeNotification object:f]; }
            act([NSButton new],502);
            return @"ask";
        }
        if (k<84) { // Type in the draft, anywhere in it, over any selection.
            if ([db[@"tab"] intValue]!=2) return @"nothing";
            NSTextView *v = db[@"writer.editor"];
            if (v.hiddenOrHasHiddenAncestor || !v.editable) return @"nothing";
            [win makeFirstResponder:v];
            NSUInteger n = v.string.length, at = dice((uint32_t)n+1);
            NSRange r = n ? [v.string rangeOfComposedCharacterSequencesForRange:NSMakeRange(MIN(at,n-1),dice(4) ? 0 : MIN(n-MIN(at,n-1),dice(200)))] : NSMakeRange(0,0);
            if (dice(5)==0) { [win tryToPerform:@selector(undo:) with:nil]; return @"undo"; }
            [v insertText:words[dice((uint32_t)words.count)] replacementRange:r];
            return @"type";
        }
        if (k<90) { // Scroll the page or the list a long way.
            NSMutableArray *all = [NSMutableArray array];
            every(frame,^(NSView *v) { if ([v isKindOfClass:NSScrollView.class]) [all addObject:v]; });
            if (!all.count) return @"nothing";
            NSScrollView *s = all[dice((uint32_t)all.count)];
            [centre postNotificationName:NSScrollViewWillStartLiveScrollNotification object:s];
            NSRect to = s.contentView.bounds; to.origin.y += (double)dice(12000)-6000;
            [s.contentView scrollToPoint:[s.contentView constrainBoundsRect:to].origin];
            [s reflectScrolledClipView:s.contentView];
            [centre postNotificationName:NSScrollViewDidLiveScrollNotification object:s];
            [centre postNotificationName:NSScrollViewDidEndLiveScrollNotification object:s];
            return @"scroll";
        }
        if (k<93) { [win setContentSize:NSMakeSize(420+dice(1500),420+dice(900))]; return @"resize"; }
        if (k<95) { [centre postNotificationName:NSApplicationWillResignActiveNotification object:NSApp]; [centre postNotificationName:NSApplicationDidResignActiveNotification object:NSApp]; [centre postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp]; return @"background"; }
        if (k<97) { if (done) done((void *)CFBridgingRetain(@{@"root": root, @"kind": @"save", @"output": @""})); return @"reload"; }
        if (k<98) { act([NSButton new],30+dice(3)); return @"tone"; }
        unichar c[] = {0x1b,'\r',' ',NSUpArrowFunctionKey,NSDownArrowFunctionKey,'\t'}; unsigned short code[] = {53,36,49,126,125,48};
        uint32_t i = dice(6); key(c[i],code[i],0); return @"key";
    };
    NSMutableDictionary *worst = [NSMutableDictionary dictionary];
    __block int most = 0;
    __block double end = 0;
    void (^live)(double) = ^(double ms) {
        double until = now()+ms;
        do @autoreleasepool {
            double t0 = now(), c0 = cpu();
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
            [frame layoutSubtreeIfNeeded]; display(frame.layer); [CATransaction flush];
            double held = cpu()-c0;
            if (held>[worst[@"after"][0] doubleValue]) worst[@"after"] = @[@(held),@(now()-t0),@(end)];
        } while (now()<until);
    };
    // The same quiet place each time: nothing open over the Inbox. What is still held there is what grew.
    void (^rest)(NSInteger) = ^(NSInteger n) {
        act([NSButton new],43); act([NSButton new],209); if ([db[@"reader.speech"] doubleValue]) act([NSButton new],303);
        if ([db[@"asking"] doubleValue]) act([NSButton new],500);
        [win setContentSize:NSMakeSize(1280,800)];
        act([NSButton new],1); act([NSButton new],50); act([NSButton new],1000);
        live(700);
        malloc_zone_pressure_relief(NULL,0);
        __block int views = 0;
        every(root,^(NSView *v) { views++; });
        printf("%6ld%10.1f%10.1f%9d%8d%8lu\n",(long)n,footprint(),heap(),threads(),views,(unsigned long)db.count);
        fflush(stdout);
    };
    printf("%6s%10s%10s%9s%8s%8s\n","moves","MB","heap MB","threads","views","keys");
    rest(0);
    NSInteger step = MAX(1,moves/6);
    for (NSInteger i = 1; i<=moves; i++) {
        double held; NSString *what;
        @autoreleasepool {
            fprintf(log,"%ld\n",(long)i);
            double t0 = now(), c0 = cpu();
            what = move();
            [frame layoutSubtreeIfNeeded]; display(frame.layer); [CATransaction flush];
            held = cpu()-c0; end = i;
            if (held>[worst[what][0] doubleValue]) worst[what] = @[@(held),@(now()-t0),@(i)];
        }
        live(dice(4) ? 4 : dice(120));
        for (NSWindow *w in NSApp.windows) if (w.visible) { printf("%s showed a window\n",what.UTF8String); fflush(stdout); [w orderOut:nil]; _exit(9); }
        fprintf(log,"  %s, %.1f ms, %.0f MB\n",what.UTF8String,held,footprint());
        if (i%20==0) most = MAX(most,threads());
        if (i%step==0) rest(i);
    }
    // What AppKit only keeps for a few seconds is gone by now. This is the figure to compare between lengths.
    live(10000);
    printf("%6s%10.1f%10.1f%9d\n","quiet",footprint(),heap(),threads());
    printf("most threads %d\n",most);
    NSArray *slow = [worst keysSortedByValueUsingComparator:^(NSArray *a, NSArray *b) { return [b[0] compare:a[0]]; }];
    for (NSString *k in [slow subarrayWithRange:NSMakeRange(0,MIN(8,slow.count))]) printf("%8.1f ms cpu%8.1f ms held  move %-6d %s\n",[worst[k][0] doubleValue],[worst[k][1] doubleValue],[worst[k][2] intValue],k.UTF8String);
    // Leave in the middle of something: after a last burst of moves with nothing let settle.
    for (int i = 0; i<8; i++) move();
    for (NSString *tool in [env[@"SESSION_LOOK"] componentsSeparatedByString:@"|"]) { fflush(stdout); system([tool stringByReplacingOccurrencesOfString:@"PID" withString:@(getpid()).stringValue].UTF8String); }
    printf("quit %ld\n",(long)[(id<NSApplicationDelegate>)root applicationShouldTerminate:NSApp]);
    fflush(stdout);
    exit(0);
}
@end
