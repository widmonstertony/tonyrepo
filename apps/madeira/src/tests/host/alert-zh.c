/* Smoke test for the iOS Wine dialog bridge. No game files or accounts. */
#include <windows.h>
int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR cmd, int show)
{
    int r=MessageBoxW(NULL,L"中文显示测试：光遇与网易启动器。\n第二行可见。",L"弹窗层级测试",MB_ICONWARNING|MB_OKCANCEL);
    if (r==IDOK) MessageBoxW(NULL,L"确认按钮已返回 Windows。",L"回传成功",MB_OK);
    return 0;
}
