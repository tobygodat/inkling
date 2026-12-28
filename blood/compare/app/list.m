// Loaded only by list.sh into the unsigned snapshot build. Scrolls the list beside the page at 2x and
// times the main thread, a frame at a time. AppKit never orders the window on screen.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <pthread/qos.h>
#import <time.h>

// What the main thread itself did. Waiting for a busy Mac is not counted.
static double cpu(void) { struct timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t); return t.tv_sec*1e3+t.tv_nsec/1e6; }
static void display(CALayer *layer) {
    [layer displayIfNeeded];
    for (CALayer *child in layer.sublayers) display(child);
}

@interface InkFilm : NSObject
@end
@implementation InkFilm
+ (void)run:(NSMutableDictionary *)db {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0);
    method_setImplementation(class_getInstanceMethod(NSWindow.class,@selector(backingScaleFactor)),imp_implementationWithBlock(^double(id w) { return 2; }));
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSView *root = [db[@"panel"] window].contentView, *frame = root.superview;
    void (^act)(NSInteger) = ^(NSInteger tag) {
        NSButton *b = [NSButton new];
        b.tag = tag;
        [NSApp sendAction:@selector(act:) to:root from:b];
    };
    void (^draw)(void) = ^{ [frame layoutSubtreeIfNeeded]; display(frame.layer); [CATransaction flush]; };
    void (^rest)(double) = ^(double s) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; };
    void (^still)(NSString *) = ^(NSString *name) {
        if (!env[@"LIST_STILLS"]) return;
        rest(0.4);
        NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
        [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[env[@"LIST_STILLS"] stringByAppendingPathComponent:name] atomically:YES];
    };
    for (NSInteger tab = 1; tab<=3; tab++) {
        NSString *name = @[@"inbox",@"library",@"writing"][tab-1];
        act(tab);
        if (tab==3 && [db[@"page"] doubleValue]==1) act(70);
        rest(0.5);
        draw();
        NSScrollView *list = db[@"rows"];
        NSClipView *clip = list.contentView;
        still([name stringByAppendingString:@".png"]);
        if (list.documentView.bounds.size.height<2*clip.bounds.size.height) continue;
        for (NSNumber *step in @[@-20,@-200,@200]) {
            NSMutableArray *took = [NSMutableArray new];
            for (int i = 0; i<200; i++) @autoreleasepool {
                // A worker's replies land between two frames.
                double start = cpu();
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.date];
                NSRect to = clip.bounds; to.origin.y += step.doubleValue;
                [clip scrollToPoint:[clip constrainBoundsRect:to].origin];
                [list reflectScrolledClipView:clip];
                draw();
                double held = cpu()-start;
                [took addObject:@(held)];
                if (held<8) usleep((useconds_t)((8-held)*1000));
            }
            [took sortUsingSelector:@selector(compare:)];
            printf("%s\t%d\t%.2f\t%.2f\t%.2f\n",name.UTF8String,step.intValue,[took[100] doubleValue],[took[190] doubleValue],[took[199] doubleValue]);
        }
        still([name stringByAppendingString:@"-scrolled.png"]);
    }
}
@end
