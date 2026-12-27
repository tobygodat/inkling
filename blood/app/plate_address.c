#include <arpa/inet.h>
#include <netdb.h>
#include <stdint.h>
#include <string.h>

static int public_v4(uint32_t ip) {
    return ip >> 24 != 0 && ip >> 24 != 10 && ip >> 24 != 127 &&
        ip >> 22 != 0x191 && ip >> 16 != 0xa9fe && ip >> 20 != 0xac1 &&
        ip >> 16 != 0xc0a8 && ip >> 8 != 0xc00000 && ip >> 8 != 0xc00002 &&
        ip >> 8 != 0xc05863 && ip >> 15 != 0x18c24 &&
        ip >> 8 != 0xc63364 && ip >> 8 != 0xcb0071 &&
        ip >> 24 < 224;
}

static int public_address(const struct sockaddr *address) {
    if (address->sa_family == AF_INET) {
        return public_v4(ntohl(((const struct sockaddr_in *)address)->sin_addr.s_addr));
    }
    if (address->sa_family != AF_INET6) return 0;
    const uint8_t *a = ((const struct sockaddr_in6 *)address)->sin6_addr.s6_addr;
    // An IPv6-only network answers for an IPv4 site through NAT64, with the site's address at the end.
    static const uint8_t nat64[12] = {0, 0x64, 0xff, 0x9b};
    if (!memcmp(a, nat64, 12))
        return public_v4((uint32_t)a[12] << 24 | a[13] << 16 | a[14] << 8 | a[15]);
    return (a[0] & 0xe0) == 0x20 && !(a[0] == 0x20 && (a[1] == 2 ||
        (a[1] == 1 && (a[2] < 2 || (a[2] == 13 && a[3] == 184)))));
}

// 1 when every address is public, 0 when one is not, -1 when the name could not be looked up.
int ink_public_host(const char *name, size_t n) {
    if (n > 253 || !n || memchr(name, 0, n)) return 0;
    char host[255];
    memcpy(host, name, n);
    host[n] = 0;
    struct addrinfo *list = NULL;
    struct addrinfo hints = {.ai_socktype = SOCK_STREAM, .ai_flags = AI_NUMERICHOST};
    if (!getaddrinfo(host, NULL, &hints, &list)) {
        freeaddrinfo(list);
        return 0;
    }
    host[n] = '.';
    host[n+1] = 0;
    hints.ai_flags = 0;
    if (getaddrinfo(host, NULL, &hints, &list)) return -1;
    int ok = list != NULL;
    for (struct addrinfo *i = list; i; i = i->ai_next)
        if (!public_address(i->ai_addr)) ok = 0;
    freeaddrinfo(list);
    return ok;
}

void ink_navigation(void (^answer)(long), long decision) { answer(decision); }
