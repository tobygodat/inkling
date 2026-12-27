// Loaded into the app in a simulator: opens the first article and, without scrolling, saves the
// screen and the most points in a row, between the bars, where the reading column is one color.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static void later(double seconds, dispatch_block_t work) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}
static UIView *shell(UIView *view) {
    if ([view isKindOfClass:NSClassFromString(@"InkShell")]) return view;
    for (UIView *child in view.subviews) { UIView *found = shell(child); if (found) return found; }
    return nil;
}
static void press(UIView *root, NSInteger tag) {
    UIButton *button = [UIButton new];
    button.tag = tag;
    [UIApplication.sharedApplication sendAction:NSSelectorFromString(@"act:") to:root from:button forEvent:nil];
}
static NSInteger blankBand(UIImage *screen) {
    size_t width = screen.size.width, height = screen.size.height;
    uint8_t *pixels = calloc(width * height, 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, width, height, 8, width * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), screen.CGImage);
    NSInteger best = 0, run = 0;
    for (size_t y = 150; y < height - 130; y++) {
        uint8_t low = 255, high = 0;
        for (size_t x = 30; x < width - 30; x++) {
            uint8_t green = pixels[(y * width + x) * 4 + 1];
            low = MIN(low, green); high = MAX(high, green);
        }
        run = high - low < 10 ? run + 1 : 0;
        best = MAX(best, run);
    }
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    free(pixels);
    return best;
}
static void look(UIView *root, NSDictionary *db, NSString *out) {
    if (![db[@"reader.model"] objectForKey:@"reader.text"]) { later(0.2, ^{ look(root, db, out); }); return; }
    later(3, ^{
        UIWindow *window = root.window;
        UIImage *screen = [[[UIGraphicsImageRenderer alloc] initWithBounds:window.bounds] imageWithActions:^(UIGraphicsImageRendererContext *_) {
            [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:YES];
        }];
        [UIImagePNGRepresentation(screen) writeToFile:[out stringByAppendingString:@".png"] atomically:YES];
        [@(blankBand(screen)).stringValue writeToFile:out atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}
static void begin(void) {
    UIView *root = nil;
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes)
        for (UIWindow *window in scene.windows) root = root ?: shell(window);
    NSMutableDictionary *db = root ? objc_getAssociatedObject(root, sel_registerName("inkStore")) : nil;
    if (![db[@"items0"] count]) { later(0.2, ^{ begin(); }); return; }
    later(1, ^{ press(root, 1000); look(root, db, NSProcessInfo.processInfo.environment[@"FIRST_SCREEN"]); });
}
__attribute__((constructor)) static void start(void) { later(0.5, ^{ begin(); }); }
