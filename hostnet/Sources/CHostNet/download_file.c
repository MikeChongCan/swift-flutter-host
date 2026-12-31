#include "download_file.h"

#if defined(__linux__) || defined(__ANDROID__)
#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

static hostnet_download_result failed(const char *step, int code, int fd) {
    if (fd >= 0) close(fd);
    return (hostnet_download_result){-1, code, step};
}

static int lock_file(int fd, int flags) {
    for (;;) {
        if (flock(fd, flags) == 0) return 0;
        const int code = errno;
        if (code != EINTR) return code;
    }
}

hostnet_download_result hostnet_download_directory(const char *path) {
    const int flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW;
    int fd = open(path, flags);
    if (fd < 0) {
        const int code = errno;
        if (code != ENOENT) return failed("open-directory", code, -1);
        if (mkdir(path, 0700) < 0) {
            const int created = errno;
            // A concurrent download can create it between open and mkdir.
            if (created != EEXIST) return failed("create-directory", created, -1);
        }
        fd = open(path, flags);
        if (fd < 0) {
            const int reopened = errno;
            return failed("reopen-directory", reopened, -1);
        }
    }

    struct stat info;
    if (fstat(fd, &info) < 0) {
        const int code = errno;
        return failed("stat-directory", code, fd);
    }
    if (info.st_uid != getuid()) return failed("directory-owner", EPERM, fd);
    if (info.st_mode & 0077) return failed("directory-mode", EACCES, fd);
    const int code = lock_file(fd, LOCK_EX);
    if (code) return failed("lock-directory", code, fd);
    return (hostnet_download_result){fd, 0, NULL};
}

hostnet_download_result hostnet_download_create(int directory, const char *name) {
    int fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        const int code = errno;
        return failed("create-partial", code, -1);
    }
    const int code = lock_file(fd, LOCK_EX | LOCK_NB);
    if (code) {
        unlinkat(directory, name, 0);
        return failed("lock-partial", code, fd);
    }
    return (hostnet_download_result){fd, 0, NULL};
}
#endif
