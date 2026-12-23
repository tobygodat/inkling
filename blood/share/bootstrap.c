/* Register the principal class before Foundation loads the extension. */
extern int ink_register_share(void);
__attribute__((constructor)) static void register_share(void) { ink_register_share(); }
