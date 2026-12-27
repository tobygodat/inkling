/* Blood 0.0.19 omits this section, without which libobjc never registers the image's selectors. */
__attribute__((used, section("__DATA,__objc_imageinfo,regular,no_dead_strip")))
static const struct { int version, flags; } image_info = {0, 64};
int ink_image_info(void) { return image_info.flags; }

/* Clang supplies the escaping block descriptor and copy/dispose ABI. */
#include <Block.h>
void *ink_block(void (*call)(void *)) {
    return Block_copy(^(void *object){ call(object); });
}

/* NSURLSessionResponseDisposition is an NSInteger. */
void ink_allow(void (^completion)(long)) { completion(1); }

/* A null request refuses the redirect and delivers the 3xx response itself. */
void ink_follow(void (^completion)(void *), void *request) { completion(request); }

/* CATransaction's completion has no arguments. The probe retains its context
 * through the offscreen paint and releases it in the callback. */
void *ink_paint_block(void *context, void (*call)(void *)) {
    return Block_copy(^{ call(context); });
}

/* The escaping Apple completion blocks take two objects plus a captured context. */
void *ink_pair_block(void *context, void (*call)(void *, void *, void *)) {
    return Block_copy(^(void *first, void *second){ call(context, first, second); });
}
/* UIKit copies actions when it assembles a menu. Carry the action context
   in its block, where Clang supplies the retain and dispose helpers. */
typedef void *InkContext __attribute__((NSObject));
void *ink_context_block(void (*call)(void *), InkContext context) {
    return Block_copy(^(void *sender){ call(context); });
}
void *ink_detent_block(double height) {
    return Block_copy(^double(void *context){ (void)context; return height; });
}

/* A context menu's contents, built before UIKit asks for them. */
void *ink_menu_block(InkContext menu) {
    return Block_copy(^void *(void *suggested){ (void)suggested; return menu; });
}
void *ink_answer_block(int (*call)(void *), InkContext context) {
    return Block_copy(^_Bool(void){ return call(context) != 0; });
}

/* Whether the Mac runs on mains power, and a call on the main run loop whenever that changes.
 * IOKit's power sources aren't in the iPhone SDK, where UIDevice reports the battery instead. */
#include <TargetConditionals.h>
#if TARGET_OS_OSX
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
int ink_on_mains(void) {
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return 0;
    CFStringRef from = IOPSGetProvidingPowerSourceType(info);
    int on = from && CFEqual(from, CFSTR(kIOPSACPowerValue));
    CFRelease(info);
    return on;
}
void ink_watch_mains(void (*call)(void *), void *context) {
    CFRunLoopSourceRef source = IOPSNotificationCreateRunLoopSource(call, context);
    if (!source) return;
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CFRelease(source);
}
#else
int ink_on_mains(void) { return 0; }
void ink_watch_mains(void (*call)(void *), void *context) { (void)call; (void)context; }
#endif

/* VoiceOver, and what the reader has asked the system to make plainer. */
#if TARGET_OS_OSX
#include <objc/message.h>
#include <objc/runtime.h>
extern const CFStringRef NSAccessibilityAnnouncementRequestedNotification, NSAccessibilityAnnouncementKey, NSAccessibilityPriorityKey,
    NSAccessibilityLayoutChangedNotification, NSAccessibilityUIElementsKey;
extern void NSAccessibilityPostNotificationWithUserInfo(void *element, CFStringRef name, CFDictionaryRef info);
static void *workspace(void) { return ((void *(*)(Class, SEL))objc_msgSend)(objc_getClass("NSWorkspace"), sel_registerName("sharedWorkspace")); }
static int shows(const char *what) { return ((BOOL (*)(void *, SEL))objc_msgSend)(workspace(), sel_registerName(what)); }
int ink_voiceover(void) { return shows("isVoiceOverEnabled"); }
void ink_begin_math(void *context) { (void)context; }
void ink_end_math(void) {}
static void *app(void) { return ((void *(*)(Class, SEL))objc_msgSend)(objc_getClass("NSApplication"), sel_registerName("sharedApplication")); }
/* VoiceOver looks again at what is there, and goes to a view if one is given. */
void ink_focus(void *view) {
    const void *key = NSAccessibilityUIElementsKey, *views = view ? CFArrayCreate(NULL, (const void **)&view, 1, &kCFTypeArrayCallBacks) : NULL;
    CFDictionaryRef info = view ? CFDictionaryCreate(NULL, &key, &views, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks) : NULL;
    NSAccessibilityPostNotificationWithUserInfo(app(), NSAccessibilityLayoutChangedNotification, info);
    if (view) { CFRelease(info); CFRelease(views); }
}
void ink_screen_changed(void) { ink_focus(NULL); }
unsigned long long ink_tab_bar_trait(void) { return 0; }
void ink_say(void *words) {
    int loud = 90;
    CFNumberRef high = CFNumberCreate(NULL, kCFNumberIntType, &loud);
    const void *keys[] = {NSAccessibilityAnnouncementKey, NSAccessibilityPriorityKey}, *values[] = {words, high};
    CFDictionaryRef info = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    NSAccessibilityPostNotificationWithUserInfo(app(), NSAccessibilityAnnouncementRequestedNotification, info);
    CFRelease(info);
    CFRelease(high);
}
int ink_contrast(void) { return shows("accessibilityDisplayShouldIncreaseContrast"); }
int ink_uncoloured(void) { return shows("accessibilityDisplayShouldDifferentiateWithoutColor"); }
int ink_bold(void) { return 0; }
int ink_shapes(void) { return 0; }
#else
extern _Bool UIAccessibilityIsVoiceOverRunning(void), UIAccessibilityDarkerSystemColorsEnabled(void), UIAccessibilityShouldDifferentiateWithoutColor(void),
    UIAccessibilityIsBoldTextEnabled(void), UIAccessibilityButtonShapesEnabled(void);
extern void UIAccessibilityPostNotification(unsigned int notification, void *argument);
extern const unsigned int UIAccessibilityScreenChangedNotification;
extern const unsigned int UIAccessibilityLayoutChangedNotification;
extern const unsigned int UIAccessibilityAnnouncementNotification;
extern const unsigned long long UIAccessibilityTraitTabBar;
int ink_voiceover(void) { return UIAccessibilityIsVoiceOverRunning(); }
extern void UIGraphicsPushContext(void *context), UIGraphicsPopContext(void);
void ink_begin_math(void *context) { UIGraphicsPushContext(context); }
void ink_end_math(void) { UIGraphicsPopContext(); }
void ink_screen_changed(void) { UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, 0); }
void ink_focus(void *view) { UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, view); }
unsigned long long ink_tab_bar_trait(void) { return UIAccessibilityTraitTabBar; }
void ink_say(void *words) { UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, words); }
int ink_contrast(void) { return UIAccessibilityDarkerSystemColorsEnabled(); }
int ink_uncoloured(void) { return UIAccessibilityShouldDifferentiateWithoutColor(); }
int ink_bold(void) { return UIAccessibilityIsBoldTextEnabled(); }
int ink_shapes(void) { return UIAccessibilityButtonShapesEnabled(); }
#endif
