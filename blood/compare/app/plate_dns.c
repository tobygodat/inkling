#include <assert.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <string.h>

static int resolve(const char *host, const char *service, const struct addrinfo *hints, struct addrinfo **out) {
    if (hints->ai_flags == AI_NUMERICHOST) return getaddrinfo(host, service, hints, out);
    const char *address = !strcmp(host, "private.test.") ? "192.168.1.5" : "93.184.216.34";
    int error = getaddrinfo(address, service, hints, out);
    if (!error && !strcmp(host, "mixed.test."))
        error = getaddrinfo("fd00::1", service, hints, &(*out)->ai_next);
    return error;
}

#define getaddrinfo resolve
#include "../../app/plate_address.c"

int main(void) {
    assert(ink_public_host("public.test", 11));
    assert(!ink_public_host("private.test", 12));
    assert(!ink_public_host("mixed.test", 10));
    assert(!ink_public_host("0x7f000001", 10));
    struct sockaddr_in addr = {.sin_family = AF_INET};
    const char *blocked[] = {"0.0.0.0","127.0.0.1","10.10.1.1","172.31.254.1","169.254.169.254",
                            "100.64.0.1","224.0.0.1","192.0.2.1","198.18.0.1","255.255.255.255",NULL};
    for (int i = 0; blocked[i]; i++) {
        assert(inet_pton(AF_INET, blocked[i], &addr.sin_addr) == 1);
        assert(!public_address((struct sockaddr *)&addr));
    }
}
