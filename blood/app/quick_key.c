// The quick note's shortcut. A hot key needs no Accessibility permission, unlike watching what is typed.
#include <TargetConditionals.h>
#include <stdbool.h>
#include <stdint.h>

#if TARGET_OS_OSX
#include <Block.h>
#include <Carbon/Carbon.h>

static EventHotKeyRef held;
static EventHandlerRef listening;
static void (*pressed)(void *);
static void *page;

static OSStatus heard(EventHandlerCallRef next, EventRef event, void *info) {
    pressed(page);
    return noErr;
}

void ink_key_drop(void) {
    if (held) UnregisterEventHotKey(held);
    held = NULL;
}

// Exclusive, so of two inklings that ask for the same keys only the first gets them.
int32_t ink_key_take(uint32_t code, uint32_t modifiers, void *root, void (*callback)(void *)) {
    ink_key_drop();
    page = root;
    pressed = callback;
    if (!listening) {
        EventTypeSpec kind = { kEventClassKeyboard, kEventHotKeyPressed };
        OSStatus status = InstallEventHandler(GetEventDispatcherTarget(), heard, 1, &kind, NULL, &listening);
        if (status) return status;
    }
    return RegisterEventHotKey(code, modifiers, (EventHotKeyID){ 'INKQ', 1 }, GetEventDispatcherTarget(), kEventHotKeyExclusive, &held);
}

// Whether macOS itself answers these keys, as set in System Settings.
bool ink_key_system(uint32_t code, uint32_t modifiers) {
    CFArrayRef all = NULL;
    if (CopySymbolicHotKeys(&all) || !all) return false;
    bool found = false;
    for (CFIndex i = 0; i < CFArrayGetCount(all) && !found; i++) {
        CFDictionaryRef one = CFArrayGetValueAtIndex(all, i);
        CFNumberRef key = CFDictionaryGetValue(one, kHISymbolicHotKeyCode), mask = CFDictionaryGetValue(one, kHISymbolicHotKeyModifiers);
        int32_t k = -1, m = 0;
        if (CFDictionaryGetValue(one, kHISymbolicHotKeyEnabled) != kCFBooleanTrue || !key || !mask) continue;
        CFNumberGetValue(key, kCFNumberSInt32Type, &k);
        CFNumberGetValue(mask, kCFNumberSInt32Type, &m);
        found = k == (int32_t)code && ((uint32_t)m & (cmdKey | shiftKey | optionKey | controlKey)) == modifiers;
    }
    CFRelease(all);
    return found;
}

// The first UTF-16 unit the keyboard in use prints on a key. 0 for a key that prints nothing.
uint32_t ink_key_print(uint32_t code) {
    TISInputSourceRef source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    if (!source) return 0;
    CFDataRef data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
    UInt32 dead = 0;
    UniCharCount count = 0;
    UniChar out[4] = { 0 };
    OSStatus status = data ? UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), code, kUCKeyActionDisplay, 0,
        LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 4, &count, out) : paramErr;
    CFRelease(source);
    return status || count == 0 ? 0 : out[0];
}
// A document opened, or why it couldn't be.
void *ink_file_block(void (*call)(void *, void *)) {
    return Block_copy(^(void *document, bool already, void *error){ call(document, error); });
}
#else
void *ink_file_block(void (*call)(void *, void *)) { return 0; }
void ink_key_drop(void) {}
int32_t ink_key_take(uint32_t code, uint32_t modifiers, void *root, void (*callback)(void *)) { return -1; }
bool ink_key_system(uint32_t code, uint32_t modifiers) { return false; }
uint32_t ink_key_print(uint32_t code) { return 0; }
#endif
