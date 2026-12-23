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
/* UISheetPresentationControllerDetent takes a CGFloat-returning block. */
void *ink_height_block(double height) {
    return Block_copy(^double(void *context){ return height; });
}
