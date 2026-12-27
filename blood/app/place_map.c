// The library's places.log, mapped, so noting a place is a store to memory. The system keeps what
// was stored when the app is killed, and no store waits for the disk as a write sometimes does.
// Only the main thread notes a place. Any thread may empty a full slot, through the file.
#include <fcntl.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

enum { SLOT = 256, SLOTS = 64 };
static _Atomic(uint8_t *) map;
static char mapped[1024];
static atomic_int noting, held;
static char changing[SLOT];

// Made on a worker, once. Every byte is on the disk first: a hole could find it full later.
int32_t ink_place_map(const char *path) {
  static atomic_flag once = ATOMIC_FLAG_INIT;
  if (strlen(path) >= sizeof mapped || atomic_flag_test_and_set(&once)) return 0;
  int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
  struct stat s;
  uint8_t zero[SLOT] = {0};
  int ok = fd >= 0 && fstat(fd, &s) == 0;
  for (off_t at = ok ? s.st_size : 0; ok && at < SLOT * SLOTS;) {
    size_t n = SLOT - at % SLOT;
    ok = pwrite(fd, zero, n, at) == (ssize_t)n;
    at += n;
  }
  uint8_t *p = ok ? mmap(0, SLOT * SLOTS, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : MAP_FAILED;
  if (fd >= 0) close(fd);
  if (p == MAP_FAILED) { atomic_flag_clear(&once); return 0; }
  mlock(p, SLOT * SLOTS);
  strcpy(mapped, path);
  atomic_store(&map, p);
  return 1;
}

// 0: go on, then call ink_place_end. 1: that book's text is being replaced, so not now. 2: not mapped.
int32_t ink_place_begin(const char *path, const char *id) {
  if (!atomic_load(&map) || strcmp(mapped, path)) return 2;
  atomic_store(&noting, 1);
  if (!atomic_load(&held) || strcmp(changing, id)) return 0;
  atomic_store(&noting, 0);
  return 1;
}
void ink_place_end(void) { atomic_store(&noting, 0); }

// The first byte goes last, so a slot is either free or whole.
int32_t ink_place_put(const uint8_t *line, uint64_t n) {
  uint8_t *p = atomic_load(&map);
  if (!n || n > SLOT) return 0;
  for (int i = 0; i < SLOTS; i++, p += SLOT) {
    if (atomic_load_explicit((_Atomic uint8_t *)p, memory_order_acquire)) continue;
    memcpy(p + 1, line + 1, n - 1);
    atomic_store_explicit((_Atomic uint8_t *)p, line[0], memory_order_release);
    return 1;
  }
  return 0;
}

// Until it is let go with no id, no place is noted in this book, and none is half way. The caller
// has the index lock.
void ink_place_hold(const char *id) {
  if (!*id) { atomic_store(&held, 0); return; }
  strlcpy(changing, id, sizeof changing);
  atomic_store(&held, 1);
  while (atomic_load(&noting)) sched_yield();
}
