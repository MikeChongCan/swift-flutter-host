// Swift Build starts CompileC with a restricted environment. Forward the
// original command line to ccache with the selected toolchain and SDK paths.
#include <windows.h>
#include <stdio.h>
#include <wchar.h>
#include "paths.h"

int main(void) {
    const wchar_t *args = GetCommandLineW();
    if (*args == L'"') {
        args = wcschr(args + 1, L'"');
        if (!args) return 1;
        ++args;
    } else {
        args = wcschr(args, L' ');
    }
    wchar_t line[32768];
    if (swprintf(line, 32768, L"\"%ls\" \"%ls\" %ls", CACHE, COMPILER, args ? args : L"") < 0) {
        fputs("Compiler command exceeds the Windows length limit\n", stderr);
        return 1;
    }
    configure();
    STARTUPINFOW startup = {0};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION process = {0};
    if (!CreateProcessW(CACHE, line, NULL, NULL, TRUE, 0, NULL, NULL, &startup, &process)) {
        fprintf(stderr, "Could not run ccache (Windows error %lu)\n", GetLastError());
        return 1;
    }
    CloseHandle(process.hThread);
    DWORD result = 1;
    if (WaitForSingleObject(process.hProcess, INFINITE) == WAIT_OBJECT_0)
        GetExitCodeProcess(process.hProcess, &result);
    CloseHandle(process.hProcess);
    return (int)result;
}
