// Android SELinux denies hard links in the app's own files directory.
// Link this into the Linux test only, including the static Foundation SDK.
#include <errno.h>
static int attempts;
int denied_links(void) { return attempts; }
int __wrap_link(const char *from, const char *to) {
    attempts++;
    errno = EACCES;
    return -1;
}
int __wrap_linkat(int a, const char *from, int b, const char *to, int flags) {
    return __wrap_link(from, to);
}
