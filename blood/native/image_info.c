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
