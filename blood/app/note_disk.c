#include <copyfile.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/fsgetpath.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>
#include <uuid/uuid.h>

struct note_info {
    int64_t device;
    uint64_t inode, size;
    int64_t born, born_ns, modified, modified_ns, changed, changed_ns;
    uint64_t folder;
};

// Where a folder really is. An iPhone gives an app its folders under /var, which is a link.
bool ink_note_real(const char *path, char *out, size_t size) {
    char real[MAXPATHLEN];
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return false;
    bool ok = fcntl(fd, F_GETPATH, real) != -1 && strlcpy(out, real, size) < size;
    close(fd);
    return ok;
}

bool ink_note_vacant(int dir, const char *name) {
    struct stat st;
    return fstatat(dir, name, &st, AT_SYMLINK_NOFOLLOW) == -1 && errno == ENOENT;
}

bool ink_note_info(int dir, const char *name, struct note_info *info) {
    struct stat st;
    if (*name ? fstatat(dir, name, &st, AT_SYMLINK_NOFOLLOW) : fstat(dir, &st)) return false;
    if ((!S_ISDIR(st.st_mode) && (!S_ISREG(st.st_mode) || st.st_nlink != 1)) ||
        (st.st_flags & (UF_HIDDEN | SF_DATALESS))) return false;
    *info = (struct note_info) {
        st.st_dev, st.st_ino, st.st_size, st.st_birthtimespec.tv_sec, st.st_birthtimespec.tv_nsec,
        st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, st.st_ctimespec.tv_sec, st.st_ctimespec.tv_nsec,
        S_ISDIR(st.st_mode)
    };
    return true;
}

bool ink_note_volume(int fd, char *out, size_t size) {
    struct statfs fs;
    struct attrlist attrs = { .bitmapcount = ATTR_BIT_MAP_COUNT, .volattr = ATTR_VOL_INFO | ATTR_VOL_UUID };
    struct { uint32_t length; uuid_t uuid; } vol;
    if (size < sizeof(uuid_string_t) || fstatfs(fd, &fs) || !(fs.f_flags & MNT_LOCAL) ||
        fgetattrlist(fd, &attrs, &vol, sizeof vol, 0) || vol.length != sizeof vol ||
        uuid_is_null(vol.uuid)) return false;
    uuid_unparse_lower(vol.uuid, out);
    return true;
}

int ink_note_folder(int parent, const char *path) {
    int fd = openat(parent, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC);
    if (fd < 0) return -1;
    struct attrlist attrs = { .bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_FNDRINFO,
                              .forkattr = ATTR_CMNEXT_EXT_FLAGS };
    struct __attribute__((packed)) { uint32_t length; unsigned char finder[32]; uint64_t flags; } data;
    if (faccessat(fd, ".", R_OK | X_OK, 0) ||
        fgetattrlist(fd, &attrs, &data, sizeof data, FSOPT_ATTR_CMN_EXTENDED) ||
        data.length != sizeof data || (data.finder[8] & 0xe0) || (data.flags & EF_IS_SYNC_ROOT)) {
        close(fd);
        return -1;
    }
    return fd;
}

int ink_note_file(int parent, const char *leaf, bool writable, bool create) {
    int flags = O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC | O_NOCTTY;
    return openat(parent, leaf, flags | (writable ? O_RDWR : O_RDONLY) |
                  (create ? O_CREAT | O_EXCL : 0), 0600);
}

int ink_note_bin(const char *path) {
    return open(path, O_SEARCH | O_NOFOLLOW_ANY | O_CLOEXEC);
}

DIR *ink_note_list(int dir) {
    int other = fcntl(dir, F_DUPFD_CLOEXEC, 0);
    if (other < 0) return NULL;
    DIR *list = fdopendir(other);
    if (!list) close(other);
    return list;
}

int ink_note_next(DIR *list, char *out, size_t size) {
    errno = 0;
    struct dirent *ent = readdir(list);
    if (!ent) return errno ? -1 : 0;
    if (!ent->d_namlen || ent->d_namlen > size) return -1;
    memcpy(out, ent->d_name, ent->d_namlen);
    return ent->d_namlen;
}

// Where the file with this number is in the folder `root`, without looking through it. Returns the length of the
// path, 0 if the file is gone or somewhere else, and -1 if the system can't say.
int ink_note_find(int root, uint64_t inode, char *out, size_t size) {
    struct stat st;
    struct statfs fs;
    char base[PATH_MAX], path[PATH_MAX];
    if (fstat(root, &st) || fstatfs(root, &fs) || fsgetpath(base, sizeof base, &fs.f_fsid, st.st_ino) <= 0) return -1;
    if (fsgetpath(path, sizeof path, &fs.f_fsid, inode) <= 0) return errno == ENOENT ? 0 : -1;
    size_t n = strlen(base);
    if (strncmp(base, path, n) || path[n] != '/') return 0;
    size_t length = strlen(path + n + 1);
    if (!length || length > size) return -1;
    memcpy(out, path + n + 1, length);
    return (int)length;
}

bool ink_note_outside(int root, int dir) {
    char base[PATH_MAX], path[PATH_MAX];
    if (fcntl(root, F_GETPATH, base) || fcntl(dir, F_GETPATH, path)) return false;
    size_t n = strlen(base);
    return strncmp(base, path, n) || (path[n] && path[n] != '/');
}

bool ink_note_permissions(int original, int stage) {
    struct stat st;
    return !fstat(original, &st) && st.st_uid == geteuid() && !(st.st_mode & (S_ISUID | S_ISGID)) &&
           !fchown(stage, st.st_uid, st.st_gid) &&
           !fcopyfile(original, stage, NULL, COPYFILE_XATTR | COPYFILE_ACL) &&
           !fchmod(stage, st.st_mode & 0777);
}

bool ink_note_date(int fd, uint64_t ms) {
    struct timespec at = { ms / 1000, ms % 1000 * 1000000 };
    return !futimens(fd, (struct timespec[]) { at, at });
}

bool ink_note_sync(int fd) {
    return !fcntl(fd, F_FULLFSYNC);
}

bool ink_note_rename(int from, const char *source, int to, const char *dest, bool swap) {
    return !renameatx_np(from, source, to, dest, (swap ? RENAME_SWAP : RENAME_EXCL) | RENAME_NOFOLLOW_ANY);
}
