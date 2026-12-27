// A saved chart brought to life where its still sits. It runs the article's own page in a web view that is
// given nothing of the app's: a store in memory that goes with it, no cookies, no bridge, and no network of
// its own. Every request, at its real https address, is answered by LiveLoader below, which checks the
// address first. Written in Objective-C for the blocks and protocols the job is made of.
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

int ink_public_host(const char *name, size_t n);

static const CGFloat PageWidth = 430, PageHeight = 1000;
static const NSUInteger SessionBytes = 268435456;
static const NSTimeInterval StartLimit = 20, ReturnLimit = 0.4;

// Kept apart from everything that waits on the page, which may never answer.
static void after(NSTimeInterval seconds, dispatch_block_t work) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

static NSError *refused(void) { return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost userInfo:nil]; }

static NSURL *acceptable(NSURL *url) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    if ([parts.scheme.lowercaseString isEqual:@"http"]) parts.scheme = @"https";
    NSString *host = parts.host.lowercaseString;
    if (![parts.scheme.lowercaseString isEqual:@"https"] || parts.user || parts.password || (parts.port && parts.port.intValue != 443)) return nil;
    if (![host containsString:@"."] || [host hasSuffix:@"."] || [host hasSuffix:@".local"] || [host hasSuffix:@".localhost"] || host.length > 253) return nil;
    if (![NSCharacterSet.letterCharacterSet characterIsMember:[host characterAtIndex:host.length - 1]]) return nil;
    return parts.URL;
}

@interface LiveLoader : NSObject <WKURLSchemeHandler, NSURLSessionDataDelegate>
@property (nonatomic) NSURL *page;
@property (nonatomic) NSData *html;
@property (nonatomic) NSDictionary *fixtures;
@property (nonatomic) NSMapTable<id<WKURLSchemeTask>, id> *running;
@property (nonatomic) NSMutableArray<id<WKURLSchemeTask>> *held;
@property (nonatomic) NSUInteger bytes, arrived;
@property (nonatomic) BOOL offline, closed;
@end

@implementation LiveLoader
// Answers stay in memory while the app runs, so a chart opened again is quick. Nothing is written down.
+ (NSURLSessionConfiguration *)configuration {
    static NSURLCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [[NSURLCache alloc] initWithMemoryCapacity:67108864 diskCapacity:0 directoryURL:nil]; });
    NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    c.HTTPCookieStorage = nil;
    c.HTTPShouldSetCookies = NO;
    c.URLCredentialStorage = nil;
    c.URLCache = cache;
    c.timeoutIntervalForRequest = 20;
    return c;
}

- (instancetype)init {
    self = [super init];
    _running = [NSMapTable strongToStrongObjectsMapTable];
    _held = [NSMutableArray array];
    return self;
}

- (void)fail:(id<WKURLSchemeTask>)task with:(NSError *)error {
    if (![self.running objectForKey:task]) return;
    [self.running removeObjectForKey:task];
    [task didFailWithError:error];
    [self letGo];
}

// WebKit runs a deferred script without waiting for the page's styles, and a chart that measures itself then
// finds no width. A script is held until the styles asked for with it are in, the order a page expects.
- (BOOL)styling {
    for (id<WKURLSchemeTask> task in self.running) if ([[task.request valueForHTTPHeaderField:@"Accept"] hasPrefix:@"text/css"]) return YES;
    return NO;
}

- (void)letGo {
    if (!self.held.count || self.styling) return;
    NSArray *ready = self.held.copy;
    [self.held removeAllObjects];
    for (id<WKURLSchemeTask> task in ready) {
        if (![self.running objectForKey:task]) continue;
        [self.running removeObjectForKey:task];
        [task didFinish];
    }
}

- (void)answer:(id<WKURLSchemeTask>)task body:(NSData *)body type:(NSString *)type {
    [self.running removeObjectForKey:task];
    [task didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:task.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1"
        headerFields:@{@"Content-Type": type, @"Access-Control-Allow-Origin": @"*"}]];
    [task didReceiveData:body];
    [task didFinish];
}

- (NSString *)typeOf:(NSURL *)url {
    NSDictionary *types = @{@"css": @"text/css", @"json": @"application/json", @"csv": @"text/csv", @"png": @"image/png", @"jpg": @"image/jpeg",
        @"svg": @"image/svg+xml", @"bin": @"application/octet-stream", @"html": @"text/html", @"wasm": @"application/wasm"};
    return types[url.pathExtension.lowercaseString] ?: @"text/javascript";
}

- (void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
    [self.running setObject:NSNull.null forKey:task];
    if (self.html && [task.request.URL isEqual:self.page] && [task.request.HTTPMethod isEqual:@"GET"]) {
        NSData *html = self.html;
        self.html = nil;
        [self answer:task body:html type:@"text/html; charset=utf-8"];
        return;
    }
    NSURL *url = acceptable(task.request.URL);
    if (!url || self.closed || self.bytes > SessionBytes) { [self fail:task with:refused()]; return; }
    if (self.fixtures) {
        NSData *body = self.fixtures[url.absoluteString];
        if (body.length) { self.arrived++; [self answer:task body:body type:[self typeOf:url]]; } else [self fail:task with:refused()];
        return;
    }
    NSMutableURLRequest *request = [task.request mutableCopy];
    request.URL = url;
    request.HTTPShouldHandleCookies = NO;
    [request setValue:nil forHTTPHeaderField:@"Cookie"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        const char *host = url.host.UTF8String;
        int found = ink_public_host(host, strlen(host));
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self.running objectForKey:task]) return;
            if (found != 1) {
                if (found < 0) self.offline = YES;
                [self fail:task with:refused()];
                return;
            }
            NSURLSessionDataTask *load = [self.session dataTaskWithRequest:request];
            objc_setAssociatedObject(load, @selector(running), task, OBJC_ASSOCIATION_RETAIN);
            [self.running setObject:load forKey:task];
            [load resume];
        });
    });
}

- (NSURLSession *)session {
    NSURLSession *s = objc_getAssociatedObject(self, _cmd);
    if (!s) {
        s = [NSURLSession sessionWithConfiguration:LiveLoader.configuration delegate:self delegateQueue:NSOperationQueue.mainQueue];
        objc_setAssociatedObject(self, _cmd, s, OBJC_ASSOCIATION_RETAIN);
    }
    return s;
}

- (void)webView:(WKWebView *)web stopURLSchemeTask:(id<WKURLSchemeTask>)task {
    id load = [self.running objectForKey:task];
    [self.running removeObjectForKey:task];
    if ([load isKindOfClass:NSURLSessionTask.class]) [load cancel];
    [self letGo];
}

- (id<WKURLSchemeTask>)taskFor:(NSURLSessionTask *)load {
    id<WKURLSchemeTask> task = objc_getAssociatedObject(load, @selector(running));
    return [self.running objectForKey:task] == load ? task : nil;
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)load willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))done {
    NSURL *url = [request.URL.scheme.lowercaseString isEqual:@"https"] ? acceptable(request.URL) : nil;
    if (!url) { [load cancel]; done(nil); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        const char *host = url.host.UTF8String;
        BOOL ok = ink_public_host(host, strlen(host)) == 1;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) [load cancel];
            done(ok ? request : nil);
        });
    });
}

- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)load didReceiveResponse:(NSURLResponse *)response
        completionHandler:(void (^)(NSURLSessionResponseDisposition))done {
    id<WKURLSchemeTask> task = [self taskFor:load];
    done(task ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
    if (!task) return;
    self.arrived++;
    NSHTTPURLResponse *from = (NSHTTPURLResponse *)response;
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    // The body has been decoded by now, and a cookie would have nowhere to go.
    NSSet *skip = [NSSet setWithArray:@[@"content-encoding", @"content-length", @"set-cookie", @"link"]];
    [from.allHeaderFields enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        if (![skip containsObject:key.lowercaseString]) fields[key] = value;
    }];
    [task didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:from.URL statusCode:from.statusCode HTTPVersion:@"HTTP/1.1" headerFields:fields]];
}

- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)load didReceiveData:(NSData *)data {
    id<WKURLSchemeTask> task = [self taskFor:load];
    if (!task) return;
    self.bytes += data.length;
    if (self.bytes > SessionBytes) { [load cancel]; [self fail:task with:refused()]; return; }
    [task didReceiveData:data];
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)load didCompleteWithError:(NSError *)error {
    id<WKURLSchemeTask> task = [self taskFor:load];
    if (!task) return;
    if (error) {
        if (error.code == NSURLErrorNotConnectedToInternet || error.code == NSURLErrorCannotFindHost) self.offline = YES;
        [self fail:task with:error];
        return;
    }
    if ([load.response.MIMEType containsString:@"javascript"] && self.styling) { [self.held addObject:task]; return; }
    [self.running removeObjectForKey:task];
    [task didFinish];
    [self letGo];
}

- (void)close {
    self.closed = YES;
    [self.running removeAllObjects];
    [self.held removeAllObjects];
    [objc_getAssociatedObject(self, @selector(session)) invalidateAndCancel];
}
@end

static BOOL handles_nothing(id self, SEL _cmd, NSString *scheme) { return NO; }

// WebKit keeps https for itself unless it believes it has no loader for it. Its answer is changed for these
// two calls on the main thread and put back at once. If a later system still refuses, there is no live
// chart, and the still opens instead.
static BOOL take_web(WKWebViewConfiguration *config, LiveLoader *loader) {
    Method handles = class_getClassMethod(WKWebView.class, @selector(handlesURLScheme:));
    IMP before = method_setImplementation(handles, (IMP)handles_nothing);
    BOOL taken = YES;
    @try {
        [config setURLSchemeHandler:loader forURLScheme:@"https"];
        [config setURLSchemeHandler:loader forURLScheme:@"http"];
    } @catch (NSException *e) { taken = NO; }
    method_setImplementation(handles, before);
    return taken;
}

static BOOL drawn(CGImageRef image) {
    enum { Side = 96 };
    static unsigned char p[Side * Side * 4];
    memset(p, 255, sizeof p);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(p, Side, Side, 8, Side * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(c, CGRectMake(0, 0, Side, Side), image);
    CGContextRelease(c);
    CGColorSpaceRelease(space);
    // Away from the edge, where a page may rule a border round an empty box.
    const unsigned char *middle = p + (Side / 2 * Side + Side / 2) * 4;
    for (int y = 4; y < Side - 4; y++) for (int x = 4; x < Side - 4; x++) for (int k = 0; k < 3; k++)
        if (abs(p[(y * Side + x) * 4 + k] - middle[k]) > 12) return YES;
    return NO;
}

@class InkLiveChart;
@interface LivePage : UIViewController
@property (nonatomic, weak) InkLiveChart *chart;
@property (nonatomic) UIButton *done, *browser;
@end

@interface InkLiveChart : UIView <WKNavigationDelegate, WKUIDelegate>
@property (nonatomic) NSDictionary *info;
@property (nonatomic, weak) UIView *root;
@property (nonatomic) LiveLoader *loader;
@property (nonatomic) WKWebView *web;
@property (nonatomic) UIActivityIndicatorView *wheel;
@property (nonatomic) UIButton *expand;
@property (nonatomic) UIView *disc, *veil;
@property (nonatomic, weak) LivePage *page;
@property (nonatomic) CGRect box, whole;
@property (nonatomic) CGFloat viewport;
@property (nonatomic) CFTimeInterval began, found;
@property (nonatomic) BOOL shown, fresh, closed, wide;
- (void)leave;
- (CGFloat)scale;
- (CGPoint)originAt:(CGFloat)k;
@end

static NSString *const Lock = @"for(const n of ['RTCPeerConnection','webkitRTCPeerConnection','WebTransport','WebSocket','RTCDataChannel','Notification'])"
    "try{Object.defineProperty(window,n,{value:undefined,configurable:false,writable:false})}catch{}";
// The first rule also covers preconnect, which would otherwise open a connection the loader never sees.
static NSString *const Rules = @"[{\"trigger\":{\"url-filter\":\".*\",\"resource-type\":[\"ping\"]},\"action\":{\"type\":\"block\"}},"
    "{\"trigger\":{\"url-filter\":\"^wss?:\"},\"action\":{\"type\":\"block\"}},"
    "{\"trigger\":{\"url-filter\":\"^[a-z]+://[0-9.]+[:/]\"},\"action\":{\"type\":\"block\"}},"
    "{\"trigger\":{\"url-filter\":\"^[a-z]+://\\\\[\"},\"action\":{\"type\":\"block\"}},"
    "{\"trigger\":{\"url-filter\":\"^[a-z]+://[^/.]+[:/]\"},\"action\":{\"type\":\"block\"}},"
    "{\"trigger\":{\"url-filter\":\"^[a-z]+://[^/]*\\\\.local[:/]\"},\"action\":{\"type\":\"block\"}}]";

@implementation InkLiveChart
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    _wheel = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _wheel.hidesWhenStopped = YES;
    // Only a load slow enough to notice shows that it is loading.
    [_wheel performSelector:@selector(startAnimating) withObject:nil afterDelay:0.25];
    _veil = [[UIView alloc] initWithFrame:self.bounds];
    _veil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_veil];
    [self addSubview:_wheel];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(stop) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(squeeze) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    self.accessibilityIdentifier = @"chart.live";
    return self;
}

- (void)start:(NSDictionary *)info {
    if (self.closed) return;
    self.info = info;
    self.root = info[@"root"];
    if (!self.fresh) {
        __weak InkLiveChart *me = self;
        after(StartLimit, ^{ if (!me.shown) [me give]; });
    }
    self.began = CACurrentMediaTime();
    [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:@"InkLive" encodedContentRuleList:Rules
        completionHandler:^(WKContentRuleList *rules, NSError *error) {
            if (self.closed) return;
            if (rules) [self load:rules]; else [self give];
        }];
}

- (void)load:(WKContentRuleList *)rules {
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
    config.allowsInlineMediaPlayback = YES;
    config.allowsAirPlayForMediaPlayback = NO;
    config.preferences.javaScriptCanOpenWindowsAutomatically = NO;
    [config.userContentController addContentRuleList:rules];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:Lock injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
    LiveLoader *loader = [LiveLoader new];
    loader.page = [NSURL URLWithString:self.info[@"url"]];
    loader.html = self.fresh ? nil : self.info[@"html"];
    loader.fixtures = self.info[@"fixtures"];
    self.loader = loader;
    if (!loader.page || !take_web(config, loader)) { [self give]; return; }
    WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, PageWidth, PageHeight) configuration:config];
    web.navigationDelegate = self;
    web.UIDelegate = self;
    web.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    web.allowsLinkPreview = NO;
    web.scrollView.scrollEnabled = NO;
    web.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    // Beneath the still until it is ready, where the page still lays out and animates.
    self.veil.alpha = 0.011;
    web.userInteractionEnabled = NO;
    self.web = web;
    self.clipsToBounds = YES;
    [self.veil addSubview:web];
    [web loadRequest:[NSURLRequest requestWithURL:loader.page]];
    [self performSelector:@selector(look) withObject:nil afterDelay:0.3];
}

- (void)look {
    if (self.closed || self.shown) return;
    CFTimeInterval waited = CACurrentMediaTime() - self.began;
    BOOL idle = !self.loader.running.count;
    if (self.loader.offline && !self.loader.arrived && idle) { [self give]; return; }
    if (idle && !self.web.loading && waited > 6) {
        [self retry];
        return;
    }
    if (self.web.loading && waited < 12) { [self performSelector:@selector(look) withObject:nil afterDelay:0.15]; return; }
    NSData *want = [NSJSONSerialization dataWithJSONObject:@[self.info[@"index"], self.info[@"before"], self.info[@"after"]] options:0 error:nil];
    NSString *find = [NSString stringWithFormat:@"globalThis.inkLive=true;\n%@;\nplateFind(...%@)", self.info[@"script"],
        [[NSString alloc] initWithData:want encoding:NSUTF8StringEncoding]];
    WKWebView *web = self.web;
    [web evaluateJavaScript:find inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id result, NSError *error) {
        if (self.closed || web != self.web) return;
        if ([self read:result]) {
            [self fit];
            [self performSelector:@selector(settle) withObject:nil afterDelay:0.15];
        } else [self performSelector:@selector(look) withObject:nil afterDelay:0.35];
    }];
}

// The saved page may be older than the scripts it asks for, so the site's own copy gets one try.
- (void)retry {
    if (self.fresh || self.loader.offline || self.loader.fixtures) { [self give]; return; }
    self.fresh = YES;
    [self clear];
    [self start:self.info];
}

- (BOOL)read:(id)text {
    if (![text isKindOfClass:NSString.class] || ![text length]) return NO;
    NSDictionary *at = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![at isKindOfClass:NSDictionary.class]) return NO;
    CGFloat viewport = [at[@"viewport"] doubleValue], w = [at[@"w"] doubleValue], h = [at[@"h"] doubleValue];
    if (!(viewport >= 200 && w > 32 && h > 24)) return NO;
    self.viewport = viewport;
    CGFloat scale = PageWidth / viewport;
    self.box = CGRectMake([at[@"x"] doubleValue] * scale, [at[@"y"] doubleValue] * scale, w * scale, h * scale);
    NSDictionary *all = at[@"whole"];
    self.whole = [all isKindOfClass:NSDictionary.class] ? CGRectMake([all[@"x"] doubleValue] * scale, [all[@"y"] doubleValue] * scale,
        [all[@"w"] doubleValue] * scale, [all[@"h"] doubleValue] * scale) : self.box;
    return YES;
}

// Shows the page once what the chart asked for has come, or after a moment if the page never stops asking.
- (void)settle {
    if (self.closed || self.shown) return;
    if (!self.found) self.found = CACurrentMediaTime();
    if (self.loader.running.count && CACurrentMediaTime() - self.found < 2.5) {
        [self performSelector:@selector(settle) withObject:nil afterDelay:0.15];
        return;
    }
    [self.web evaluateJavaScript:@"plateAgain()" inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id result, NSError *error) {
        if (self.closed || self.shown) return;
        [self read:result];
        [self fit];
        if ([self.info[@"item"][@"blank"] boolValue]) { [self show]; return; }
        // A page whose script failed leaves an empty box, which must not replace a good still.
        WKSnapshotConfiguration *part = [WKSnapshotConfiguration new];
        part.rect = self.box;
        part.snapshotWidth = @160;
        [self.web takeSnapshotWithConfiguration:part completionHandler:^(UIImage *image, NSError *error) {
            if (self.closed || self.shown) return;
            if (image && !drawn(image.CGImage)) [self retry]; else [self show];
        }];
    }];
}

- (void)show {
    self.shown = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self.wheel];
    [self.wheel stopAnimating];
    self.web.userInteractionEnabled = YES;
    UIButton *expand = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
    [expand setImage:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right" withConfiguration:size] forState:UIControlStateNormal];
    expand.tintColor = self.info[@"ink"];
    UIView *disc = [[UIView alloc] initWithFrame:CGRectMake(8, 8, 28, 28)];
    disc.backgroundColor = [self.info[@"ground"] colorWithAlphaComponent:0.86];
    disc.layer.cornerRadius = 14;
    disc.userInteractionEnabled = NO;
    disc.alpha = 0;
    self.disc = disc;
    [self addSubview:disc];
    expand.accessibilityLabel = @"Open the live page full screen";
    expand.accessibilityIdentifier = @"chart.expand";
    [expand addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    expand.alpha = 0;
    self.expand = expand;
    [self addSubview:expand];
    [self setNeedsLayout];
    [UIView animateWithDuration:0.22 animations:^{
        self.veil.alpha = 1;
        expand.alpha = disc.alpha = 1;
        if (self.over) self.backgroundColor = self.info[@"ground"];
    }];
    if (!CGRectEqualToRect(self.whole, self.box)) {
        self.wide = YES;
        if (UIAccessibilityIsReduceMotionEnabled()) [self fit];
        else [UIView animateWithDuration:0.45 delay:0.12 usingSpringWithDamping:1 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ [self fit]; } completion:nil];
    }
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, self.web);
}

// The part of the page that holds the chart, at the size of the still.
- (void)fit {
    if (!self.web || self.page || self.box.size.width <= 0) return;
    self.web.layer.anchorPoint = CGPointZero;
    self.web.bounds = CGRectMake(0, 0, PageWidth, PageHeight);
    CGFloat k = self.scale;
    self.web.transform = CGAffineTransformMakeScale(k, k);
    self.web.layer.position = [self originAt:k];
}

// In place of the page's own drawings and their caption, rather than of a still.
- (BOOL)over { return self.info[@"item"][@"last"] != nil; }

// At first exactly over the still, then drawn back just enough to bring in the chart's own controls.
- (CGRect)part { return self.wide ? self.whole : self.box; }
- (CGFloat)scale {
    CGRect part = self.part;
    return MIN(self.bounds.size.width / part.size.width, self.wide ? self.bounds.size.height / part.size.height : CGFLOAT_MAX);
}
- (CGPoint)originAt:(CGFloat)k {
    CGRect part = self.part;
    CGFloat x = (self.bounds.size.width - part.size.width * k) / 2, y = self.wide && !self.over ? (self.bounds.size.height - part.size.height * k) / 2 : 0;
    return CGPointMake(x - part.origin.x * k, y - part.origin.y * k);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.wheel.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    self.expand.frame = CGRectMake(self.bounds.size.width - 44, 0, 44, 44);
    self.disc.center = self.expand.center;
    if (self.over) {
        // A caption longer than the one it covers fades out rather than ending through a line.
        CAGradientLayer *fade = (CAGradientLayer *)self.veil.layer.mask ?: [CAGradientLayer layer];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        fade.frame = self.bounds;
        fade.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
        fade.startPoint = CGPointMake(0.5, MAX(0, 1 - 20 / MAX(20, self.bounds.size.height)));
        fade.endPoint = CGPointMake(0.5, 1);
        self.veil.layer.mask = fade;
        [CATransaction commit];
    }
    [self fit];
}

// Nothing live to show, so the saved chart opens as it always has.
- (void)give {
    if (self.closed) return;
    UIView *root = self.root;
    id item = self.info[@"item"];
    [self stop];
    SEL open = NSSelectorFromString(@"readerChart:");
    if (root.window && [root respondsToSelector:open]) [root performSelector:open withObject:item afterDelay:0];
}

- (void)clear {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    self.web.navigationDelegate = nil;
    [self.web stopLoading];
    [self.web removeFromSuperview];
    [self.loader close];
    self.web = nil;
    self.found = 0;
}

- (void)stop {
    if (self.closed) return;
    self.closed = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self.wheel];
    LivePage *page = self.page;
    [self clear];
    [page dismissViewControllerAnimated:NO completion:nil];
    [self removeFromSuperview];
}

- (void)squeeze { if (!self.page) [self stop]; }
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)open {
    UIResponder *parent = self.root;
    while (parent && ![parent isKindOfClass:UIViewController.class]) parent = parent.nextResponder;
    UIViewController *over = (UIViewController *)parent;
    if (!self.shown || self.page || !over || over.presentedViewController) return;
    LivePage *page = [LivePage new];
    page.chart = self;
    page.modalPresentationStyle = UIModalPresentationOverFullScreen;
    self.page = page;
    [over presentViewController:page animated:NO completion:nil];
}

- (void)leave { [self.page performSelector:@selector(close)]; }

- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    NSURL *url = action.request.URL;
    if (action.targetFrame && !action.targetFrame.mainFrame) { decide(WKNavigationActionPolicyAllow); return; }
    NSString *here = [web.URL.absoluteString componentsSeparatedByString:@"#"].firstObject;
    BOOL same = !web.URL || (url.fragment && [[url.absoluteString componentsSeparatedByString:@"#"].firstObject isEqual:here]);
    BOOL first = [url isEqual:self.loader.page] && !self.shown;
    decide(same || first ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
    if (!same && !first && action.navigationType == WKNavigationTypeLinkActivated && self.page) [self browse:url];
}

- (void)browse:(NSURL *)url {
    if (self.loader.fixtures || ![url.scheme.lowercaseString isEqual:@"https"]) return;
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web { [self stop]; }

- (void)webView:(WKWebView *)web requestMediaCapturePermissionForOrigin:(WKSecurityOrigin *)origin initiatedByFrame:(WKFrameInfo *)frame
        type:(WKMediaCaptureType)type decisionHandler:(void (^)(WKPermissionDecision))decide { decide(WKPermissionDecisionDeny); }

- (void)webView:(WKWebView *)web requestDeviceOrientationAndMotionPermissionForOrigin:(WKSecurityOrigin *)origin initiatedByFrame:(WKFrameInfo *)frame
        decisionHandler:(void (^)(WKPermissionDecision))decide { decide(WKPermissionDecisionDeny); }
@end

// The same page, grown from its place in the article to the whole screen, and put back on the way out.
@implementation LivePage
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:self.chart.info[@"ink"] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont fontWithName:@"Inter-Medium" size:16];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    b.alpha = 0;
    [self.view addSubview:b];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.done = [self button:@"Done" action:@selector(close)];
    self.done.accessibilityIdentifier = @"live.close";
    self.browser = [self button:@"Open in browser ↗" action:@selector(browse)];
    self.browser.accessibilityIdentifier = @"live.browser";
}

- (CGRect)area {
    UIEdgeInsets safe = self.view.window.safeAreaInsets;
    CGSize s = self.view.bounds.size;
    return CGRectMake(0, safe.top + 48, s.width, s.height - safe.top - 48);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    InkLiveChart *chart = self.chart;
    WKWebView *web = chart.web;
    if (!web) { [self dismissViewControllerAnimated:NO completion:nil]; return; }
    CGRect area = self.area;
    self.done.frame = CGRectMake(area.size.width - 84, area.origin.y - 48, 76, 48);
    self.browser.frame = CGRectMake(6, area.origin.y - 48, 176, 48);
    CGPoint from = [chart convertPoint:web.layer.position toView:self.view];
    CGFloat k = area.size.width / PageWidth, tall = area.size.height / k;
    [self.view insertSubview:web atIndex:0];
    web.layer.position = from;
    // The chart stays at the height it had, as near as the taller window allows.
    CGFloat top = area.origin.y + (area.size.height - chart.box.size.height * k) / 2 - chart.box.origin.y * k;
    top = MAX(MIN(top, area.origin.y), area.origin.y + area.size.height - PageHeight * k);
    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    void (^grow)(void) = ^{
        self.view.backgroundColor = chart.info[@"ground"];
        web.transform = CGAffineTransformMakeScale(k, k);
        web.layer.position = CGPointMake(0, top);
        self.done.alpha = self.browser.alpha = 1;
    };
    void (^settle)(BOOL) = ^(BOOL finished) {
        if (chart.closed) return;
        CGPoint offset = web.scrollView.contentOffset;
        CGFloat shift = (area.origin.y - top) / k;
        web.bounds = CGRectMake(0, 0, PageWidth, tall);
        web.layer.position = area.origin;
        web.scrollView.scrollEnabled = YES;
        CGFloat most = MAX(0, web.scrollView.contentSize.height - tall);
        web.scrollView.contentOffset = CGPointMake(offset.x, MIN(MAX(0, offset.y + shift), most));
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, self.done);
    };
    if (still) {
        web.alpha = 0;
        [UIView performWithoutAnimation:grow];
        self.view.alpha = 0;
        web.alpha = 1;
        [UIView animateWithDuration:0.18 animations:^{ self.view.alpha = 1; } completion:settle];
    } else [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.92 initialSpringVelocity:0 options:0 animations:grow completion:settle];
}

- (void)browse { [self.chart browse:self.chart.loader.page]; }

- (void)close {
    InkLiveChart *chart = self.chart;
    WKWebView *web = chart.web;
    if (!web || !self.view.userInteractionEnabled) return;
    self.view.userInteractionEnabled = NO;
    web.scrollView.scrollEnabled = NO;
    [web.scrollView setZoomScale:web.scrollView.minimumZoomScale animated:NO];
    // The page is asked where its chart is now, but not waited for: one that can't answer gives way to the still.
    __block BOOL answered = NO;
    after(ReturnLimit, ^{
        if (answered || chart.closed) return;
        answered = YES;
        [UIView animateWithDuration:0.12 animations:^{ self.view.alpha = 0; } completion:^(BOOL finished) { [chart stop]; }];
    });
    // Back to the window the chart was measured in, whose extra height falls below the screen, and measured again there.
    CGPoint top = web.layer.position;
    web.bounds = CGRectMake(0, 0, PageWidth, PageHeight);
    web.layer.position = top;
    [web callAsyncJavaScript:@"await new Promise(r => setTimeout(r, 50)); return plateAgain()" arguments:nil inFrame:nil
        inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id result, NSError *error) {
        if (answered || chart.closed) return;
        answered = YES;
        [chart read:result];
        CGFloat k = chart.scale;
        CGPoint origin = [chart originAt:k], home = [chart convertPoint:origin toView:self.view];
        CGRect seen = CGRectMake(-origin.x / k, -origin.y / k, chart.bounds.size.width / k, chart.bounds.size.height / k);
        void (^back)(void) = ^{
            if (UIAccessibilityIsReduceMotionEnabled()) { self.view.alpha = 0; return; }
            self.view.backgroundColor = UIColor.clearColor;
            self.done.alpha = self.browser.alpha = 0;
            web.transform = CGAffineTransformMakeScale(k, k);
            web.layer.position = home;
            web.layer.mask.frame = seen;
        };
        CALayer *mask = [CALayer layer];
        mask.backgroundColor = UIColor.blackColor.CGColor;
        mask.frame = web.bounds;
        web.layer.mask = mask;
        [UIView animateWithDuration:0.34 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0 options:0 animations:back completion:^(BOOL finished) {
            if (chart.closed) return;
            web.layer.mask = nil;
            chart.page = nil;
            [chart.veil addSubview:web];
            [chart fit];
            [self dismissViewControllerAnimated:NO completion:nil];
        }];
    }];
}

- (BOOL)accessibilityPerformEscape { [self close]; return YES; }
@end
