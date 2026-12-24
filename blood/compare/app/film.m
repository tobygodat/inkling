// Loaded only by film.sh into the unsigned snapshot build. Drive the same
// controls as panel_proof. AppKit never orders either window on screen.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

static void display(CALayer *layer) {
    [layer displayIfNeeded];
    for (CALayer *child in layer.sublayers) display(child);
}

static void save(NSBitmapImageRep *rep, NSString *name) {
    NSString *dir = NSProcessInfo.processInfo.environment[@"INKLING_DATA_DIR"];
    if (![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
          writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES]) abort();
}

@interface InkFilm : NSObject
@end
@implementation InkFilm
+ (void)run:(NSMutableDictionary *)db {
    NSString *move = NSProcessInfo.processInfo.environment[@"INKLING_FILM"];
    NSView *root = [db[@"panel"] window].contentView;
    NSView *frame = ([move isEqual:@"settings"] ? (NSView *)db[@"preferences"] : root).superview;
    CALayer *clock = frame.layer;
    void (^act)(NSInteger) = ^(NSInteger tag) {
        NSButton *button = [NSButton new];
        button.tag = tag;
        [NSApp sendAction:@selector(act:) to:root from:button];
    };
    NSDictionary *moves = @{
        @"panel": @"panel.hide toggleSidebar", @"reverse": @"panel.hide toggleSidebar panel.hide toggleSidebar",
        @"sections": @"tab-library tab-writing toggleSidebar tab-inbox", @"rapid": @"tab-library tab-writing tab-inbox",
        @"filters": @"word3 word1 word0", @"search": @"panel.search type panel.search",
        @"ask": @"ask ask.b3 ask.b4 ask.b0", @"interrupt": @"ask dismiss ask dismiss",
        @"answer": @"ask send ask.b0", @"rows": @"hover press row1 row0",
        @"article": @"tab-inbox row1 tab-inbox row0", @"wash": @"night paper",
        @"settings": @"settings.tab4 settings.tab0 settings.tab3", @"resize": @"resize",
        @"writer": @"toggleSidebar row0 ask dismiss", @"review": @"ask ask.b3 grammar use keep",
        @"review-narrow": @"ask ask.b3 grammar use keep",
        @"keys": @"library inbox", @"appearance": @"appearance appearance",
        @"contents": @"reader.contents reader.contents"
    };
    if (!moves[move]) { fprintf(stderr,"Moves: %s\n",moves.allKeys.description.UTF8String); exit(2); }
    NSArray *steps = [moves[move] componentsSeparatedByString:@" "];
    if ([move isEqual:@"writer"] || [move isEqual:@"review"] || [move isEqual:@"review-narrow"]) { act(3); act(1000); }
    if ([move isEqual:@"review-narrow"]) { [root.window setContentSize:NSMakeSize(520,700)]; }
    if ([move isEqual:@"contents"]) {
        act(2);
        NSUInteger i = 0;
        for (NSDictionary *book in db[@"items1"]) {
            if ([book[@"title"] isEqual:@"Walden"]) break;
            i++;
        }
        if (i == [db[@"items1"] count]) { fprintf(stderr,"Set INKLING_FIXTURES to the folder with walden.epub\n"); exit(2); }
        act(1000+i);
    }
    clock.speed = 0;
    clock.timeOffset = 1;
    [frame layoutSubtreeIfNeeded];
    NSBitmapImageRep *ref = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:ref];
    save(ref,@"reference.png");
    [CATransaction flush];
    NSInteger gap = [@[@"reverse",@"rapid",@"interrupt"] containsObject:move] ? 5 : 24;
    NSInteger end = 32 + gap*(steps.count-1);
    NSSize size = frame.bounds.size;
    if ([move isEqual:@"settings"]) size.height = 460;
    for (NSInteger i=0; i<=end; i++) @autoreleasepool {
        clock.timeOffset = 4+i/60.;
        [CATransaction flush];
        if (i>=3 && (i-3)%gap==0 && (i-3)/gap<steps.count) {
            NSString *step = steps[(i-3)/gap];
            NSButton *button = db[step];
            if ([step isEqual:@"type"]) {
                [db[@"search"] setStringValue:@"walking"];
                [NSApp sendAction:@selector(searchChanged:) to:root from:nil];
            } else if ([step isEqual:@"hover"] || [step isEqual:@"press"] || [step isEqual:@"row1"]) {
                NSButton *row = db[@"row1"];
                if ([step isEqual:@"hover"]) [row.cell mouseEntered:[NSEvent new]];
                else if ([step isEqual:@"press"]) [row.cell highlight:YES withFrame:row.bounds inView:row];
                else { [row.cell highlight:NO withFrame:row.bounds inView:row]; [row sendAction:row.action to:row.target]; [row.cell mouseExited:[NSEvent new]]; }
            } else if ([step isEqual:@"night"]) act(225);
            else if ([step isEqual:@"paper"]) act(221);
            else if ([step isEqual:@"use"]) act(412);
            else if ([step isEqual:@"keep"]) act(411);
            else if ([step isEqual:@"library"] || [step isEqual:@"inbox"]) {
                NSMenuItem *item = [NSMenuItem new];
                item.tag = [step isEqual:@"library"] ? 2 : 1;
                [NSApp sendAction:@selector(act:) to:root from:item];
            } else if ([step isEqual:@"grammar"] || [step isEqual:@"send"]) {
                [db[@"ask.field"] setStringValue:@"What does Walking say about nature?"];
                act([step isEqual:@"send"] ? 502 : 510);
            } else if (button) [button sendAction:button.action to:button.target];
        }
        if (db[@"ask.token"] && i%gap==10)
            while (db[@"ask.token"]) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        if ([move isEqual:@"resize"])
            [root.window setContentSize:NSMakeSize(1280-40*MIN(i,32-i),800)];
        // Snapshot mode suppresses NSPopover's own window. Show its actual
        // content at the anchor. Native border and window effects are absent.
        NSView *pop = db[@"reader.popoverView"];
        if ([move isEqual:@"appearance"] || [move isEqual:@"contents"]) {
            for (NSView *child in root.subviews)
                if ([child.identifier isEqual:@"film.pop"] && child!=pop) [child removeFromSuperview];
            if (pop && !pop.superview) {
                pop.identifier = @"film.pop";
                [pop setFrameOrigin:NSMakePoint(size.width-pop.frame.size.width-24,size.height-pop.frame.size.height-62)];
                [root addSubview:pop];
            }
        }
        [frame layoutSubtreeIfNeeded];
        display(clock);
        [CATransaction flush];
        if (i==0) {
            NSBitmapImageRep *still = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
            [clock.presentationLayer renderInContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:still].CGContext];
            save(still,@"settled.png");
        }
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size.width pixelsHigh:size.height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        CGContextRef ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep].CGContext;
        CGContextTranslateCTM(ctx,0,size.height-frame.bounds.size.height);
        [clock.presentationLayer renderInContext:ctx];
        save(rep,[NSString stringWithFormat:@"%03ld.png",(long)i]);
    }
}
@end
