#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static UIView *root;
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
    UIControl *button = find(root.window, name);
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
    UIWindow *window = root.window;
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

static void choose(NSInteger i) {
    if (i == 12) {
        act(64);
        later(0.8, ^{
            tap(@"reader-face");
            tap(@"face-1");
            tap(@"reader-face");
            later(0.3, ^{
                shot(@"picker");
                printf("PASS: 12 faces, anchor %ld, highlight %s\n", (long)anchor.integerValue, NSStringFromRange(marked).UTF8String);
                exit(0);
            });
        });
        return;
    }
    act(21);
    later(0.55, ^{
        tap(@"reader-face");
        NSString *key = [NSString stringWithFormat:@"face-%ld", (long)i];
        NSString *face = find(root.window, key).accessibilityLabel;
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
        later(90, ^{ require(NO, @"timed out"); });
    }
    return ink_main(argc, argv);
}
