// Black, click-through window excluded from desktop duplication (Windows 10 2004+).
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>

static DWORD WINAPI owner_closed(LPVOID unused) {
    (void) unused;
    char byte;
    DWORD size;
    ReadFile(GetStdHandle(STD_INPUT_HANDLE), &byte, 1, &size, NULL);
    return 0;
}

static LRESULT CALLBACK handle(HWND window, UINT message, WPARAM w, LPARAM l) {
    if (message == WM_DISPLAYCHANGE || message == WM_CLOSE) {
        PostQuitMessage(1);
        return 0;
    }
    return DefWindowProcW(window, message, w, l);
}

int main(void) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    WNDCLASSW wc = {0};
    wc.lpfnWndProc = handle;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.hbrBackground = (HBRUSH) GetStockObject(BLACK_BRUSH);
    wc.lpszClassName = L"SmRemotePrivacy";
    if (!RegisterClassW(&wc)) return 1;
    HWND window = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED |
        WS_EX_TRANSPARENT | WS_EX_TOPMOST, wc.lpszClassName, L"", WS_POPUP,
        GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN),
        GetSystemMetrics(SM_CXVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN),
        NULL, NULL, wc.hInstance, NULL);
    DWORD affinity = 0;
    if (!window || !SetLayeredWindowAttributes(window, 0, 255, LWA_ALPHA) ||
        !SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE) ||
        !GetWindowDisplayAffinity(window, &affinity) || affinity != WDA_EXCLUDEFROMCAPTURE)
        return 1;
    HANDLE owner = CreateThread(NULL, 0, owner_closed, NULL, 0, NULL);
    if (!owner) return 1;
    ShowWindow(window, SW_SHOWNOACTIVATE);
    UpdateWindow(window);
    puts("OK");
    fflush(stdout);
    for (;;) {
        DWORD status = MsgWaitForMultipleObjects(1, &owner, FALSE, 1000, QS_ALLINPUT);
        if (status == WAIT_OBJECT_0) return 0;
        if (status == WAIT_FAILED) return 1;
        if (status == WAIT_TIMEOUT) {
            SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE);
        }
        MSG msg;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) return 1;
            DispatchMessageW(&msg);
        }
    }
}
