/* Blood 0.0.19 omits this section, without which libobjc never registers the image's selectors. */
__attribute__((used, section("__DATA,__objc_imageinfo,regular,no_dead_strip")))
static const struct { int version, flags; } image_info = {0, 64};
int ink_image_info(void) { return image_info.flags; }
