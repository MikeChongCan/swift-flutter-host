// Only the test executable links these operations. Let the filesystem carry
// out each successful call before killing the writer at that boundary.
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int at(const char *name) {
    const char *fault = getenv("POINT");
    return fault && !strcmp(fault, name);
}

int __real_flock(int, int);
int __wrap_flock(int fd, int operation) {
    const char *fault = getenv("LOCK_FAILURE");
    if (fault) {
        errno = !strcmp(fault, "enolck") ? ENOLCK : ENOTSUP;
        return -1;
    }
    return __real_flock(fd, operation);
}

int __real_lockf(int, int, off_t);
int __wrap_lockf(int fd, int operation, off_t length) {
    const char *fault = getenv("LOCK_FAILURE");
    if (fault && !strcmp(fault, "both")) { errno = ENOLCK; return -1; }
    return __real_lockf(fd, operation, length);
}

static void completed(const char *name) {
    fprintf(stderr, "%s\n", name);
    if (at(name)) raise(SIGKILL);
}

static int unsupported(int fd1, const char *old, int fd2, const char *next, unsigned flags) {
    errno = EOPNOTSUPP;
    return -1;
}

typedef int (*exchange_fn)(int, const char *, int, const char *, unsigned);
static exchange_fn exchange;
static int observed(int fd1, const char *old, int fd2, const char *next, unsigned flags) {
    int result = exchange(fd1, old, fd2, next, flags);
    if (!result) completed("exchange");
    return result;
}

void *__real_dlsym(void *, const char *);
void *__wrap_dlsym(void *scope, const char *name) {
    if (!strcmp(name, "renameat2")) {
        const char *mode = getenv("EXCHANGE");
        if (mode && !strcmp(mode, "missing")) return NULL;
        if (mode && !strcmp(mode, "unsupported")) return unsupported;
        exchange = __real_dlsym(scope, name);
        if (exchange) return observed;
    }
    return __real_dlsym(scope, name);
}

static unsigned moves;
int __real_rename(const char *, const char *);
int __wrap_rename(const char *from, const char *to) {
    if (++moves == 2 && at("full")) { errno = ENOSPC; return -1; }
    int result = __real_rename(from, to);
    if (!result) {
        completed(moves == 1 ? "backup" : "publish");
        if (moves == 1 && at("pause")) raise(SIGSTOP);
    }
    return result;
}

int __real_rmdir(const char *);
int __wrap_rmdir(const char *path) {
    static unsigned removed;
    int result = __real_rmdir(path);
    if (!result) {
        removed++;
        completed(removed == 1 ? "cleanup" : removed == 2 ? "journal" : "clean");
    }
    return result;
}

int __real_fsync(int);
int __wrap_fsync(int fd) {
    static unsigned files, directories;
    struct stat info;
    if (fstat(fd, &info)) return -1;
    if (S_ISDIR(info.st_mode)) {
        if (at("dir-einval")) { errno = EINVAL; return -1; }
        if (at("dir-enotsup")) { errno = ENOTSUP; return -1; }
        if (at("dir-eio")) { errno = EIO; return -1; }
    }
    if (S_ISREG(info.st_mode)) {
        if (at("file-einval")) { errno = EINVAL; return -1; }
        if (at("file-enotsup")) { errno = ENOTSUP; return -1; }
    }
    if (at("sync-error") && S_ISREG(info.st_mode)) { errno = ENOSPC; return -1; }
    int result = __real_fsync(fd);
    if (!result) {
        char label[48];
        if (S_ISREG(info.st_mode)) snprintf(label, sizeof(label), "file-%u", ++files);
        else snprintf(label, sizeof(label), "dir-%u", ++directories);
        completed(label);
    }
    return result;
}
