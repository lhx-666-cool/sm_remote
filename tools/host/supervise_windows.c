// SM Remote launcher. The Job Object owns Sunshine and all of its children.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdlib.h>
#include <stdio.h>
#include <wchar.h>

static DWORD WINAPI watch_owner(LPVOID unused) {
    (void) unused;
    char byte;
    DWORD size;
    ReadFile(GetStdHandle(STD_INPUT_HANDLE), &byte, sizeof(byte), &size, NULL);
    return 0;
}

static BOOL CALLBACK finish_sunshine(HWND window, LPARAM child_pid) {
    DWORD pid;
    wchar_t name[64];
    GetWindowThreadProcessId(window, &pid);
    if (pid == (DWORD) child_pid && GetClassNameW(window, name, _countof(name)) &&
        wcscmp(name, L"SunshineSessionMonitorClass") == 0) {
        PostMessageW(window, WM_ENDSESSION, TRUE, 0);
        return FALSE;
    }
    return TRUE;
}

int wmain(int argc, wchar_t **argv) {
    if (argc != 2) return 2;
    wchar_t command[32768];
    if (swprintf_s(command, _countof(command), L"\"%ls\"", argv[1]) < 0)
        return 2;

    HANDLE job = CreateJobObjectW(NULL, NULL);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!job || !SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits)))
        goto fail;

    // Give Sunshine stdout/stderr but no copy of the app-lifetime input pipe.
    SECURITY_ATTRIBUTES inherit = {sizeof(inherit), NULL, TRUE};
    HANDLE input = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                               &inherit, OPEN_EXISTING, 0, NULL);
    if (input == INVALID_HANDLE_VALUE) goto fail;
    SetHandleInformation(GetStdHandle(STD_INPUT_HANDLE), HANDLE_FLAG_INHERIT, 0);
    STARTUPINFOW startup = {0};
    startup.cb = sizeof(startup);
    startup.dwFlags = STARTF_USESTDHANDLES;
    startup.hStdInput = input;
    startup.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
    startup.hStdError = GetStdHandle(STD_ERROR_HANDLE);

    PROCESS_INFORMATION child;
    if (!CreateProcessW(argv[1], command, NULL, NULL, TRUE,
                        CREATE_NO_WINDOW | CREATE_SUSPENDED, NULL, NULL, &startup, &child))
        goto fail;
    CloseHandle(input);
    if (!AssignProcessToJobObject(job, child.hProcess) || ResumeThread(child.hThread) == (DWORD) -1) {
        DWORD error = GetLastError();
        TerminateProcess(child.hProcess, 1);
        SetLastError(error);
        goto fail;
    }

    HANDLE owner = CreateThread(NULL, 0, watch_owner, NULL, 0, NULL);
    if (!owner) goto fail;
    HANDLE watched[] = {child.hProcess, owner};
    const DWORD reason = WaitForMultipleObjects(_countof(watched), watched, FALSE, INFINITE);
    if (reason == WAIT_OBJECT_0 + 1) {
        // Ask only the owned Sunshine instance to perform normal cleanup.
        EnumWindows(finish_sunshine, (LPARAM) child.dwProcessId);
        WaitForSingleObject(child.hProcess, 5000);
        CloseHandle(job);
        WaitForSingleObject(child.hProcess, 1000);
        return 0;
    }
    if (reason != WAIT_OBJECT_0) goto fail;
    DWORD status = 1;
    GetExitCodeProcess(child.hProcess, &status);
    return (int) status;

fail:
    fprintf(stderr, "Launch Sunshine: Windows error %lu\n", GetLastError());
    return 1;
}
