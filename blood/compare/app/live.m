// Loaded only by plates.py into the snapshots build. Runs a hostile page in the app's own live chart view,
// over its real loader, with things planted in the app that the page must not see.
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>

@protocol InkLive
- (void)start:(NSDictionary *)info;
- (NSURLSession *)session;
- (void)open;
- (void)leave;
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
        newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))done;
@end

static NSMutableDictionary *result;
static NSString *env(NSString *name) { return NSProcessInfo.processInfo.environment[name]; }

static void after(double seconds, dispatch_block_t work) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

static void finish(void) {
    [[NSJSONSerialization dataWithJSONObject:result options:0 error:nil] writeToFile:env(@"LIVE_OUT") atomically:YES];
}

// The loader's own redirect and certificate checks, asked directly.
static void network(id loader) {
    NSURLSession *session = [(id<InkLive>)loader session];
    NSURLSessionDataTask *idle = [session dataTaskWithURL:[NSURL URLWithString:@"https://example.invalid/"]];
    NSMutableArray *redirects = [NSMutableArray array];
    result[@"redirects"] = redirects;
    for (NSString *to in @[@"https://127.0.0.1/", @"https://live.localhost/", @"http://example.com/"])
        [(id<InkLive>)loader URLSession:session task:idle willPerformHTTPRedirection:[NSHTTPURLResponse new] newRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:to]]
            completionHandler:^(NSURLRequest *next) { [redirects addObject:@(next != nil)]; }];
    NSURL *wrong = [NSURL URLWithString:[NSString stringWithFormat:@"https://127.0.0.1:%@/", env(@"LIVE_PORT")]];
    NSURLSession *same = [NSURLSession sessionWithConfiguration:session.configuration];
    [[same dataTaskWithURL:wrong completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ result[@"certificate"] = @(error.code); finish(); });
    }] resume];
}

static void probe(UIView *chart) {
    WKWebView *web = [chart valueForKey:@"web"];
    if (!web) { result[@"page"] = @"The chart stopped"; finish(); return; }
    result[@"shown"] = [chart valueForKey:@"shown"];
    NSString *look = @"const file=await fetch('file:///etc/hosts').then(()=>'read',()=>'refused');"
        "return JSON.stringify({ran:document.querySelector('canvas').getAttribute('aria-label'),cookie:document.cookie,"
        "stored:localStorage.getItem('planted'),bridge:Object.keys(window.webkit?.messageHandlers||{}).length,file,origin,errors:errors.join()})";
    [web callAsyncJavaScript:look arguments:nil inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id text, NSError *error) {
        result[@"page"] = text ? [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : error.description;
        network([chart valueForKey:@"loader"]);
    }];
}

static void closed(UIView *chart, double began, NSString *key, double limit) {
    BOOL gone = [[chart valueForKey:@"closed"] boolValue] && !chart.superview;
    if (gone || CACurrentMediaTime() - began > limit) { result[key] = gone ? @(CACurrentMediaTime() - began) : @-1; finish(); return; }
    after(0.02, ^{ closed(chart, began, key, limit); });
}

// Full screen, and then a script that never ends.
static void stuck(UIView *chart, UIViewController *root) {
    if (![[chart valueForKey:@"shown"] boolValue]) { after(0.1, ^{ stuck(chart, root); }); return; }
    [(id<InkLive>)chart open];
    after(1.5, ^{
        result[@"full"] = @(root.presentedViewController != nil);
        [(WKWebView *)[chart valueForKey:@"web"] evaluateJavaScript:@"for(;;);" completionHandler:nil];
        after(0.5, ^{
            double began = CACurrentMediaTime();
            [(id<InkLive>)chart leave];
            closed(chart, began, @"left", 5);
        });
    });
}

static void begin(void) {
    UIWindow *window = ((UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject).keyWindow;
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{NSHTTPCookieName: @"planted", NSHTTPCookieValue: @"1",
        NSHTTPCookieDomain: @"example.invalid", NSHTTPCookiePath: @"/"}];
    [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
    [WKWebsiteDataStore.defaultDataStore.httpCookieStore setCookie:cookie completionHandler:^{
        UIView *chart = [[NSClassFromString(@"InkLiveChart") alloc] initWithFrame:CGRectMake(20, 200, 350, 300)];
        [window addSubview:chart];
        NSArray *at = [NSJSONSerialization JSONObjectWithData:[env(@"LIVE_AT") dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        NSString *script = [NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"plates" ofType:@"js"] encoding:NSUTF8StringEncoding error:nil];
        [(id<InkLive>)chart start:@{@"url": @"https://example.invalid/tides", @"html": [NSData dataWithContentsOfFile:env(@"LIVE_HTML")],
            @"script": [@"globalThis.inkPlots=true;\n" stringByAppendingString:script], @"index": at[0], @"before": at[1], @"after": at[2],
            @"root": window.rootViewController.view, @"item": @{}, @"ink": UIColor.blackColor, @"ground": UIColor.whiteColor}];
        NSString *mode = env(@"LIVE_MODE");
        if ([mode isEqual:@"start"]) closed(chart, CACurrentMediaTime(), @"gave", 30);
        else if ([mode isEqual:@"full"]) stuck(chart, window.rootViewController);
        else after(14, ^{ probe(chart); });
    }];
}

__attribute__((constructor)) static void setup(void) {
    if (![NSBundle.mainBundle.bundleIdentifier hasPrefix:@"org.inkling-test."]) return;
    result = [NSMutableDictionary dictionary];
    after(1.5, ^{ begin(); });
}
