#include <stdint.h>
#include <stddef.h>
#include <string.h>
extern uint64_t ink_url(const uint8_t *, size_t);
int main(void) {
    const char *url = "https://example.org/owned";
    for (int i = 0; i < 10000; ++i)
        if (ink_url((const uint8_t *)url, strlen(url)) != strlen(url)) return 1;
    return 0;
}
