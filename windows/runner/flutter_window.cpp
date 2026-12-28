#include "flutter_window.h"

#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayId = 1;
constexpr UINT kMenuOpen = 1;
constexpr UINT kMenuQuit = 2;

NOTIFYICONDATAW TrayData(HWND window) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kTrayId;
  return data;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_hidden)
    : start_hidden_(start_hidden), project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  AddTrayIcon();

  return true;
}

void FlutterWindow::AddTrayIcon() {
  NOTIFYICONDATAW data = TrayData(GetHandle());
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON),
      LR_SHARED));
  wcscpy_s(data.szTip, L"ctrlcv");
  ::Shell_NotifyIconW(NIM_ADD, &data);
}

void FlutterWindow::RemoveTrayIcon(HWND window) {
  NOTIFYICONDATAW data = TrayData(window);
  ::Shell_NotifyIconW(NIM_DELETE, &data);
}

void FlutterWindow::ShowTrayMenu() {
  HWND window = GetHandle();
  HMENU menu = ::CreatePopupMenu();
  ::AppendMenuW(menu, MF_STRING, kMenuOpen, L"Open ctrlcv");
  ::AppendMenuW(menu, MF_STRING, kMenuQuit, L"Quit");
  ::SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  POINT cursor;
  ::GetCursorPos(&cursor);
  // Without this the menu stays open when the user clicks elsewhere.
  ::SetForegroundWindow(window);
  const UINT choice =
      ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                       cursor.x, cursor.y, 0, window, nullptr);
  ::DestroyMenu(menu);
  if (choice == kMenuOpen) {
    BringToFront();
  } else if (choice == kMenuQuit) {
    ::DestroyWindow(window);
  }
}

void FlutterWindow::HideToTray() {
  ::ShowWindow(GetHandle(), SW_HIDE);
  if (explained_tray_) return;
  explained_tray_ = true;
  NOTIFYICONDATAW data = TrayData(GetHandle());
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_NONE;
  wcscpy_s(data.szInfoTitle, L"ctrlcv is still running");
  wcscpy_s(data.szInfo,
           L"It keeps receiving from your phone. To quit, right-click its icon "
           L"in the notification area.");
  ::Shell_NotifyIconW(NIM_MODIFY, &data);
}

void FlutterWindow::BringToFront() {
  HWND window = GetHandle();
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_CLOSE) {
    HideToTray();
    return 0;
  }
  if (message == WM_DESTROY) {
    // GetHandle() is already null by the time OnDestroy runs.
    RemoveTrayIcon(hwnd);
  }
  if (message == kShowMessage) {
    BringToFront();
    return 0;
  }
  if (message == kTrayMessage) {
    if (LOWORD(lparam) == WM_LBUTTONUP) BringToFront();
    if (LOWORD(lparam) == WM_RBUTTONUP) ShowTrayMenu();
    return 0;
  }
  if (taskbar_created_ != 0 && message == taskbar_created_) {
    AddTrayIcon();
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
