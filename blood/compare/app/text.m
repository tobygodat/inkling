// Loaded only by text.sh into the unsigned snapshot build. Types, selects and scrolls with real
// events sent to the window, which AppKit never orders on screen, and times the main thread at 2x.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <pthread/qos.h>
#import <time.h>

static double now(void) { return CACurrentMediaTime()*1000; }
// What the main thread itself did. Waiting for a busy Mac is not counted.
static double cpu(void) { struct timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t); return t.tv_sec*1e3+t.tv_nsec/1e6; }

// AppKit follows a drag in its own loop. The rest of the drag waits here for it to ask.
static NSMutableArray *coming;
static void feed(Class c) {
    SEL s = @selector(nextEventMatchingMask:untilDate:inMode:dequeue:);
    Method m = class_getInstanceMethod(c,s);
    IMP old = method_getImplementation(m);
    method_setImplementation(m,imp_implementationWithBlock(^NSEvent *(id v, NSEventMask mask, NSDate *until, NSRunLoopMode mode, BOOL take) {
        for (NSEvent *e in coming) if (mask & NSEventMaskFromType(e.type)) { if (take) [coming removeObject:e]; return e; }
        return ((NSEvent *(*)(id,SEL,NSEventMask,NSDate *,NSRunLoopMode,BOOL))old)(v,s,mask,until,mode,take);
    }));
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
    Method scale = class_getInstanceMethod(NSWindow.class,@selector(backingScaleFactor));
    method_setImplementation(scale,imp_implementationWithBlock(^double(id w) { return 2; }));
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    coming = [NSMutableArray new];
    feed(NSApplication.class);
    NSInteger runs = [env[@"TEXT_RUNS"] integerValue];
    NSString *only = env[@"TEXT_ONLY"];
    BOOL (^want)(NSString *) = ^BOOL(NSString *n) { return [only hasPrefix:n] || [n hasPrefix:only]; };
    NSView *root = [db[@"panel"] window].contentView, *frame = root.superview;
    NSWindow *win = root.window;
    void (^draw)(void) = ^{ [frame layoutSubtreeIfNeeded]; display(frame.layer); [CATransaction flush]; };
    void (^act)(NSInteger) = ^(NSInteger tag) {
        NSButton *b = [NSButton new];
        b.tag = tag;
        [NSApp sendAction:@selector(act:) to:root from:b];
    };
    // The longest one turn of the main thread takes while nothing is pressed.
    double (^follow)(double) = ^double(double ms) {
        double end = now()+ms, worst = 0;
        while (now()<end) @autoreleasepool {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.004]];
            double start = cpu();
            while (CFRunLoopRunInMode(kCFRunLoopDefaultMode,0,true)==kCFRunLoopRunHandledSource) {}
            draw();
            worst = MAX(worst,cpu()-start);
        }
        return worst;
    };
    void (^key)(NSString *, NSInteger, NSUInteger) = ^(NSString *s, NSInteger code, NSUInteger mods) {
        NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:mods timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:win.windowNumber context:nil characters:s charactersIgnoringModifiers:s isARepeat:NO keyCode:code];
        if ((mods & NSEventModifierFlagCommand) && ([win performKeyEquivalent:e] || [NSApp.mainMenu performKeyEquivalent:e])) return;
        [win sendEvent:e];
    };
    // Without a phase: AppKit follows a phased gesture on its own thread, which waits for a real trackpad.
    void (^wheel)(NSScrollView *, NSInteger) = ^(NSScrollView *v, NSInteger dy) {
        CGEventRef c = CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitPixel,1,(int)dy);
        CGEventSetIntegerValueField(c,kCGScrollWheelEventIsContinuous,1);
        [v scrollWheel:[NSEvent eventWithCGEvent:c]];
        CFRelease(c);
    };
    __block NSMutableDictionary *seen = [NSMutableDictionary new];
    NSMutableArray *order = [NSMutableArray new];
    // Time to handle a press and time to draw what it changed.
    void (^time)(NSString *, void (^)(void)) = ^(NSString *name, void (^press)(void)) {
        [CATransaction flush];
        double a = cpu();
        @autoreleasepool { press(); }
        double b = cpu();
        draw();
        double c = cpu();
        if (!seen[name]) { seen[name] = [NSMutableArray new]; [order addObject:name]; }
        [seen[name] addObject:@[@(c-a),@(b-a),@(c-b)]];
    };
    void (^report)(void) = ^{
        for (NSString *name in order) {
            double med[3] = {0}, top = 0; NSInteger late = 0;
            for (int k = 0; k<3; k++) med[k] = [[[seen[name] valueForKey:@"self"] sortedArrayUsingComparator:^(NSArray *x, NSArray *y) { return [x[k] compare:y[k]]; }][[seen[name] count]/2][k] doubleValue];
            NSMutableArray *whole = [NSMutableArray new];
            for (NSArray *r in seen[name]) [whole addObject:r[0]];
            [whole sortUsingSelector:@selector(compare:)];
            double most = [whole[(NSUInteger)(whole.count*0.95)] doubleValue];
            for (NSArray *r in seen[name]) { top = MAX(top,[r[0] doubleValue]); if ([r[0] doubleValue]>8.3) late++; }
            printf("%-34s %4lu  %6.2f %6.2f %6.1f   %5ld   %5.1f + %.1f\n",name.UTF8String,[seen[name] count],med[0],most,top,late,med[1],med[2]);
        }
        fflush(stdout);
        [order removeAllObjects];
    };
    void (^note)(NSString *) = ^(NSString *s) { printf("  %s\n",s.UTF8String); };
    NSPoint (^spot)(NSTextView *, NSUInteger) = ^NSPoint(NSTextView *v, NSUInteger i) {
        NSRect r = [win convertRectFromScreen:[v firstRectForCharacterRange:NSMakeRange(i,1) actualRange:NULL]];
        return NSMakePoint(NSMinX(r)+1,NSMidY(r));
    };
    NSEvent *(^mouse)(NSEventType, NSPoint, NSInteger, NSUInteger) = ^(NSEventType t, NSPoint p, NSInteger clicks, NSUInteger mods) {
        return [NSEvent mouseEventWithType:t location:p modifierFlags:mods timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:win.windowNumber context:nil eventNumber:0 clickCount:clicks pressure:1];
    };
    void (^sweep)(NSPoint, NSPoint, NSInteger, NSUInteger) = ^(NSPoint a, NSPoint b, NSInteger clicks, NSUInteger mods) {
        if (!NSEqualPoints(a,b)) for (int i = 1; i<=8; i++) [coming addObject:mouse(NSEventTypeLeftMouseDragged,NSMakePoint(a.x+(b.x-a.x)*i/8,a.y+(b.y-a.y)*i/8),clicks,mods)];
        [coming addObject:mouse(NSEventTypeLeftMouseUp,b,clicks,mods)];
        // The window is never key, so it would keep the first click for itself.
        [[frame hitTest:[frame convertPoint:a fromView:nil]] mouseDown:mouse(NSEventTypeLeftMouseDown,a,clicks,mods)];
        [coming removeAllObjects];
    };
    setvbuf(stdout,NULL,_IOLBF,0);
    printf("%-34s %4s  %6s %6s %6s   %5s   %s\n","ms","n","median","p95","worst",">8.3","handle + draw");
    db[@"film.live"] = @1;
    follow(300);

    if (want(@"write")) {
        act(3); act(1000); follow(300);
        NSTextView *ed = db[@"writer.editor"];
        NSScrollView *scroll = db[@"writer.scroll"];
        NSClipView *clip = scroll.contentView;
        NSMutableString *body = [NSMutableString stringWithString:@"# A long draft\n\n"];
        NSString *line = env[@"TEXT_LINE"] ?: @"The river was **slow** that morning, and *nobody* on the bank could say why it had chosen to be. We walked beside it for an hour, talking about nothing, and the light came down through the alders in pieces. By noon the boats had gone and the water kept the shape of them a little longer than it should have.";
        NSInteger parts = [env[@"TEXT_PARAGRAPHS"] integerValue] ?: 360;
        for (int i = 0; i<parts; i++) {
            if (i%30==29) [body appendFormat:@"## Part %d\n\n",i/30+1];
            if (i==200 && [env[@"TEXT_FENCE"] boolValue]) [body appendString:@"```\nlet a = 1\n```\n\n"];
            if (i%17==5) [body appendString:@"- a thing to buy\n- another thing\n\n"];
            if (i%23==7) [body appendString:@"> Something someone said once, by the water.\n\n"];
            [body appendString:line]; [body appendString:@"\n\n"];
        }
        for (NSString *tag in [env[@"TEXT_PRESS"] componentsSeparatedByString:@","]) act(tag.integerValue);
        [win makeFirstResponder:ed];
        [ed setSelectedRange:NSMakeRange(0,ed.string.length)];
        time(@"write paste the draft",^{ [ed insertText:body replacementRange:ed.selectedRange]; });
        printf("  longest hold in the next second %.1f\n",follow(1000));
        // A paste leaves AppKit holding every paragraph, which slows each letter after it. A draft that
        // is opened doesn't, and that is how a long one is written in.
        if ([env[@"TEXT_REOPEN"] boolValue]) {
            follow(1000);
            act(1001); follow(500);
            for (int i = 0; i<3 && ed.string.length<body.length; i++) { act(1000+i); follow(500); }
            [win makeFirstResponder:ed];
        }
        note([NSString stringWithFormat:@"%lu words, first responder %@",[[ed.string componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] count],win.firstResponder==ed ? @"editor" : [win.firstResponder description]]);
        for (NSString *where in @[@"start",@"middle",@"end"]) {
            if (!want([@"write " stringByAppendingString:where])) continue;
            NSUInteger at = [where isEqual:@"start"] ? [ed.string rangeOfString:@"nobody"].location+20 : [where isEqual:@"middle"] ? [ed.string rangeOfString:@"walked beside" options:0 range:NSMakeRange(ed.string.length/2,2000)].location : ed.string.length-2;
            [ed setSelectedRange:NSMakeRange(at,0)];
            time([@"write scroll to " stringByAppendingString:where],^{ [ed scrollRangeToVisible:ed.selectedRange]; });
            follow(700);
            NSString *(^n)(NSString *) = ^(NSString *s) { return [NSString stringWithFormat:@"write %@, %@",s,where]; };
            double y = clip.bounds.origin.y, moved = 0;
            NSString *phrase = @"and then a little more of it came ";
            for (int i = 0; i<runs*2; i++) {
                time(n(@"letter"),^{ key([phrase substringWithRange:NSMakeRange(i%phrase.length,1)],0,0); });
                follow(20);
                if (i<24) moved = MAX(moved,fabs(clip.bounds.origin.y-y));
            }
            for (int i = 0; i<runs; i++) { time(n(@"delete"),^{ key(@"\x7f",51,0); }); follow(20); }
            for (int i = 0; i<runs; i++) {
                for (NSString *c in @[@"*",@"*",@"b",@"*",@"*",@" "]) { time(n(@"bold by hand"),^{ key(c,0,0); }); follow(8); }
            }
            for (int i = 0; i<runs/2; i++) { time(n(@"return"),^{ key(@"\r",36,0); }); follow(20); time(n(@"heading mark"),^{ key(@"#",0,0); }); follow(8); time(n(@"heading mark"),^{ key(@" ",0,0); }); follow(8); time(n(@"delete"),^{ key(@"\x7f",51,0); }); }
            follow(600);
            printf("  page moved %.1f while typing on a line, %s\n",moved,where.UTF8String);
            for (int i = 0; i<runs/2; i++) { time(n(@"undo"),^{ [win tryToPerform:@selector(undo:) with:nil]; }); follow(20); }
            for (int i = 0; i<runs/2; i++) { time(n(@"redo"),^{ [win tryToPerform:@selector(redo:) with:nil]; }); follow(20); }
            for (int i = 0; i<runs; i++) { NSString *c = [NSString stringWithFormat:@"%C",(unichar)(i%2 ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)]; time(n(@"arrow up or down"),^{ key(c,i%2 ? 126 : 125,NSEventModifierFlagFunction); }); follow(8); }
            for (int i = 0; i<runs; i++) { NSString *c = [NSString stringWithFormat:@"%C",(unichar)NSDownArrowFunctionKey]; time(n(@"shift arrow"),^{ key(c,125,NSEventModifierFlagShift|NSEventModifierFlagFunction); }); follow(8); }
            printf("  selected %lu by keyboard\n",ed.selectedRange.length);
        }
        if (want(@"write mouse")) {
            for (int i = 0; i<4; i++) { time(@"write select all",^{ [ed selectAll:nil]; }); follow(60); }
            NSRect v = [scroll convertRect:scroll.bounds toView:nil];
            NSPoint middle = NSMakePoint(NSMidX(v),NSMidY(v));
            time(@"write click",^{ sweep(middle,middle,1,0); });
            note([NSString stringWithFormat:@"a click leaves %lu selected",ed.selectedRange.length]);
            for (int i = 0; i<runs/2; i++) { [ed setSelectedRange:NSMakeRange(ed.selectedRange.location,0)]; time(@"write drag over ten lines",^{ sweep(NSMakePoint(NSMidX(v)-100,NSMidY(v)+150),NSMakePoint(NSMidX(v)+90,NSMidY(v)-150),1,0); }); follow(30); }
            note([NSString stringWithFormat:@"dragged over %lu",ed.selectedRange.length]);
            NSPoint p = NSMakePoint(NSMidX(v),NSMidY(v)+40);
            [ed setSelectedRange:NSMakeRange(0,0)];
            for (int i = 0; i<6; i++) { time(@"write double click",^{ sweep(p,p,1,0); sweep(p,p,2,0); }); follow(20); }
            note([NSString stringWithFormat:@"double click took \"%.30s\"",[[ed.string substringWithRange:ed.selectedRange] UTF8String]]);
            // Scroll the whole draft from the top, as a trackpad does.
            [clip scrollToPoint:NSZeroPoint]; [scroll reflectScrolledClipView:clip]; follow(400);
            for (int i = 0; i<200; i++) { time(@"write trackpad 40 a frame",^{ wheel(scroll,-40); }); follow(1); }
            printf("  scrolled to %.0f of %.0f\n",clip.bounds.origin.y,ed.frame.size.height);
            for (int i = 0; i<runs; i++) { NSString *c = [NSString stringWithFormat:@"%C",(unichar)NSPageDownFunctionKey]; time(@"write page down",^{ key(c,121,NSEventModifierFlagFunction); }); follow(300); }
            printf("  paged to %.0f\n",clip.bounds.origin.y);
        }
        report();
    }

    // A long draft with a mistake in each paragraph, reviewed with Tab and then left.
    if (want(@"review")) {
        act(3); act(1000); follow(300);
        NSTextView *ed = db[@"writer.editor"], *view = db[@"review.view"];
        NSClipView *clip = [(NSScrollView *)db[@"writer.scroll"] contentView], *seenby = [(NSScrollView *)db[@"review.scroll"] contentView];
        NSMutableString *body = [NSMutableString new];
        for (int i = 0; i<60; i++) [body appendFormat:@"Paragraph %d. The light came down through the alders, and i dont think anyone saw teh boats go. By noon the water kept the shape of them a little longer than it should have.\n\n",i+1];
        [win makeFirstResponder:ed];
        [ed insertText:body replacementRange:NSMakeRange(0,ed.string.length)];
        [ed setSelectedRange:NSMakeRange(ed.string.length/2,0)]; [ed scrollRangeToVisible:ed.selectedRange]; follow(700);
        NSString *before = [ed.string copy];
        printf("  the draft shows %.0f of %.0f, caret %lu\n",clip.bounds.origin.y,ed.frame.size.height,ed.selectedRange.location);
        act(4); follow(200);
        act(510);
        for (double end = now()+8000; [db[@"review.active"] doubleValue]!=2 && now()<end;) follow(20);
        follow(300);
        printf("  the review shows %.0f, first responder %s, asking %d\n",seenby.bounds.origin.y,win.firstResponder==view ? "review" : [[win.firstResponder description] UTF8String],[db[@"asking"] intValue]);
        for (int i = 0; i<runs; i++) {
            time(@"review tab",^{ key(@"\t",48,0); }); follow(20);
            if (i<8) printf("  change %d, review at %.0f\n",[db[@"review.index"] intValue],seenby.bounds.origin.y);
        }
        time(@"review accept the rest",^{ act(413); }); follow(300);
        printf("  the draft shows %.0f, first responder %s, caret %lu\n",clip.bounds.origin.y,win.firstResponder==ed ? "editor" : [[win.firstResponder description] UTF8String],ed.selectedRange.location);
        BOOL changed = ![before isEqual:ed.string];
        [win tryToPerform:@selector(undo:) with:nil]; follow(100);
        printf("  review changed the draft %d, undo gave it back %d\n",changed,[before isEqual:ed.string]);
        report();
        [clip scrollToPoint:NSZeroPoint]; follow(100); [win makeFirstResponder:ed];
        for (int i = 0; i<4; i++) { key([NSString stringWithFormat:@"%C",(unichar)(i<2 ? NSPageDownFunctionKey : NSPageUpFunctionKey)],i<2 ? 121 : 116,NSEventModifierFlagFunction); follow(50); printf("  the draft at %.0f of %.0f\n",clip.bounds.origin.y,clip.bounds.size.height); }
        for (int i = 0; i<3; i++) {
            NSInteger tag = i==1 ? 1001 : 1;
            act(3); act(1000); follow(200); [win makeFirstResponder:ed];
            act(tag); follow(100);
            printf("  left a draft with %ld: section %d, row %d, first responder %s\n",tag,[db[@"tab"] intValue],[db[@"selection"] intValue],[NSStringFromClass([win.firstResponder class]) UTF8String]);
        }
    }

    // The worker can't read this article's saved copy. The page must still open and say so.
    if (want(@"broken")) {
        act(1); act(1000); follow(800);
        NSDictionary *item = db[@"items0"][1];
        for (NSString *f in [NSFileManager.defaultManager subpathsAtPath:[env[@"INKLING_DATA_DIR"] stringByAppendingPathComponent:@"library"]]) if ([f containsString:item[@"id"]] && [f hasSuffix:@".json"]) { note([@"broke " stringByAppendingString:f]); [@"{" writeToFile:[[env[@"INKLING_DATA_DIR"] stringByAppendingPathComponent:@"library"] stringByAppendingPathComponent:f] atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
        for (int i = 0; i<3; i++) {
            NSInteger row = i==1 ? 2 : 1;
            act(1000+row);
            BOOL waited = db[@"reader.ahead"]!=nil;
            follow(800);
            printf("  row %ld: waited %d, still waiting %d, open on %s, page says \"%.40s\"\n",row,waited,db[@"reader.ahead"]!=nil,db[@"reader.item"]==db[@"items0"][row] ? "it" : "another",[[db[@"reader"] string] UTF8String]);
        }
    }

    if (want(@"read")) for (NSString *kind in @[@"article",@"Pride"]) {
        if (!want([@"read " stringByAppendingString:kind])) continue;
        if ([kind isEqual:@"article"]) { act(1); act(1000); } else {
            act(2);
            NSUInteger i = [db[@"items1"] indexOfObjectPassingTest:^BOOL(NSDictionary *x, NSUInteger n, BOOL *stop) { return [x[@"title"] hasPrefix:kind]; }];
            if (i==NSNotFound) { fprintf(stderr,"No %s\n",kind.UTF8String); exit(2); }
            act(1000+i);
        }
        follow(900);
        NSTextView *text = db[@"reader"];
        NSScrollView *scroll = db[@"paper"];
        NSClipView *clip = scroll.contentView;
        NSString *(^n)(NSString *) = ^(NSString *s) { return [NSString stringWithFormat:@"read %@, %@",s,kind]; };
        note([NSString stringWithFormat:@"%@: %lu characters, first responder %@",kind,text.string.length,[win.firstResponder class]]);
        // The page has just opened from the list, and nobody has clicked it.
        const unichar *keys = (unichar[]){' ',NSPageDownFunctionKey,NSPageUpFunctionKey,NSEndFunctionKey,NSHomeFunctionKey,' '};
        const int *codes = (int[]){49,121,116,119,115,49};
        const char **names = (const char *[]){"space","page down","page up","end","home","shift space"};
        for (int focus = 0; focus<2; focus++) {
            [win makeFirstResponder:focus ? text : root];
            [clip scrollToPoint:NSMakePoint(0,1200)]; [scroll reflectScrolledClipView:clip]; follow(500);
            for (int k = 0; k<6; k++) {
                double y = clip.bounds.origin.y;
                NSString *c = [NSString stringWithFormat:@"%C",keys[k]];
                time(n([NSString stringWithFormat:@"%s%s",names[k],focus ? " (clicked)" : ""]),^{ key(c,codes[k],k==5 ? NSEventModifierFlagShift : k ? NSEventModifierFlagFunction : 0); });
                double first = clip.bounds.origin.y; follow(500);
                printf("  %s with the %s focused: %.0f, first frame %.0f, then %.0f, of %.0f\n",names[k],focus ? "page" : "list",y,first,clip.bounds.origin.y,text.frame.size.height);
            }
        }
        [clip scrollToPoint:NSZeroPoint]; [scroll reflectScrolledClipView:clip]; follow(400);
        double jump = 0, at = 0;
        for (int i = 0; i<200; i++) {
            time(n(@"trackpad 40 a frame"),^{ wheel(scroll,-40); });
            follow(1);
            double y = clip.bounds.origin.y; if (y<text.frame.size.height-clip.bounds.size.height-50) jump = MAX(jump,fabs(y-at-40)); at = y;
        }
        for (int i = 0; i<120; i++) { time(n(@"trackpad back up"),^{ wheel(scroll,40); }); follow(1); double y = clip.bounds.origin.y; if (y>60) jump = MAX(jump,fabs(at-y-40)); at = y; }
        printf("  furthest a frame was from 40 points: %.1f, now at %.0f\n",jump,at);
        printf("  longest hold after scrolling %.1f\n",follow(900));
        NSRect v = [scroll convertRect:scroll.bounds toView:nil];
        for (int i = 0; i<runs/2; i++) { [text setSelectedRange:NSMakeRange(0,0)]; time(n(@"drag over ten lines"),^{ sweep(NSMakePoint(NSMidX(v)-100,NSMidY(v)+150),NSMakePoint(NSMidX(v)+90,NSMidY(v)-150),1,0); }); follow(30); }
        note([NSString stringWithFormat:@"dragged over %lu, first responder %@",text.selectedRange.length,[win.firstResponder class]]);
        for (int i = 0; i<6; i++) {
            NSRange r = text.selectedRange;
            __block BOOL done = NO; double start = now();
            time(n(@"highlight key"),^{ act(205); });
            // The mark is drawn over the letters once it is in the text's own attributes.
            BOOL to = i%2==0; double worst = 0;
            while (!done && now()-start<3000) {
                id mark = [text.textStorage attribute:@"InkMarked" atIndex:r.location+r.length/2 effectiveRange:NULL];
                done = (mark!=nil)==to;
                if (!done) worst = MAX(worst,follow(2));
            }
            NSDictionary *m = db[@"reader.model"];
            printf("  selected %lu+%lu, first mark %.0f+%.0f of %.0f, ends \"%s\" \"%s\"\n",r.location,r.length,[m[@"reader.mark0"] doubleValue],[m[@"reader.length0"] doubleValue],[m[@"reader.marks"] doubleValue],[[text.string substringWithRange:NSMakeRange(r.location,12)] stringByReplacingOccurrencesOfString:@"\n" withString:@"|"].UTF8String,[[text.string substringWithRange:NSMakeRange(NSMaxRange(r)-12,12)] stringByReplacingOccurrencesOfString:@"\n" withString:@"|"].UTF8String);
            printf("  %s after %.0f ms, longest hold %.1f, selection now %lu\n",to ? "highlighted" : "removed",now()-start,worst,text.selectedRange.length);
            follow(200);
        }
        report();
    }
}
@end
