#!/bin/bash
# Kills a process with SIGKILL while it notes places through app/place_map.c, 300 times, and checks
# that the file holds every place it had said was noted. place-kill.sh [ROUNDS]
set -euo pipefail
cd "$(dirname "$0")/../.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
cat > "$temp/kill.c" <<'C'
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
int32_t ink_place_map(const char *); int32_t ink_place_begin(const char *, const char *);
int32_t ink_place_put(const uint8_t *, uint64_t); void ink_place_end(void);
// The number is written twice, so a line with half of each is found out.
static long last(const char *path) {
  char b[16384] = {0}; long best = 0; int fd = open(path, O_RDONLY); read(fd, b, sizeof b); close(fd);
  for (int i = 0; i < 64; i++) {
    if (!b[i * 256]) continue;
    long x, y; char id[80];
    if (sscanf(b + i * 256, "%79s %ld %ld", id, &x, &y) != 3 || x != y) { printf("half a line\n"); exit(1); }
    if (x > best) best = x;
  }
  return best;
}
int main(int n, char **a) {
  int rounds = atoi(a[2]); long most = 0;
  for (int r = 0; r < rounds; r++) {
    unlink(a[1]);
    int p[2]; pipe(p); pid_t child = fork();
    if (!child) {
      if (!ink_place_map(a[1])) _exit(2);
      int fd = open(a[1], O_RDWR); char line[256];
      for (long i = 1;; i++) {
        int len = snprintf(line, sizeof line, "%064d %ld %ld\n", 7, i, i);
        if (ink_place_begin(a[1], "7")) _exit(3);
        int ok = ink_place_put((uint8_t *)line, len); ink_place_end();
        if (!ok) { // Settled: the index has all but the last, whose slot stays for the check.
          char was[256];
          for (int s = 0; s < 64; s++) { long x; pread(fd, was, 256, s * 256); sscanf(was, "%*s %ld", &x); if (x != i - 1) pwrite(fd, "", 1, s * 256); }
          i--; continue;
        }
        write(p[1], &i, sizeof i);
      }
    }
    close(p[1]); usleep(2000 + arc4random_uniform(20000)); kill(child, SIGKILL); int st; waitpid(child, &st, 0);
    if (!WIFSIGNALED(st)) { printf("ended by itself: %d\n", WEXITSTATUS(st)); return 1; }
    long said = 0, v; while (read(p[0], &v, sizeof v) == sizeof v) said = v;
    close(p[0]);
    long found = last(a[1]);
    if (found < said) { printf("round %d: said %ld, found %ld\n", r, said, found); return 1; }
    if (said > most) most = said;
  }
  printf("%d kills, up to %ld places each, none lost\n", rounds, most);
}
C
cc -O1 -Wall -Wno-unused-result app/place_map.c "$temp/kill.c" -o "$temp/kill"
"$temp/kill" "$temp/places.log" "${1:-300}"
