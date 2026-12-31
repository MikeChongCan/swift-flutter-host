#if (defined(__ANDROID__) && defined(SWIFTUI_STATIC_RUNTIME)) || defined(SWIFT_HOST_RESOURCES_TEST)
#include <stdlib.h>
#include <string.h>

typedef const void *CFRef;
extern CFRef CFBundleGetMainBundle(void);
extern CFRef CFURLCreateFromFileSystemRepresentation(CFRef, const unsigned char *, long, unsigned char);
extern CFRef __real_CFBundleCopyResourcesDirectoryURL(CFRef);

// SwiftPM's release accessor looks for Package_Target.bundle under
// Bundle.main.resourceURL. Leave bundle identity, preferences and the URLs
// of the package bundles themselves to Foundation.
__attribute__((visibility("default")))
CFRef __wrap_CFBundleCopyResourcesDirectoryURL(CFRef bundle) {
    const char *root = getenv("SWIFT_HOST_PACKAGE_RESOURCES");
    if (root && root[0] == '/' && root[1] && bundle && bundle == CFBundleGetMainBundle()) {
        return CFURLCreateFromFileSystemRepresentation(NULL, (const unsigned char *)root, (long)strlen(root), 1);
    }
    return __real_CFBundleCopyResourcesDirectoryURL(bundle);
}
#endif
