#ifndef HOSTNET_DOWNLOAD_FILE_H
#define HOSTNET_DOWNLOAD_FILE_H

#if defined(__linux__) || defined(__ANDROID__)

// Capture errno before a temporary Swift path can be released. On success the
// caller takes ownership of a locked descriptor. Step names are static strings.
typedef struct {
    int descriptor;
    int error;
    const char *step;
} hostnet_download_result;

hostnet_download_result hostnet_download_directory(const char *path);
hostnet_download_result hostnet_download_create(int directory, const char *name);

#endif
#endif
