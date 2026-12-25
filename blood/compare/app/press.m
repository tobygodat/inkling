// Loaded only by press.sh into the unsigned snapshot build. Presses the same controls a person
// does, at 2x, and times the main thread. AppKit never orders the window on screen.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <pthread/qos.h>
#import <time.h>

static double now(void) { return CACurrentMediaTime()*1000; }
static double cpu(void) { struct timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t); return t.tv_sec*1e3+t.tv_nsec/1e6; }

// Time spent inside calls that are known to be dear, while a press is being timed.
enum { PagePicture, Install, Layout, Symbol, Font, Parts };
static const char *part_names[Parts] = {"picture","install","textlayout","symbols","fonts"};
static double spent[Parts];
static BOOL timing;
#define TIMED(part,call) do { double began = now(); call; if (timing && NSThread.isMainThread) spent[part] += now()-began; } while (0)

static IMP swap(Class c, SEL s, id block) {
    Method m = class_getInstanceMethod(c,s);
    IMP old = method_getImplementation(m);
    IMP new = imp_implementationWithBlock(block);
    if (!class_addMethod(c,s,new,method_getTypeEncoding(m))) method_setImplementation(m,new);
    return old;
}

static void instrument(void) {
    SEL s = @selector(cacheDisplayInRect:toBitmapImageRep:);
    __block IMP a = swap(NSView.class,s,^(NSView *v, NSRect r, id rep) { TIMED(PagePicture,((void (*)(id,SEL,NSRect,id))a)(v,s,r,rep)); });
    SEL t = @selector(setAttributedString:);
    __block IMP b = swap(NSTextStorage.class,t,^(id v, id text) { TIMED(Install,((void (*)(id,SEL,id))b)(v,t,text)); });
    SEL u = @selector(ensureLayoutForRange:);
    __block IMP c = swap(NSTextLayoutManager.class,u,^(id v, id r) { TIMED(Layout,((void (*)(id,SEL,id))c)(v,u,r)); });
    SEL w = @selector(imageWithSystemSymbolName:accessibilityDescription:);
    __block IMP d = swap(object_getClass(NSImage.class),w,^id(id v, id n, id x) { id out; TIMED(Symbol,out = ((id (*)(id,SEL,id,id))d)(v,w,n,x)); return out; });
    SEL f = @selector(fontWithName:size:);
    __block IMP e = swap(object_getClass(NSFont.class),f,^id(id v, id n, double x) { id out; TIMED(Font,out = ((id (*)(id,SEL,id,double))e)(v,f,n,x)); return out; });
    swap(NSWindow.class,@selector(backingScaleFactor),^double(id v) { return 2; });
}

static void display(CALayer *layer) {
    [layer displayIfNeeded];
    for (CALayer *child in layer.sublayers) display(child);
}

@interface InkFilm : NSObject
@end
@implementation InkFilm
+ (void)run:(NSMutableDictionary *)db {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0);
    instrument();
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSInteger runs = [env[@"PRESS_RUNS"] integerValue];
    NSView *root = [db[@"panel"] window].contentView;
    NSView *frame = root.superview;
    db[@"film.live"] = @1;
    void (^frame_now)(void) = ^{ [frame layoutSubtreeIfNeeded]; display(frame.layer); [CATransaction flush]; };
    void (^act)(NSInteger) = ^(NSInteger tag) {
        NSButton *b = [NSButton new];
        b.tag = tag;
        [NSApp sendAction:@selector(act:) to:root from:b];
    };
    __block double woke = 0, worst = 0;
    CFRunLoopObserverRef watch = CFRunLoopObserverCreateWithHandler(NULL,kCFRunLoopAfterWaiting|kCFRunLoopBeforeWaiting,true,0,^(CFRunLoopObserverRef o, CFRunLoopActivity what) {
        if (what==kCFRunLoopBeforeWaiting) worst = MAX(worst,now()-woke);
        woke = now();
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(),watch,kCFRunLoopCommonModes);
    // The page a press asked for is drawn, with nothing still on its way.
    BOOL (^there)(void) = ^BOOL {
        if (db[@"reader.ahead"] || [db[@"mac.waiting"] doubleValue]==1) return NO;
        NSArray *items = db[[NSString stringWithFormat:@"items%d",[db[@"tab"] intValue]]];
        NSUInteger i = [db[@"selection"] unsignedIntegerValue];
        if ([db[@"page"] doubleValue]==0 || i>=items.count) return YES;
        return db[@"reader.item"]==items[i] && db[@"reader.ticket"] && db[@"reader.model"][@"reader.ticket"]==db[@"reader.ticket"];
    };
    __block double shown = 0;
    // The longest the main thread is held in this much time after a press, a frame at a time.
    double (^follow)(double) = ^double(double ms) {
        worst = 0;
        double end = now()+ms;
        while (now()<end) @autoreleasepool {
            woke = now();
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.008]];
            double held = now()-woke, start = now();
            frame_now();
            worst = MAX(worst,held+now()-start);
            if (!shown && there()) shown = now();
        }
        return worst;
    };
    NSInteger (^find)(NSString *, NSString *) = ^NSInteger(NSString *list, NSString *title) {
        NSUInteger i = [db[list] indexOfObjectPassingTest:^BOOL(NSDictionary *x, NSUInteger n, BOOL *stop) { return [x[@"title"] hasPrefix:title]; }];
        if (i==NSNotFound) { fprintf(stderr,"No %s in %s\n",title.UTF8String,list.UTF8String); exit(2); }
        return 1000+(NSInteger)i;
    };
    // Every press, a line: name, handler, layout, drawing, all of it, its CPU, the longest hold after, when the page is drawn, then the parts.
    void (^press)(NSString *, NSInteger, double) = ^(NSString *name, NSInteger tag, double settle) {
        // A click has the button down for a while first. An arrow key does not.
        if ([name hasPrefix:@"click"]) {
            NSButton *row = nil;
            for (NSView *cell in [db[@"doc"] subviews]) for (NSButton *b in [cell.subviews arrayByAddingObject:cell]) if ([b isKindOfClass:NSButton.class] && b.tag==tag) row = b;
            if (!row) { fprintf(stderr,"No row for %ld\n",tag); exit(2); }
            [row.cell highlight:YES withFrame:row.bounds inView:row];
            follow(70);
            [row.cell highlight:NO withFrame:row.bounds inView:row];
        }
        memset(spent,0,sizeof spent);
        [CATransaction flush];
        timing = YES;
        double c0 = cpu(), t0 = now();
        @autoreleasepool { act(tag); }
        double t1 = now();
        [frame layoutSubtreeIfNeeded];
        double t2 = now();
        display(frame.layer);
        [CATransaction flush];
        double t3 = now(), c1 = cpu();
        shown = there() ? t3 : 0;
        double first[Parts]; memcpy(first,spent,sizeof first);
        double after = follow(settle);
        timing = NO;
        if (!name) return;
        printf("%s\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f",name.UTF8String,t1-t0,t2-t1,t3-t2,t3-t0,c1-c0,after,shown ? shown-t0 : settle);
        for (int i = 0; i<Parts; i++) printf("\t%.2f/%.2f",first[i],spent[i]-first[i]);
        printf("\n");
    };
    printf("press\thandler\tlayout\tdraw\tfirst\tcpu\tafter\tpage"); for (int i = 0; i<Parts; i++) printf("\t%s",part_names[i]); printf("\n");
    follow(300);

    // Stand a long book at its largest picture.
    act(2);
    NSInteger book = find(@"items1",@"Pride");
    act(book);
    follow(900);
    NSDictionary *m = db[@"reader.model"];
    NSInteger big = 0; double area = 0;
    for (NSInteger i = 0; i<[m[@"reader.pictures"] integerValue]; i++) {
        NSRect r = [m[[NSString stringWithFormat:@"reader.picture%ld",i]] bounds];
        if (r.size.width*r.size.height>area) { area = r.size.width*r.size.height; big = i; }
    }
    double at = [m[[NSString stringWithFormat:@"reader.picAt%ld",big]] doubleValue];
    NSInteger chapter = 0;
    for (NSInteger i = 0; i<[m[@"reader.count"] integerValue]; i++) if ([m[[NSString stringWithFormat:@"reader.start%ld",i]] doubleValue]<=at) chapter = i;
    double start = [m[[NSString stringWithFormat:@"reader.start%ld",chapter]] doubleValue], span = [m[[NSString stringWithFormat:@"reader.span%ld",chapter]] doubleValue];
    fprintf(stderr,"book: %lu characters, picture %.0f points square root at %.0f, scale %.0f\n",[m[@"reader.text"] length],sqrt(area),at,root.window.backingScaleFactor);
    void (^stand)(void) = ^{ NSMutableDictionary *item = db[@"items1"][[db[@"selection"] integerValue]]; item[@"chapter"] = @(chapter); item[@"fraction"] = @((at-start)/span); };
    NSString *only = env[@"PRESS_ONLY"];
    BOOL (^want)(NSString *) = ^BOOL(NSString *n) { return !only.length || [only containsString:n]; };
    for (NSString *kind in @[@"article",@"book"]) {
        BOOL long_one = [kind isEqual:@"book"];
        if (long_one) {
            act(2); act(find(@"items1",@"Walden")); follow(200);
            db[@"selection"] = @(book-1000); stand(); db[@"selection"] = @(find(@"items1",@"Walden")-1000);
            act(book); follow(700);
        } else { act(1); act(1000); follow(400); }
        NSString *(^name)(NSString *) = ^(NSString *n) { return [NSString stringWithFormat:@"%@ %@",n,kind]; };
        NSInteger warm = 3;
        // Leaving this page is what is timed. The way back is another press of the same kind.
        if (want(@"open")) for (NSInteger i = -warm; i<runs; i++) {
            press(i<0 || long_one ? nil : @"click article",1001,140);
            if (!long_one) { act(1000); follow(140); }
            press(i<0 ? nil : name(@"open"),long_one ? find(@"items1",@"Walden") : 1001,160);
            if (long_one) { db[@"selection"] = @(book-1000); stand(); db[@"selection"] = @(find(@"items1",@"Walden")-1000); }
            press(i<0 || !long_one ? nil : @"open into book",long_one ? book : 1000,long_one ? 200 : 140);
        }
        if (want(@"section")) for (NSInteger i = -warm; i<runs; i++) {
            press(i<0 ? nil : name(@"section"),long_one ? 1 : 2,110);
            act(long_one ? 2 : 1); act(long_one ? book : 1000); follow(long_one ? 140 : 110);
        }
        if (want(@"tone")) for (NSInteger i = -warm; i<runs; i++) press(i<0 ? nil : name(@"tone"),i&1 ? 225 : 221,long_one ? 200 : 160);
        act(220); follow(200);
        // An archived article leaves the Inbox, so put it back and open it again before the next.
        if (want(@"archive")) for (NSInteger i = -warm; i<runs; i++) {
            NSString *one = db[long_one ? @"items1" : @"items0"][[db[@"selection"] integerValue]][@"id"];
            press(i<0 ? nil : name(@"archive"),[(NSButton *)db[@"reader.archive"] tag],long_one ? 200 : 160);
            if (long_one) continue;
            NSButton *back = [NSButton new];
            back.tag = 642;
            objc_setAssociatedObject(back,sel_registerName("inkValue"),one,OBJC_ASSOCIATION_RETAIN);
            [NSApp sendAction:@selector(act:) to:root from:back];
            NSUInteger row = [db[@"items0"] indexOfObjectPassingTest:^BOOL(NSDictionary *x, NSUInteger n, BOOL *stop) { return [x[@"id"] isEqual:one]; }];
            if (row==NSNotFound) { fprintf(stderr,"The article did not come back\n"); exit(2); }
            act(1000+row);
            follow(100);
        }
    }
    fflush(stdout);
}
@end
