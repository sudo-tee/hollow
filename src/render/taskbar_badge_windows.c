#define COBJMACROS
#include <windows.h>
#include <shobjidl.h>
#include <stdint.h>

enum badge_state { BADGE_NONE, BADGE_DONE, BADGE_WORKING, BADGE_BLOCKED, BADGE_ERROR };

static HICON create_badge(enum badge_state state) {
    static const struct {
        uint32_t color;
        uint8_t glyph[8];
    } badges[] = {
        [BADGE_DONE]    = {0x167046, {0x00, 0x03, 0x06, 0xcc, 0x78, 0x30, 0x00, 0x00}},
        [BADGE_WORKING] = {0x1763ab, {0x00, 0x00, 0x00, 0xdb, 0xdb, 0x00, 0x00, 0x00}},
        [BADGE_BLOCKED] = {0x975900, {0x18, 0x18, 0x18, 0x18, 0x18, 0x00, 0x18, 0x18}},
        [BADGE_ERROR]   = {0xb63535, {0xc3, 0xe7, 0x7e, 0x3c, 0x3c, 0x7e, 0xe7, 0xc3}},
    };
    enum { size = 16 };
    BITMAPINFO bitmap = { .bmiHeader = {
        .biSize = sizeof(BITMAPINFOHEADER), .biWidth = size, .biHeight = -size,
        .biPlanes = 1, .biBitCount = 32, .biCompression = BI_RGB,
    }};
    uint32_t *pixels;
    HBITMAP color = CreateDIBSection(NULL, &bitmap, DIB_RGB_COLORS, (void **)&pixels, NULL, 0);
    if (!color) return NULL;

    uint8_t mask_bits[size][2] = {0};
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            const int dx = x * 2 - (size - 1);
            const int dy = y * 2 - (size - 1);
            const int distance_squared = dx * dx + dy * dy;
            uint32_t pixel = 0;
            if (distance_squared <= size * size) {
                pixel = distance_squared <= 14 * 14 ? 0xff000000 | badges[state].color : 0xff202020;
                if (x >= 4 && x < 12 && y >= 4 && y < 12 &&
                    (badges[state].glyph[y - 4] & (0x80 >> (x - 4)))) pixel = 0xffffffff;
            } else {
                mask_bits[y][x / 8] |= 0x80 >> (x % 8);
            }
            pixels[y * size + x] = pixel;
        }
    }

    HBITMAP mask = CreateBitmap(size, size, 1, 1, mask_bits);
    HICON icon = NULL;
    if (mask) {
        ICONINFO info = { .fIcon = TRUE, .hbmMask = mask, .hbmColor = color };
        icon = CreateIconIndirect(&info);
        DeleteObject(mask);
    }
    DeleteObject(color);
    return icon;
}

UINT hollow_taskbar_button_created_message(void) {
    return RegisterWindowMessageW(L"TaskbarButtonCreated");
}

void hollow_set_taskbar_badge(HWND window, enum badge_state state) {
    static const wchar_t *const descriptions[] = {
        [BADGE_DONE] = L"Terminal work complete",
        [BADGE_WORKING] = L"Terminal work in progress",
        [BADGE_BLOCKED] = L"Terminal work blocked",
        [BADGE_ERROR] = L"Terminal work failed",
    };
    HICON icon = state == BADGE_NONE ? NULL : create_badge(state);
    if (state != BADGE_NONE && !icon) return;

    HRESULT initialized = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (SUCCEEDED(initialized) || initialized == RPC_E_CHANGED_MODE) {
        ITaskbarList3 *taskbar;
        if (SUCCEEDED(CoCreateInstance(&CLSID_TaskbarList, NULL, CLSCTX_INPROC_SERVER, &IID_ITaskbarList3, (void **)&taskbar))) {
            if (SUCCEEDED(ITaskbarList3_HrInit(taskbar))) {
                ITaskbarList3_SetOverlayIcon(taskbar, window, icon, descriptions[state]);
            }
            ITaskbarList3_Release(taskbar);
        }
        if (SUCCEEDED(initialized)) CoUninitialize();
    }
    if (icon) DestroyIcon(icon);
}
