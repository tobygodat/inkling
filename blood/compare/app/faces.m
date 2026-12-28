#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static UIView *root;
static UIWindow *window;
static NSMutableDictionary *db;
static NSString *original;
static NSRange marked;
static NSNumber *anchor;
static CGFloat top;
static NSString *directory;

static void require(BOOL ok, NSString *message) {
    if (ok) return;
    fprintf(stderr, "FAIL: %s\n", message.UTF8String);
    exit(1);
}

static void act(NSInteger tag) {
    UIButton *sender = [UIButton new];
    sender.tag = tag;
    [UIApplication.sharedApplication sendAction:NSSelectorFromString(@"act:") to:root from:sender forEvent:nil];
}

static UIControl *find(UIView *v, NSString *name) {
    if ([v isKindOfClass:UIControl.class] && [v.accessibilityIdentifier isEqual:name]) return (UIControl *)v;
    for (UIView *child in v.subviews) {
        UIControl *found = find(child, name);
        if (found) return found;
    }
    return nil;
}

static void tap(NSString *name) {
    UIControl *button = find(window, name);
    require(button && button.enabled, name);
    [button sendActionsForControlEvents:UIControlEventTouchUpInside];
}

static void later(double delay, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_SEC), dispatch_get_main_queue(), block);
}

static void ready(dispatch_block_t block) {
    NSDictionary *model = db[@"reader.model"];
    if (!model || model[@"reader.ticket"] != db[@"reader.ticket"] || model[@"reader.goal"] || db[@"reader.editing"] || [db[@"page"] doubleValue] != 1) {
        later(0.04, ^{ ready(block); });
        return;
    }
    later(0.15, block);
}

static void shot(NSString *name) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:window.bounds];
    NSData *png = [renderer PNGDataWithActions:^(UIGraphicsImageRendererContext *context) {
        [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:YES];
    }];
    require([png writeToFile:[directory stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES], name);
}

static void verify(void) {
    NSDictionary *model = db[@"reader.model"];
    UITextView *reader = db[@"reader"];
    require([reader.text isEqual:original], @"text changed");
    require([model[@"reader.anchor"] isEqual:anchor], [NSString stringWithFormat:@"anchor %@ → %@", anchor, model[@"reader.anchor"]]);
    UITextPosition *where = [reader positionFromPosition:reader.beginningOfDocument offset:anchor.integerValue];
    CGFloat y = [reader caretRectForPosition:where].origin.y - reader.contentOffset.y;
    if (!top) top = y;
    require(fabs(y-top) < 10, [NSString stringWithFormat:@"line at %.1f → %.1f", top, y]);
    require([model[@"reader.marks"] integerValue] == 1 && [model[@"reader.mark0"] integerValue] == marked.location &&
            [model[@"reader.length0"] integerValue] == marked.length, @"highlight moved");
    require([reader.textStorage attribute:NSBackgroundColorAttributeName atIndex:marked.location effectiveRange:NULL] != nil,
            @"highlight lost its ink");
}

static void finish(void) {
    printf("PASS: 12 faces, 12 themes, anchor %ld, highlight %s\n", (long)anchor.integerValue, NSStringFromRange(marked).UTF8String);
    exit(0);
}

static void pick(NSString *name, NSUInteger i) {
    UIButton *button = (id)find(window, name);
    require(button.menu.children.count > i, name);
    [button sendAction:(UIAction *)button.menu.children[i]];
}

extern void ink_choice(id);

static void confirm(NSString *button, NSString *name, dispatch_block_t next) {
    tap(button);
    later(0.6, ^{
        UIViewController *vc = window.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        require([vc isKindOfClass:UIAlertController.class], button);
        UIAlertController *alert = (id)vc;
        if (name) {
            require(alert.textFields.firstObject != nil, @"theme name");
            alert.textFields.firstObject.text = name;
        }
        UIAlertAction *action = alert.actions.lastObject;
        [alert dismissViewControllerAnimated:NO completion:^{
            ink_choice(action);
            later(0.35, next);
        }];
    });
}

static void profile(void) {
    act(3);
    later(0.6, ^{
        act(5);
        later(0.6, ^{
            tap(@"profile-appearance");
            later(0.7, ^{
                require(find(window, @"reader-face").enabled, @"appearance in profile");
                tap(@"step-0-1");
                tap(@"step-0-0");
                pick(@"reader-margin", 2);
                require([db[@"reader.margin"] integerValue] == 36, @"profile margins");
                shot(@"profile");
                tap(@"reader-face");
                later(0.5, ^{
                    require(find(window, @"face-1").selected, @"appearance on another tab");
                    shot(@"profile-picker");
                    finish();
                });
            });
        });
    });
}

static void draft(void) {
    act(3);
    later(0.8, ^{
        shot(@"list");
        // The list starts with folders, or the offer of a first one.
        NSUInteger row = [db[@"items2"] indexOfObjectPassingTest:^BOOL(NSDictionary *item, NSUInteger i, BOOL *stop) {
            return [item[@"kind"] isEqual:@"Note"];
        }];
        require(row != NSNotFound, @"a note in the list");
        act(1000 + row);
        later(1, ^{
            UITextView *editor = db[@"writer.editor"];
            require(editor.window && editor.text.length > 10, @"demo draft");
            NSString *text = editor.text.copy;
            act(21);
            later(0.6, ^{
                tap(@"reader-face");
                tap(@"face-1");
                tap(@"typography");
                pick(@"letters", 2);
                act(209);
                later(0.8, ^{
                    require([text isEqual:editor.text], @"restyling edited draft");
                    require([db[@"writer.face"] isEqual:@"Literata"], @"draft typeface");
                    NSDictionary *attrs = [editor.textStorage attributesAtIndex:5 effectiveRange:NULL];
                    require([attrs[NSKernAttributeName] doubleValue]>0, @"draft tracking");
                    shot(@"draft");
                    profile();
                });
            });
        });
    });
}

static void custom(void) {
    confirm(@"theme-copy", @"Quiet", ^{
        require([db[@"theme.dark"][@"name"] isEqual:@"Quiet"], @"low contrast save");
        shot(@"saved");
        UIColorWell *well = (id)find(window, @"theme-Text");
        well.selectedColor = UIColor.whiteColor;
        [well sendActionsForControlEvents:UIControlEventValueChanged];
        tap(@"theme-save");
        require([db[@"theme.dark"][@"ink"] integerValue] == 0xffffff, @"edited ink");
        confirm(@"theme-rename", @"Nocturne", ^{
            require([db[@"theme.dark"][@"name"] isEqual:@"Nocturne"], @"rename");
            confirm(@"theme-copy", @"月光 · A long and unbroken name for a second copy", ^{
                require(find(window, @"theme-7").selected, @"duplicate");
                confirm(@"theme-delete", nil, ^{
                    require(!find(window, @"theme-7") && find(window, @"theme-0").selected, @"delete");
                    act(649);
                    later(0.8, ^{
                        confirm(@"appearance-reset", nil, ^{
                            require(!db[@"theme.dark"] && [db[@"reader.face"] isEqual:@"Source Serif 4"], @"reset");
                            pick(@"appearance-mode", 2);
                            tap(@"dark-theme");
                            later(0.8, ^{
                                tap(@"theme-6");
                                require([db[@"theme.dark"][@"name"] isEqual:@"Nocturne"], @"restore saved theme");
                                shot(@"custom");
                                act(649);
                                later(0.8, ^{ draft(); });
                            });
                        });
                    });
                });
            });
        });
    });
}

static void options(void) {
    act(21);
    later(0.6, ^{
        tap(@"typography");
        later(0.5, ^{
            pick(@"weight", 1);
            pick(@"paragraphs", 2);
            pick(@"letters", 2);
            pick(@"words", 2);
            pick(@"alignment", 1);
            ready(^{
                verify();
                UITextView *reader = db[@"reader"];
                NSDictionary *attrs = [reader.textStorage attributesAtIndex:marked.location effectiveRange:NULL];
                UIFont *font = attrs[NSFontAttributeName];
                NSParagraphStyle *style = attrs[NSParagraphStyleAttributeName];
                require(font.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold, font.fontName);
                require(style.alignment == NSTextAlignmentJustified && style.hyphenationFactor > 0, @"justification");
                CGFloat letters = [attrs[NSKernAttributeName] doubleValue];
                CGFloat space = [[reader.textStorage attribute:NSKernAttributeName atIndex:marked.location+6 effectiveRange:NULL] doubleValue];
                require(letters > 0 && space > letters, @"letter and word spacing");
                shot(@"typography");
                tap(@"appearance-back");
                act(209);
                later(0.6, ^{
                    shot(@"spaced");
                    act(64);
                    later(0.8, ^{
                        shot(@"appearance");
                        tap(@"dark-theme");
                        later(0.8, ^{
                            shot(@"editor");
                            UIColorWell *well = (id)find(window, @"theme-Text");
                            well.selectedColor = [find(window, @"theme-Background") valueForKey:@"selectedColor"];
                            [well sendActionsForControlEvents:UIControlEventValueChanged];
                            require([[db[@"theme.contrast"] text] hasPrefix:@"Low text contrast"], @"missing contrast warning");
                            shot(@"contrast");
                            custom();
                        });
                    });
                });
            });
        });
    });
}

static void paper(NSInteger i) {
    if (i == 12) { options(); return; }
    act(21);
    later(0.55, ^{
        BOOL dark = i >= 6;
        act(dark ? 228 : 227);
        tap(dark ? @"dark-theme" : @"light-theme");
        tap([NSString stringWithFormat:@"theme-%ld", (long)i%6]);
        ready(^{
            verify();
            act(209);
            later(0.65, ^{
                NSString *name = db[dark ? @"theme.dark" : @"theme.light"][@"name"];
                require(name.length > 0, @"missing theme");
                shot(name);
                paper(i+1);
            });
        });
    });
}

static void choose(NSInteger i) {
    if (i == 12) {
        act(64);
        later(0.8, ^{
            tap(@"reader-face");
            later(0.8, ^{
                tap(@"face-1");
                require(find(window, @"face-1").selected, @"the faces stay up");
                shot(@"picker");
                act(649);
                later(0.8, ^{
                    shot(@"settings");
                    act(1);
                    later(0.8, ^{ paper(0); });
                });
            });
        });
        return;
    }
    act(21);
    later(0.55, ^{
        tap(@"reader-face");
        NSString *key = [NSString stringWithFormat:@"face-%ld", (long)i];
        NSString *face = find(window, key).accessibilityLabel;
        tap(key);
        ready(^{
            require([db[@"reader.face"] isEqual:face], face);
            verify();
            UITextView *reader = db[@"reader"];
            UIFont *font = [reader.textStorage attribute:NSFontAttributeName atIndex:marked.location effectiveRange:NULL];
            if (![face isEqual:@"New York"] && ![face isEqual:@"San Francisco"]) require([font.familyName isEqual:face], font.familyName);
            printf("%s: %s\n", face.UTF8String, font.fontName.UTF8String);
            act(209);
            later(0.55, ^{
                verify();
                shot(key);
                choose(i+1);
            });
        });
    });
}

static void start(void) {
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
        UINavigationController *nav = (id)scene.keyWindow.rootViewController;
        root = nav.viewControllers.firstObject.view;
        if (root) break;
    }
    window = root.window;
    db = objc_getAssociatedObject(root, NSSelectorFromString(@"inkStore"));
    require(db != nil, @"no test window");
    act(1000);
    ready(^{
        UITextView *reader = db[@"reader"];
        original = reader.text.copy;
        require([original hasPrefix:@"Walking"], @"expected bundled Walking");
        marked = [original rangeOfString:@"secret of successful"];
        require(marked.location != NSNotFound, @"missing passage");
        reader.selectedRange = marked;
        act(205);
        reader.selectedRange = NSMakeRange(0, 0);
        ready(^{
            reader.contentOffset = CGPointMake(0, 1278);
            later(0.65, ^{
                anchor = db[@"reader.model"][@"reader.anchor"];
                require(anchor.integerValue > 0, @"not scrolled");
                verify();
                choose(0);
            });
        });
    });
}

int ink_main(int, char **);
int main(int argc, char **argv) {
    @autoreleasepool {
        directory = NSProcessInfo.processInfo.environment[@"INKLING_DATA_DIR"];
        require([NSBundle.mainBundle.bundleIdentifier isEqual:@"com.tobygodat.inkling.facesproof"] &&
                [directory hasPrefix:NSTemporaryDirectory()] && [NSProcessInfo.processInfo.environment[@"INKLING_FAKE_AI"] isEqual:@"1"], @"test identity required");
        [NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
        setbuf(stdout, NULL);
        later(1, ^{ start(); });
        later(150, ^{ require(NO, @"timed out"); });
    }
    return ink_main(argc, argv);
}
