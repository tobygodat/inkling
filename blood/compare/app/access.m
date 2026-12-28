// Loaded only by access.sh into the unsigned snapshot build. Prints what VoiceOver would find on
// each screen, what is announced and where Tab goes. It reads the accessibility objects inside the
// app, asking a control's cell where AppKit answers for the control through one. No other app is
// asked and no permission is needed.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static FILE *out;
static NSMutableDictionary *store;
static NSView *root;
static BOOL frames;

static void said(id element, NSAccessibilityNotificationName name, NSDictionary *info) {
    fprintf(out,"  * %s %s\n",name.UTF8String,[info[NSAccessibilityAnnouncementKey] description].UTF8String ?: "");
}
__attribute__((used,section("__DATA,__interpose"))) static struct { const void *new, *old; } swaps[] = {{(const void *)said,(const void *)NSAccessibilityPostNotificationWithUserInfo}};

#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static BOOL blank(id v) { return !v || ([v isKindOfClass:NSString.class] && (![v length] || [v isEqual:@"AXUnknown"])); }
// What was set on the control behind a cell, on the element itself, then what AppKit makes up.
static id ask(id e, NSString *what, SEL own) {
    id v = nil;
    for (id from in [e isKindOfClass:NSCell.class] ? @[[(NSCell *)e controlView] ?: e,e] : @[e]) if (blank(v) && own && [from respondsToSelector:own]) v = ((id (*)(id, SEL))[from methodForSelector:own])(from,own);
    @try { if (blank(v) && [[e accessibilityAttributeNames] containsObject:what]) v = [e accessibilityAttributeValue:what]; } @catch (NSException *x) {}
    return v;
}
static BOOL yes(id e, SEL own) {
    for (id from in [e isKindOfClass:NSCell.class] ? @[[(NSCell *)e controlView] ?: e,e] : @[e]) if ([from respondsToSelector:own] && ((BOOL (*)(id, SEL))[from methodForSelector:own])(from,own)) return YES;
    return NO;
}
static NSString *line(id e) {
    NSMutableString *s = [ask(e,@"AXRole",@selector(accessibilityRole)) ?: @"?" mutableCopy];
    NSString *kind = ask(e,@"AXSubrole",@selector(accessibilitySubrole)), *name = ask(e,@"AXIdentifier",@selector(accessibilityIdentifier)), *label = ask(e,@"AXDescription",@selector(accessibilityLabel)), *title = ask(e,@"AXTitle",@selector(accessibilityTitle)), *help = ask(e,@"AXHelp",@selector(accessibilityHelp)), *hold = ask(e,@"AXPlaceholderValue",@selector(accessibilityPlaceholderValue));
    if (kind.length && ![kind isEqual:@"AXUnknown"]) [s appendFormat:@"/%@",kind];
    if (name.length && ![name hasPrefix:@"_NS"]) [s appendFormat:@" #%@",name];
    if (label.length) [s appendFormat:@" “%@”",label];
    if (title.length && ![title isEqual:label]) [s appendFormat:@" title“%@”",title];
    id value = ask(e,@"AXValue",@selector(accessibilityValue));
    if (value) { NSString *v = [[value description] stringByReplacingOccurrencesOfString:@"\n" withString:@"⏎"]; [s appendFormat:@" =%@",v.length>90 ? [[v substringToIndex:90] stringByAppendingString:@"…"] : v]; }
    if (hold.length) [s appendFormat:@" placeholder“%@”",hold];
    if (help.length && ![help isEqual:label]) [s appendFormat:@" help“%@”",help];
    if (yes(e,@selector(isAccessibilitySelected))) [s appendString:@" selected"];
    if (yes(e,@selector(isAccessibilityModal))) [s appendString:@" modal"];
    if ([e isKindOfClass:NSCell.class] && !yes(e,@selector(isAccessibilityEnabled)) && ![e isKindOfClass:NSText.class]) [s appendString:@" off"];
    for (NSAccessibilityCustomAction *a in ask(e,@"",@selector(accessibilityCustomActions))) [s appendFormat:@" [%@]",a.name];
    NSView *v = [e isKindOfClass:NSCell.class] ? [(NSCell *)e controlView] : [e isKindOfClass:NSView.class] ? e : nil;
    if (v.menu) [s appendString:@" menu"];
    if (v && (frames || v.bounds.size.width<1 || v.bounds.size.height<1)) [s appendFormat:@" (%.0fx%.0f)",v.bounds.size.width,v.bounds.size.height];
    return s;
}
static void walk(id e, int depth) {
    if (depth>30) return;
    if ([ask(e,@"AXRole",@selector(accessibilityRole)) isEqual:@"AXScrollBar"]) return;
    fprintf(out,"%*s%s\n",depth*2,"",line(e).UTF8String);
    if ([e isKindOfClass:NSCell.class]) return;
    NSArray *parts = ask(e,@"",@selector(accessibilityChildrenInNavigationOrder)) ?: ask(e,@"AXChildren",@selector(accessibilityChildren));
    for (id child in NSAccessibilityUnignoredChildren(parts ?: @[])) walk(child,depth+1);
}
static void tell(NSWindow *w) { for (id part in NSAccessibilityUnignoredChildren(@[w.contentView])) walk(part,0); }
static NSWindow *hold(NSView *pop) {
    if (pop.window) return pop.window;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:pop.bounds styleMask:0 backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    w.contentView = pop;
    return w;
}
static BOOL seen(NSView *v) {
    if (v.hiddenOrHasHiddenAncestor) return NO;
    for (NSView *p = v; p; p = p.superview) if (p.alphaValue==0) return NO;
    NSRect r = [v convertRect:v.bounds toView:nil];
    // What a scroll view has clipped away is not on screen either.
    return !NSIsEmptyRect(v.visibleRect) && NSIntersectsRect(r,v.window.contentView.superview.bounds);
}
static NSString *who(NSResponder *r) {
    if ([r isKindOfClass:NSTextView.class] && [(NSTextView *)r isFieldEditor]) r = (id)[(NSTextView *)r delegate];
    if (r==root) return @"the list";
    if ([r isKindOfClass:NSWindow.class]) return @"the window";
    if (![r isKindOfClass:NSView.class]) return NSStringFromClass(r.class);
    NSView *v = (id)r;
    for (NSString *k in store) if (store[k]==v) return [NSString stringWithFormat:@"%@ “%@”%@",k,v.accessibilityLabel ?: @"",seen(v) ? @"" : @" NOT SEEN"];
    return [NSString stringWithFormat:@"%@ #%@ “%@”%@",v.className,v.accessibilityIdentifier,v.accessibilityLabel ?: @"",seen(v) ? @"" : @" NOT SEEN"];
}
static void shot(NSView *frame, NSString *name) {
    [frame layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithFormat:@"%s/%@.png",getenv("ACCESS_OUT"),name] atomically:YES];
}

static void answer(Class c, SEL s, BOOL yes) {
    Method m = class_getInstanceMethod(c,s);
    if (m) method_setImplementation(m,imp_implementationWithBlock(^BOOL(id w) { return yes; }));
}

@interface InkFilm : NSObject
@end
@implementation InkFilm
+ (void)load {
    // Keyboard Navigation in System Settings, which lets Tab reach buttons.
    answer(NSApplication.class,@selector(isFullKeyboardAccessEnabled),YES);
    answer(NSWindow.class,NSSelectorFromString(@"_allowsAnyValidResponder"),YES);
    if (getenv("ACCESS_CONTRAST")) answer(NSWorkspace.class,@selector(accessibilityDisplayShouldIncreaseContrast),YES);
    if (getenv("ACCESS_UNCOLOURED")) answer(NSWorkspace.class,@selector(accessibilityDisplayShouldDifferentiateWithoutColor),YES);
}
+ (void)run:(NSMutableDictionary *)db {
    store = db;
    root = [db[@"panel"] window].contentView;
    out = fopen(getenv("ACCESS_LOG"),"w");
    NSWindow *window = root.window;
    __block NSWindow *stage = window;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    method_setImplementation(class_getInstanceMethod(NSWindow.class,@selector(noResponderFor:)),imp_implementationWithBlock(^(id w, SEL what) { fprintf(out,"  ! nobody took %s\n",sel_getName(what)); }));
    void (^act)(id, NSInteger) = ^(id sender, NSInteger tag) { [sender setTag:tag]; [NSApp sendAction:@selector(act:) to:root from:sender]; };
    NSDictionary *keys = @{@"space":@[@" ",@49],@"tab":@[@"\t",@48],@"backtab":@[@"\x19",@48],@"up":@[@"\uF700",@126],@"down":@[@"\uF701",@125],@"left":@[@"\uF702",@123],@"right":@[@"\uF703",@124],@"return":@[@"\r",@36],@"escape":@[@"\x1b",@53]};
    if (window.firstResponder==window) [window makeFirstResponder:root];
    [window recalculateKeyViewLoop];
    [window setAutorecalculatesKeyViewLoop:YES];
    if (getenv("ACCESS_DARK")) act([NSMenuItem new],32);
    for (NSString *step in [[NSProcessInfo.processInfo.environment[@"ACCESS_STEPS"] componentsSeparatedByString:@" "] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length>0"]]) @autoreleasepool {
        NSArray *part = [step componentsSeparatedByString:@":"];
        NSString *verb = part[0], *name = part.count>1 ? part[1] : nil;
        NSView *pop = db[@"reader.popoverView"];
        if ([verb isEqual:@"dump"]) {
            fprintf(out,"\n== %s\n",name.UTF8String);
            tell(part.count>2 ? [db[part[2]] window] : window);
            if (pop && part.count<3) { fprintf(out,"-- popover\n"); tell(hold(pop)); }
            fprintf(out,"keyboard: %s\n",who(stage.firstResponder).UTF8String);
        } else if ([verb isEqual:@"tabs"]) {
            NSWindow *w = [name isEqual:@"settings"] ? [db[@"preferences"] window] : name ? [db[name] window] : window;
            if ([name isEqual:@"popover"]) w = hold(pop);
            if (w.autorecalculatesKeyViewLoop) [w recalculateKeyViewLoop];
            fprintf(out,"\n-- Tab, from %s\n",who(w.firstResponder).UTF8String);
            NSMutableArray *been = [NSMutableArray array];
            for (int i = 0; i<70; i++) {
                NSResponder *r = w.firstResponder;
                if ([r isKindOfClass:NSText.class] && [(NSText *)r isFieldEditor]) r = (id)[(NSText *)r delegate];
                [w selectKeyViewFollowingView:r==w ? w.contentView : (NSView *)r];
                r = w.firstResponder;
                NSString *now = who(r);
                if ([been containsObject:now]) break;
                [been addObject:now];
                fprintf(out,"   %s\n",now.UTF8String);
            }
        } else if ([verb isEqual:@"shot"]) shot(name && part.count>2 ? [[db[part[2]] window] contentView].superview : root.superview,name);
        else if ([verb isEqual:@"popshot"]) shot(pop,name);
        else if ([verb isEqual:@"in"]) stage = [name isEqual:@"main"] ? window : [db[name] window];
        else if ([verb isEqual:@"focus"]) [stage makeFirstResponder:db[name]];
        else if ([verb isEqual:@"keyboard"]) fprintf(out,"keyboard: %s\n",who(stage.firstResponder).UTF8String);
        else if ([verb isEqual:@"show"]) fprintf(out,"%s = %s\n",name.UTF8String,[db[name] description].UTF8String);
        else if ([verb isEqual:@"wait"]) for (int i = 0; i<200 && (i<30 || db[@"ask.token"]); i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        else if ([verb isEqual:@"key"]) {
            NSArray *k = keys[name] ?: @[name,@0];
            NSEventModifierFlags flags = [name isEqual:@"backtab"] ? NSEventModifierFlagShift : 0;
            NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:stage.windowNumber context:nil characters:k[0] charactersIgnoringModifiers:k[0] isARepeat:NO keyCode:[k[1] intValue]];
            // As NSApplication does: key equivalents have the first say.
            if (![stage performKeyEquivalent:e]) [stage sendEvent:e];
            fprintf(out,"%s -> %s\n",name.UTF8String,who(stage.firstResponder).UTF8String);
        } else if ([verb isEqual:@"size"]) {
            NSArray *wide = [name componentsSeparatedByString:@"x"];
            [stage setContentSize:NSMakeSize([wide[0] doubleValue],[wide[1] doubleValue])];
        } else if ([verb isEqual:@"set"]) {
            // As it would stand, without what makes it so.
            store[name] = @([part[2] doubleValue]);
        } else if ([verb isEqual:@"pick"]) {
            NSMenuItem *m = db[name];
            [m.menu performActionForItemAtIndex:[m.menu indexOfItem:m]];
        } else if ([verb isEqual:@"reach"]) {
            // The key itself, as many times as it says or until it gets to the control it names, and how much of
            // what then has the keyboard is on screen. AppKit sends the move to the key window, which this stands in for.
            for (NSString *front in @[@"keyWindow",@"mainWindow"]) method_setImplementation(class_getInstanceMethod(NSApplication.class,NSSelectorFromString(front)),imp_implementationWithBlock(^(id app) { return stage; }));
            NSArray *k = keys[name];
            int times = [part[2] intValue];
            for (int i = 0; i<(times ?: 30) && (times || stage.firstResponder!=db[part[2]]); i++) {
                NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:[name isEqual:@"backtab"] ? NSEventModifierFlagShift : 0 timestamp:0 windowNumber:stage.windowNumber context:nil characters:k[0] charactersIgnoringModifiers:k[0] isARepeat:NO keyCode:[k[1] intValue]];
                if (![stage performKeyEquivalent:e]) [stage sendEvent:e];
                NSResponder *r = stage.firstResponder;
                NSView *v = [r isKindOfClass:NSView.class] ? (id)r : nil;
                BOOL whole = v && !v.hiddenOrHasHiddenAncestor && NSContainsRect(NSInsetRect(v.visibleRect,-0.5,-0.5),v.bounds);
                NSView *frame = stage.contentView.superview;
                NSView *hit = whole ? [frame hitTest:[v convertPoint:NSMakePoint(NSMidX(v.bounds),NSMidY(v.bounds)) toView:nil]] : nil;
                fprintf(out,"   %s %s %s\n",name.UTF8String,who(r).UTF8String,whole && [hit isDescendantOf:v] ? "whole" : "PART");
            }
        } else if ([verb isEqual:@"type"]) {
            NSTextField *f = db[name];
            f.stringValue = [part[2] stringByReplacingOccurrencesOfString:@"_" withString:@" "];
            [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification object:f];
        } else if ([verb isEqual:@"select"]) [(NSTextView *)db[name] setSelectedRange:NSMakeRange([part[2] integerValue],[part[3] integerValue])];
        else if ([verb isEqual:@"walden"]) {
            act([NSButton new],2);
            NSUInteger i = [db[@"items1"] indexOfObjectPassingTest:^BOOL(NSDictionary *book, NSUInteger n, BOOL *stop) { return [book[@"title"] isEqual:@"Walden"]; }];
            act([NSButton new],1000+i);
        } else if ([verb isEqual:@"menus"]) {
            fprintf(out,"\n== menus\n");
            for (NSMenuItem *m in NSApp.mainMenu.itemArray) for (NSMenuItem *i in m.submenu.itemArray) if (!i.separatorItem) {
                fprintf(out,"%s > %s  %lx %s\n",m.submenu.title.UTF8String,i.title.UTF8String,(unsigned long)i.keyEquivalentModifierMask>>16,i.keyEquivalent.UTF8String);
                if ([m.submenu.title isEqual:@"View"]) for (NSMenuItem *j in i.submenu.itemArray) fprintf(out,"View > %s > %s%s\n",i.title.UTF8String,j.title.UTF8String,j.state ? " (on)" : "");
            }
        } else if ([step hasPrefix:@"#"]) act([NSButton new],[step substringFromIndex:1].integerValue);
        else if ([step hasPrefix:@"="]) act([NSMenuItem new],[step substringFromIndex:1].integerValue);
        else {
            NSButton *b = db[verb];
            if (!b || b.hiddenOrHasHiddenAncestor || !b.enabled) fprintf(out,"!! can't press %s\n",step.UTF8String);
            else [b sendAction:b.action to:b.target];
        }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    fclose(out);
}
@end
