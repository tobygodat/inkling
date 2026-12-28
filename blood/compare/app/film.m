// Loaded only by film.sh into the unsigned snapshot build. Drive the same
// controls as panel_proof, following moves.txt. AppKit never orders either window on screen.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static void display(CALayer *layer) {
    [layer displayIfNeeded];
    for (CALayer *child in layer.sublayers) display(child);
}

static void save(NSBitmapImageRep *rep, NSString *name) {
    NSString *dir = NSProcessInfo.processInfo.environment[@"INKLING_DATA_DIR"];
    if (![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
          writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES]) abort();
}

// One line per named view: where it is drawn in this frame and how opaque.
static void track(NSDictionary *db, NSView *frame, NSInteger i, FILE *out) {
    CALayer *top = frame.layer.presentationLayer;
    for (NSString *key in db) {
        NSView *view = db[key];
        if (![view isKindOfClass:NSView.class] || view.window!=frame.window || !view.layer) continue;
        CALayer *layer = view.layer.presentationLayer;
        if (!layer) continue;
        CGRect r = [layer convertRect:layer.bounds toLayer:top];
        double alpha = 1;
        for (CALayer *l = layer; l && l!=top; l = l.superlayer) alpha *= l.hidden ? 0 : l.opacity;
        // Beside it, the same inside its own parent. A row in a moving panel is still.
        CGRect p = layer.frame;
        fprintf(out,"%ld\t%s\t%.2f\t%.2f\t%.2f\t%.2f\t%.3f\t%.2f\t%.2f\t%.2f\t%.2f\t%.3f\n",(long)i,key.UTF8String,
            r.origin.x,frame.bounds.size.height-CGRectGetMaxY(r),r.size.width,r.size.height,alpha,
            p.origin.x,view.superview.bounds.size.height-CGRectGetMaxY(p),p.size.width,p.size.height,layer.hidden ? 0 : layer.opacity);
    }
}

// A pointer of our own. Toby's stays where it is.
static NSWindow *stage;
static NSPoint pointer = {-1e4,-1e4};
static void point_at(Class c, SEL s, id block) { method_setImplementation(class_getInstanceMethod(c,s),imp_implementationWithBlock(block)); }
static NSView *named(NSView *view, NSString *name) {
    if ([view respondsToSelector:@selector(accessibilityIdentifier)] && [view.accessibilityIdentifier isEqual:name]) return view;
    for (NSView *child in view.subviews) { NSView *found = named(child,name); if (found) return found; }
    return nil;
}

static NSMenuItem *tagged(NSMenu *menu, NSInteger tag) {
    for (NSMenuItem *i in menu.itemArray) {
        if (i.tag==tag && i.action) return i;
        NSMenuItem *found = i.submenu ? tagged(i.submenu,tag) : nil;
        if (found) return found;
    }
    return nil;
}

// What a drag tells the list it is over.
@interface InkDrag : NSObject
@property id draggingSource;
@property NSPasteboard *draggingPasteboard;
@end
@implementation InkDrag
@end

@interface InkFilm : NSObject
@end
@implementation InkFilm
+ (void)run:(NSMutableDictionary *)db {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSView *root = [db[@"panel"] window].contentView;
    BOOL settings = [env[@"FILM_SIZE"] isEqual:@"settings"];
    if (!settings) [root.window setContentSize:NSSizeFromString([NSString stringWithFormat:@"{%@}",[env[@"FILM_SIZE"] stringByReplacingOccurrencesOfString:@"x" withString:@","]])];
    NSView *frame = (settings ? (NSView *)db[@"preferences"] : root).superview;
    CALayer *clock = frame.layer;
    stage = frame.window;
    point_at(object_getClass(NSEvent.class),@selector(mouseLocation),^NSPoint(id c) { return [stage convertPointToScreen:pointer]; });
    point_at(object_getClass(NSWindow.class),@selector(windowNumberAtPoint:belowWindowWithWindowNumber:),^NSInteger(id c, NSPoint p, NSInteger n) { return stage.windowNumber; });
    point_at(NSApplication.class,@selector(isActive),^BOOL(id a) { return YES; });
    // A key nobody takes would beep.
    point_at(NSWindow.class,@selector(noResponderFor:),^(id w, SEL what) {});
    void (^act)(id, NSInteger) = ^(id sender, NSInteger tag) {
        [sender setTag:tag];
        [NSApp sendAction:@selector(act:) to:root from:sender];
    };
    __block NSInteger resizing = -1, rolling = 0, pulling = 0;
    __block NSView *pulled = nil;
    __block CGFloat pullTo = 0, pullBy = 0;
    __block NSInteger clicks = 1;
    void (^mouse)(NSEventType) = ^(NSEventType kind) {
        NSEvent *e = [NSEvent mouseEventWithType:kind location:NSMakePoint(pullTo,300) modifierFlags:0 timestamp:0 windowNumber:root.window.windowNumber context:nil eventNumber:0 clickCount:clicks pressure:1];
        if (kind==NSEventTypeLeftMouseDown) [pulled mouseDown:e]; else if (kind==NSEventTypeLeftMouseUp) [pulled mouseUp:e]; else [pulled mouseDragged:e];
    };
    __block CGFloat roll = 0;
    __block NSScrollView *rolled = nil;
    NSDictionary *keys = @{@"space":@[@" ",@49],@"pagedown":@[@"\uF72D",@121],@"pageup":@[@"\uF72C",@116],@"home":@[@"\uF729",@115],@"end":@[@"\uF72B",@119],@"tab":@[@"\t",@48],@"backtab":@[@"\x19",@48],@"up":@[@"\uF700",@126],@"down":@[@"\uF701",@125],@"return":@[@"\r",@36],@"delete":@[@"\x7f",@51]};
    NSScrollView *(^sheet)(void) = ^NSScrollView *{
        if (stage!=root.window) {
            NSMutableArray *left = [NSMutableArray arrayWithObject:stage.contentView];
            while (left.count) {
                NSView *v = left.firstObject; [left removeObjectAtIndex:0];
                if ([v isKindOfClass:NSScrollView.class]) return (NSScrollView *)v;
                [left addObjectsFromArray:v.subviews];
            }
        }
        for (NSString *k in @[@"review.scroll",@"writer.scroll",@"paper"]) if (db[k] && ![db[k] isHiddenOrHasHiddenAncestor]) return db[k];
        return nil;
    };
    void (^play)(NSString *) = ^(NSString *step) {
        if ([step hasPrefix:@"#"]) { act([NSButton new],[step substringFromIndex:1].integerValue); return; }
        if ([step hasPrefix:@"="]) { act([NSMenuItem new],[step substringFromIndex:1].integerValue); return; }
        NSArray *part = [step componentsSeparatedByString:@":"];
        NSString *verb = part[0];
        if ([verb isEqual:@"escape"] || [verb isEqual:@"return"]) {
            NSResponder *focus = root.window.firstResponder;
            if (focus==root.window) [root performKeyEquivalent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"\x1b" charactersIgnoringModifiers:@"\x1b" isARepeat:NO keyCode:53]];
            else if ([verb isEqual:@"escape"]) [focus doCommandBySelector:@selector(cancelOperation:)];
            else [focus doCommandBySelector:@selector(insertNewline:)];
            return;
        }
        if ([verb isEqual:@"focus"]) { [root.window makeFirstResponder:db[part[1]]]; return; }
        if ([verb isEqual:@"caret"]) { [(NSTextView *)db[@"writer.editor"] setSelectedRange:NSMakeRange([part[1] integerValue],0)]; return; }
        if ([verb isEqual:@"key"]) {
            NSArray *k = keys[part[1]] ?: @[part[1],@0];
            [root.window sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:part.count>2 ? NSEventModifierFlagShift : 0 timestamp:0 windowNumber:root.window.windowNumber context:nil characters:k[0] charactersIgnoringModifiers:k[0] isARepeat:NO keyCode:[k[1] intValue]]];
            return;
        }
        // Points a frame, how many frames, and a scroll view's key if not the open page's. AppKit says so before and after a real one.
        if ([verb isEqual:@"wheel"]) {
            roll = [part[1] doubleValue]; rolling = [part[2] integerValue];
            rolled = part.count>3 ? db[part[3]] : sheet();
            [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewWillStartLiveScrollNotification object:rolled];
            return;
        }
        // A control's key, points a frame and how many frames: the mouse goes down on it, moves across and lets go.
        if ([verb isEqual:@"pull"]) {
            pulled = db[part[1]]; pullBy = [part[2] doubleValue]; pulling = [part[3] integerValue];
            pullTo = NSMaxX([pulled convertRect:pulled.bounds toView:nil])-3;
            mouse(NSEventTypeLeftMouseDown);
            return;
        }
        // Two clicks on a control that is dragged.
        if ([verb isEqual:@"twice"]) {
            pulled = db[part[1]]; pullTo = NSMaxX([pulled convertRect:pulled.bounds toView:nil])-3;
            for (clicks = 1; clicks<=2; clicks++) { mouse(NSEventTypeLeftMouseDown); mouse(NSEventTypeLeftMouseUp); }
            clicks = 1;
            return;
        }
        // The window as it looks when it is the one in front, which off screen it never is.
        if ([verb isEqual:@"front"]) {
            point_at(NSWindow.class,@selector(isKeyWindow),^BOOL(id w) { return YES; });
            point_at(NSWindow.class,@selector(isMainWindow),^BOOL(id w) { return YES; });
            // What a table asks before it draws its choice as the one with the keyboard.
            for (NSString *name in @[@"_hasActiveAppearance",@"hasKeyAppearance",@"_hasKeyAppearance",@"_hasMainAppearance"])
                if ([NSWindow instancesRespondToSelector:NSSelectorFromString(name)]) point_at(NSWindow.class,NSSelectorFromString(name),^BOOL(id w) { return YES; });
            [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:root.window];
            return;
        }
        // The pointer over a control, as it asked for it.
        if ([verb isEqual:@"cursor"]) {
            point_at(NSView.class,@selector(addCursorRect:cursor:),^(NSView *v, NSRect r, NSCursor *c) {
                fprintf(stderr,"%s: %s over %s\n",step.UTF8String,c==NSCursor.resizeLeftRightCursor ? "resize left and right" : "another pointer",NSStringFromRect(r).UTF8String); });
            [(NSView *)db[part[1]] resetCursorRects];
            return;
        }
        // A command in the menu bar, if it can be chosen now.
        if ([verb isEqual:@"bar"]) {
            NSMenuItem *item = tagged(NSApp.mainMenu,[part[1] integerValue]);
            BOOL on = item && [(id<NSMenuItemValidation>)item.target validateMenuItem:item];
            fprintf(stderr,"%s: %s, %s\n",step.UTF8String,item.title.UTF8String,on ? "on" : "off");
            if (on) [NSApp sendAction:item.action to:item.target from:item];
            return;
        }
        // The menu of a right click on a row of Writing, or under the rows, and one of its entries if named.
        if ([verb isEqual:@"menu"]) {
            NSOutlineView *tree = db[@"tree.outline"]; NSInteger row = [part[1] integerValue];
            point_at(NSTableView.class,@selector(clickedRow),^NSInteger(id t) { return row; });
            [tree.menu.delegate menuNeedsUpdate:tree.menu];
            for (NSMenuItem *i in tree.menu.itemArray) if (!i.separatorItem) fprintf(stderr,"%s: %s, %s\n",step.UTF8String,i.title.UTF8String,i.enabled ? "on" : "off");
            if (part.count>2) [tree.menu performActionForItemAtIndex:[tree.menu indexOfItemWithTag:[part[2] integerValue]]];
            return;
        }
        // One row of Writing let go on another, or on the room under them all with -1.
        if ([verb isEqual:@"drop"]) {
            NSOutlineView *tree = db[@"tree.outline"]; id<NSOutlineViewDataSource> data = (id)tree;
            NSInteger to = [part[2] integerValue]; id over = to<0 ? nil : [tree itemAtRow:to];
            InkDrag *drag = [InkDrag new]; drag.draggingSource = tree; drag.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
            [drag.draggingPasteboard writeObjects:@[[data outlineView:tree pasteboardWriterForItem:[tree itemAtRow:[part[1] integerValue]]]]];
            BOOL may = [data outlineView:tree validateDrop:(id)drag proposedItem:over proposedChildIndex:-1]!=0;
            BOOL took = may && [data outlineView:tree acceptDrop:(id)drag item:over childIndex:-1];
            [drag.draggingPasteboard releaseGlobally];
            fprintf(stderr,"%s: %s\n",step.UTF8String,took ? "taken" : "refused");
            return;
        }
        // Every folder in Writing, open. Or one row, chosen.
        if ([verb isEqual:@"unfold"]) { [(NSOutlineView *)db[@"tree.outline"] expandItem:nil expandChildren:YES]; return; }
        if ([verb isEqual:@"row"]) { [(NSOutlineView *)db[@"tree.outline"] selectRowIndexes:[NSIndexSet indexSetWithIndex:[part[1] integerValue]] byExtendingSelection:NO]; return; }
        if ([verb isEqual:@"undo"]) { [root.window tryToPerform:@selector(undo:) with:nil]; return; }
        if ([verb isEqual:@"select"]) {
            NSTextView *v = db[part[1]];
            [v setSelectedRange:NSMakeRange([part[2] integerValue],[part[3] integerValue])];
            [v scrollRangeToVisible:v.selectedRange];
            return;
        }
        if ([verb isEqual:@"fill"]) {
            NSTextView *v = db[@"writer.editor"];
            NSMutableString *more = [NSMutableString new];
            for (int i = 0; i<[part[1] integerValue]; i++) [more appendFormat:@"\n\nParagraph %d. The light came down through the alders in pieces, and i dont think anyone on the bank saw teh boats go. By noon the water kept the shape of them a little longer than it should have.",i+1];
            [root.window makeFirstResponder:v];
            [v insertText:more replacementRange:NSMakeRange(v.string.length,0)];
            return;
        }
        if ([verb isEqual:@"resize"]) { resizing = 0; return; }
        // What the app does once a sync has changed the library: a saved link ends in the same reload.
        if ([verb isEqual:@"sync"]) {
            void (*done)(void *) = dlsym(RTLD_DEFAULT,"ink_job_complete");
            if (!done) { fprintf(stderr,"No ink_job_complete\n"); exit(2); }
            done((void *)CFBridgingRetain(@{@"root": root, @"kind": @"save", @"output": @""}));
            return;
        }
        if ([verb isEqual:@"fold"]) { db[@"ask.folded"] = @([part[1] integerValue]); [root performSelector:@selector(changed:) withObject:nil]; return; }
        if ([verb isEqual:@"walden"]) {
            act([NSButton new],2);
            NSUInteger i = [db[@"items1"] indexOfObjectPassingTest:^BOOL(NSDictionary *book, NSUInteger n, BOOL *stop) { return [book[@"title"] isEqual:@"Walden"]; }];
            if (i==NSNotFound) { fprintf(stderr,"Set INKLING_FIXTURES to the folder with walden.epub\n"); exit(2); }
            act([NSButton new],1000+i);
            return;
        }
        if ([verb isEqual:@"wait"]) return;
        // Set pages ahead of time, as the app does on screen.
        if ([verb isEqual:@"live"]) { db[@"film.live"] = @1; return; }
        // What goes wrong with the next answer: key, offline or cut.
        if ([verb isEqual:@"fault"]) { [[NSString stringWithFormat:@"0 %@",part[1]] writeToFile:[env[@"INKLING_DATA_DIR"] stringByAppendingPathComponent:@"fake.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; return; }
        if ([verb isEqual:@"tab"]) { [stage selectNextKeyView:nil]; return; }
        if ([verb isEqual:@"key"]) {
            unichar c = [part[1] integerValue]==125 ? NSDownArrowFunctionKey : NSUpArrowFunctionKey;
            NSString *chars = [NSString stringWithCharacters:&c length:1];
            [stage.firstResponder keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagFunction|NSEventModifierFlagNumericPad timestamp:0 windowNumber:stage.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:[part[1] integerValue]]];
            return;
        }
        NSString *name = part.count>1 ? part[1] : verb;
        NSButton *view = db[name] ?: (id)named(frame,name);
        if ([view isKindOfClass:NSMenuItem.class]) { NSMenuItem *item = (id)view; [NSApp sendAction:item.action to:item.target from:item]; return; }
        if (!view) { fprintf(stderr,"No control %s\n",step.UTF8String); exit(2); }
        if ([verb isEqual:@"type"]) {
            NSRange rest = [step rangeOfString:part[1]];
            [(NSTextField *)view setStringValue:[[step substringFromIndex:NSMaxRange(rest)+1] stringByReplacingOccurrencesOfString:@"_" withString:@" "]];
            [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification object:view];
        } else if ([verb isEqual:@"hover"]) {
            pointer = [view convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) toView:nil];
            [view.cell mouseEntered:[NSEvent new]];
        }
        else if ([verb isEqual:@"leave"]) { pointer = NSMakePoint(-1e4,-1e4); [view.cell mouseExited:[NSEvent new]]; }
        else if ([verb isEqual:@"press"]) [view.cell highlight:YES withFrame:view.bounds inView:view];
        else {
            if ([verb isEqual:@"click"]) [view.cell highlight:NO withFrame:view.bounds inView:view];
            if (view.hiddenOrHasHiddenAncestor || !view.enabled) { fprintf(stderr,"Not clickable: %s\n",step.UTF8String); exit(2); }
            [view sendAction:view.action to:view.target];
        }
    };
    NSArray *(^words)(NSString *) = ^(NSString *name) {
        return [[env[name] componentsSeparatedByString:@" "] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length>0"]];
    };
    // As after a click on the row that is open.
    if (root.window.firstResponder==root.window) [root.window makeFirstResponder:root];
    for (NSString *step in words(@"FILM_BEFORE")) play(step);
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.6]];
    NSArray *steps = words(@"FILM_STEPS");
    clock.speed = 0;
    clock.timeOffset = 1;
    [frame layoutSubtreeIfNeeded];
    NSBitmapImageRep *ref = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:ref];
    save(ref,@"reference.png");
    [CATransaction flush];
    NSInteger gap = [env[@"FILM_GAP"] integerValue];
    NSInteger end = 32 + gap*(steps.count-1);
    NSInteger answer = [steps containsObject:@"wait"] ? [steps indexOfObject:@"wait"] : 0;
    NSSize size = frame.bounds.size;
    
    FILE *out = fopen([env[@"INKLING_DATA_DIR"] stringByAppendingPathComponent:@"track.tsv"].UTF8String,"w");
    for (NSInteger i=0; i<=end; i++) @autoreleasepool {
        clock.timeOffset = 4+i/60.;
        [CATransaction flush];
        if (i>=3 && (i-3)%gap==0 && (i-3)/gap<steps.count) {
            CFTimeInterval start = CACurrentMediaTime();
            play(steps[(i-3)/gap]);
            [frame layoutSubtreeIfNeeded];
            // Off screen the layers alone show nothing late. This is how long the press held the main thread.
            fprintf(out,"%ld\tstep\t%s\t%.1f\n",(long)i,[steps[(i-3)/gap] UTF8String],(CACurrentMediaTime()-start)*1000);
        }
        // Hold the fake answer back for a while, or waiting is never on film. A move with a wait gets it there.
        BOOL waiting = db[@"ask.token"] != nil;
        if (waiting && (i-3)%gap==15 && (i-3)/gap>=answer)
            while (db[@"ask.token"]) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        // Let worker replies land, as they would between two frames.
        if (!waiting) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
        if (resizing>=0) { [root.window setContentSize:NSMakeSize(1280-40*MIN(resizing,28-resizing),800)]; if (++resizing>28) resizing = -1; }
        if (pulling>0) { pullTo += pullBy; mouse(NSEventTypeLeftMouseDragged); if (--pulling==0) mouse(NSEventTypeLeftMouseUp); }
        if (rolling>0) {
            NSScrollView *v = rolled;
            NSRect to = v.contentView.bounds; to.origin.y += v.documentView.isFlipped ? roll : -roll;
            [v.contentView scrollToPoint:[v.contentView constrainBoundsRect:to].origin];
            [v reflectScrolledClipView:v.contentView];
            [NSNotificationCenter.defaultCenter postNotificationName:NSScrollViewDidLiveScrollNotification object:v];
            rolling--;
        }
        // Snapshot mode suppresses NSPopover's own window. Show its actual
        // content at the anchor. Native border and window effects are absent.
        NSView *pop = db[@"reader.popoverView"];
        for (NSView *child in [frame.subviews copy])
            if ([child.identifier isEqual:@"film.pop"] && child!=pop) [child removeFromSuperview];
        if (pop && !pop.superview) {
            pop.identifier = @"film.pop";
            [frame addSubview:pop];
        }
        // A real one hangs from its button at every height. AppKit takes 0.04 to 0.09 s to resize it, not shown here.
        // Being its own window it may also hang past this one, so in a small window it moves up to stay whole.
        if (pop) [pop setFrameOrigin:NSMakePoint(size.width-pop.frame.size.width-24,MAX(6,size.height-pop.frame.size.height-62))];
        [frame layoutSubtreeIfNeeded];
        display(clock);
        [CATransaction flush];
        track(db,frame,i,out);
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
    fclose(out);
}
@end
