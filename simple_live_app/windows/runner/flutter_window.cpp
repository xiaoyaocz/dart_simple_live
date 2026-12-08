#include "flutter_window.h"

#include <commctrl.h>
#include <optional>
#include <shellapi.h>
#include <dwmapi.h>
#include <windowsx.h>

#include "flutter/generated_plugin_registrant.h"
#include <flutter/standard_method_codec.h>
#include "resource.h"

namespace {
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kExitMessage = WM_APP + 2;
constexpr UINT kAppearanceMessage = WM_APP + 3;
constexpr UINT kUpdateExitMessage = WM_APP + 4;
constexpr UINT_PTR kExitTimer = 1;
constexpr UINT_PTR kTrayExitFallbackTimer = 2;
constexpr UINT kShowCommand = 40001;
constexpr UINT kExitCommand = 40002;
MONITORINFOEXW DisplayForWindow(HWND window) {
  MONITORINFOEXW info{};
  info.cbSize = sizeof(info);
  GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
      reinterpret_cast<MONITORINFO*>(&info));
  return info;
}
std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return L"";
  const int size = MultiByteToWideChar(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0);
  if (size <= 0) return L"";
  std::wstring output(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, input.data(), static_cast<int>(input.size()),
                      output.data(), size);
  return output;
}
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);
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
  chrome_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "simple_live/window_chrome",
      &flutter::StandardMethodCodec::GetInstance());
  chrome_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto& method = call.method_name();
        if (method == "configure") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          auto dimension = [&](const char* key) -> LONG {
            if (!args) return 0;
            const auto it = args->find(flutter::EncodableValue(key));
            if (it == args->end()) return 0;
            const auto* size = std::get_if<double>(&it->second);
            return size && *size >= 1 && *size <= 100
                       ? static_cast<LONG>(*size) : 0;
          };
          caption_height_ = dimension("height");
          caption_button_width_ = dimension("buttonWidth");
          caption_drag_width_ = dimension("dragWidth");
          result->Success(ChromeState());
        } else if (method == "isFullScreen") {
          result->Success(flutter::EncodableValue(fullscreen_));
        } else if (method == "setFullScreen") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          const auto key = flutter::EncodableValue("isFullScreen");
          if (!args || args->count(key) == 0 ||
              !std::holds_alternative<bool>(args->at(key))) {
            result->Error("arguments", "Expected fullscreen state");
          } else if (!SetFullscreen(std::get<bool>(args->at(key)))) {
            result->Error("window", "Could not change fullscreen state");
          } else {
            result->Success();
          }
        } else if (method == "setCompact") {
          const auto* enabled = std::get_if<bool>(call.arguments());
          if (!enabled) {
            result->Error("arguments", "Expected compact window state");
            return;
          }
          compact_window_ = *enabled;
          maximize_hovered_ = maximize_pressed_ = false;
          PublishChromeState();
          result->Success();
        } else if (method == "minimize" || method == "toggleMaximize" ||
                   method == "close") {
          const HWND window = GetHandle();
          if (!fullscreen_ && !compact_window_) {
            const auto command = method == "close" ? SC_CLOSE :
                method == "minimize" ? SC_MINIMIZE :
                IsZoomed(window) ? SC_RESTORE : SC_MAXIMIZE;
            PostMessageW(window, WM_SYSCOMMAND, command, 0);
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  refresh_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "simple_live/display_refresh",
      &flutter::StandardMethodCodec::GetInstance());
  refresh_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "capabilities") {
          result->Success(DisplayCapabilities());
          return;
        }
        // Read-only bridge: changing modes here blanks the physical monitor.
        result->NotImplemented();
      });
  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "simple_live/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "hideToTray") {
          HideToTray();
          result->Success();
        } else if (call.method_name() == "exitApp") {
          PostMessageW(GetHandle(), kExitMessage, 0, 0);
          result->Success();
        } else if (call.method_name() == "showNotification") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Error("arguments", "Expected notification arguments");
            return;
          }
          auto text = [&](const char* key) -> std::string {
            auto it = args->find(flutter::EncodableValue(key));
            if (it == args->end()) return "";
            const auto* str = std::get_if<std::string>(&it->second);
            return str ? *str : "";
          };
          ShowTrayNotification(Utf8ToWide(text("title")),
                               Utf8ToWide(text("body")),
                               text("siteId"),
                               text("roomId"));
          result->Success();
        } else if (call.method_name() == "appearanceCapabilities") {
          // RtlGetVersion is not affected by the application's compatibility manifest.
          OSVERSIONINFOW version{};
          version.dwOSVersionInfoSize = sizeof(version);
          using GetVersion = LONG(WINAPI*)(OSVERSIONINFOW*);
          auto get_version = reinterpret_cast<GetVersion>(
              GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion"));
          if (get_version) get_version(&version);
          DWORD transparency = 1, bytes = sizeof(transparency);
          RegGetValueW(HKEY_CURRENT_USER,
              L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
              L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &transparency, &bytes);
          HIGHCONTRASTW contrast{};
          contrast.cbSize = sizeof(contrast);
          SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0);
          BOOL composition = FALSE;
          DwmIsCompositionEnabled(&composition);
          result->Success(flutter::EncodableMap{
              {flutter::EncodableValue("build"), flutter::EncodableValue(
                  static_cast<int32_t>(version.dwBuildNumber))},
              {flutter::EncodableValue("transparency"), flutter::EncodableValue(
                  transparency != 0 && composition && !(contrast.dwFlags & HCF_HIGHCONTRASTON))}});
        } else if (call.method_name() == "appearanceStyle") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Error("arguments", "Expected appearance options");
            return;
          }
          auto flag = [&](const char* key) {
            auto value = args->find(flutter::EncodableValue(key));
            return value != args->end() && std::get_if<bool>(&value->second) &&
                   std::get<bool>(value->second);
          };
          // These DWM attributes safely return unsupported on older Windows.
          const BOOL dark = flag("dark");
          DwmSetWindowAttribute(GetHandle(), 20, &dark, sizeof(dark));
          const int round = 2;
          DwmSetWindowAttribute(GetHandle(), 33, &round, sizeof(round));
          if (flag("solid")) {
            // flutter_acrylic 1.1.4 does not clear SYSTEMBACKDROP_TYPE on solid.
            const int none = 1;
            const BOOL off = FALSE;
            const COLORREF default_color = 0xFFFFFFFF;
            DwmSetWindowAttribute(GetHandle(), 38, &none, sizeof(none));
            DwmSetWindowAttribute(GetHandle(), 1029, &off, sizeof(off));
            DwmSetWindowAttribute(GetHandle(), 35, &default_color, sizeof(default_color));
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  windows_share_bridge_ = std::make_unique<WindowsShareBridge>();
  windows_share_bridge_->Attach(flutter_controller_->engine()->messenger(),
                                GetHandle());
  flutter_view_ = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(flutter_view_);
  SetWindowSubclass(flutter_view_, FlutterViewSubclass, 1,
                    reinterpret_cast<DWORD_PTR>(this));
  EnsureTrayIcon();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_view_) {
    RemoveWindowSubclass(flutter_view_, FlutterViewSubclass, 1);
    flutter_view_ = nullptr;
  }
  chrome_channel_.reset();
  refresh_channel_.reset();
  appearance_pending_ = false;
  RemoveTrayIcon();
  if (windows_share_bridge_) {
    windows_share_bridge_->Detach();
    windows_share_bridge_.reset();
  }
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

flutter::EncodableMap FlutterWindow::ChromeState() {
  return {
      {flutter::EncodableValue("hidden"),
       flutter::EncodableValue(fullscreen_ || compact_window_)},
      {flutter::EncodableValue("maximized"),
       flutter::EncodableValue(IsZoomed(GetHandle()) != FALSE)},
      {flutter::EncodableValue("maximizeHovered"),
       flutter::EncodableValue(maximize_hovered_)},
      {flutter::EncodableValue("maximizePressed"),
       flutter::EncodableValue(maximize_pressed_)},
  };
}

void FlutterWindow::PublishChromeState() {
  if (!chrome_channel_) return;
  chrome_channel_->InvokeMethod(
      "state", std::make_unique<flutter::EncodableValue>(ChromeState()));
}

void FlutterWindow::SetMaximizeFeedback(bool hovered, bool pressed) {
  if (maximize_hovered_ == hovered && maximize_pressed_ == pressed) return;
  maximize_hovered_ = hovered;
  maximize_pressed_ = pressed;
  PublishChromeState();
}

LRESULT FlutterWindow::CaptionHitTest(HWND window, LPARAM position) const {
  if (fullscreen_ || IsIconic(window)) return HTCLIENT;
  POINT cursor{GET_X_LPARAM(position), GET_Y_LPARAM(position)};
  ScreenToClient(window, &cursor);
  RECT client{};
  GetClientRect(window, &client);
  if (!PtInRect(&client, cursor)) return HTCLIENT;
  const UINT dpi = GetDpiForWindow(window);
  const auto scale = [dpi](LONG dip) { return MulDiv(dip, dpi, 96); };

  if (!IsZoomed(window) &&
      (GetWindowLongPtrW(window, GWL_STYLE) & WS_THICKFRAME)) {
    const int padding = GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
    const int x = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + padding;
    const int y = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + padding;
    const bool left = cursor.x < x;
    const bool right = cursor.x >= client.right - x;
    const bool top = cursor.y < y;
    const bool bottom = cursor.y >= client.bottom - y;
    if (top) return left ? HTTOPLEFT : right ? HTTOPRIGHT : HTTOP;
    if (bottom) return left ? HTBOTTOMLEFT : right ? HTBOTTOMRIGHT : HTBOTTOM;
    if (left) return HTLEFT;
    if (right) return HTRIGHT;
  }

  if (compact_window_ || cursor.y >= scale(caption_height_)) return HTCLIENT;
  const LONG from_right = client.right - cursor.x;
  if (from_right > scale(caption_button_width_) &&
      from_right <= scale(2 * caption_button_width_)) {
    // Windows 11 recognizes this native hit target as the Snap Layouts anchor.
    return HTMAXBUTTON;
  }
  if (from_right > scale(3 * caption_button_width_) &&
      from_right <= scale(3 * caption_button_width_ + caption_drag_width_)) {
    return HTCAPTION;
  }
  return HTCLIENT;
}

LRESULT CALLBACK FlutterWindow::FlutterViewSubclass(HWND view, UINT message,
    WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR owner) {
  auto* self = reinterpret_cast<FlutterWindow*>(owner);
  if (message == WM_NCHITTEST &&
      self->CaptionHitTest(GetParent(view), lparam) != HTCLIENT) {
    // The window manager must receive the non-client event, not the child view.
    return HTTRANSPARENT;
  }
  if (message == WM_NCDESTROY) RemoveWindowSubclass(view, FlutterViewSubclass, id);
  return DefSubclassProc(view, message, wparam, lparam);
}

bool FlutterWindow::SetFullscreen(bool enabled) {
  if (enabled == fullscreen_) return true;
  const HWND window = GetHandle();
  const auto style = GetWindowLongPtrW(window, GWL_STYLE);
  RECT target{};
  if (enabled) {
    const auto monitor = DisplayForWindow(window);
    windowed_placement_.length = sizeof(windowed_placement_);
    if (!GetWindowRect(window, &windowed_bounds_) ||
        !GetWindowPlacement(window, &windowed_placement_) ||
        IsRectEmpty(&monitor.rcMonitor)) {
      return false;
    }
    windowed_style_ = style;
    target = monitor.rcMonitor;
  } else {
    target = windowed_bounds_;
  }
  fullscreen_ = enabled;
  maximize_hovered_ = maximize_pressed_ = false;
  SetWindowLongPtrW(window, GWL_STYLE, enabled
      ? (style & ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW)) | WS_POPUP
      : windowed_style_);
  constexpr UINT flags = SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                         SWP_FRAMECHANGED;
  const bool moved = !enabled && !MonitorFromRect(&target, MONITOR_DEFAULTTONULL)
      ? SetWindowPlacement(window, &windowed_placement_) &&
            SetWindowPos(window, nullptr, 0, 0, 0, 0,
                         flags | SWP_NOMOVE | SWP_NOSIZE)
      : SetWindowPos(window, nullptr, target.left, target.top,
                     target.right - target.left, target.bottom - target.top,
                     flags) != FALSE;
  if (!moved) {
    fullscreen_ = !enabled;
    SetWindowLongPtrW(window, GWL_STYLE, style);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 flags | SWP_NOMOVE | SWP_NOSIZE);
  }
  PublishChromeState();
  if (!fullscreen_) InvalidateAppearance();
  return moved;
}

flutter::EncodableMap FlutterWindow::DisplayCapabilities() {
  const auto monitor = DisplayForWindow(GetHandle());
  DEVMODEW current{};
  current.dmSize = sizeof(current);
  const double hz = EnumDisplaySettingsW(monitor.szDevice, ENUM_CURRENT_SETTINGS, &current)
      ? current.dmDisplayFrequency : 0;
  return {{flutter::EncodableValue("current"), flutter::EncodableValue(hz)}};
}

void FlutterWindow::EnsureTrayIcon() {
  if (tray_icon_visible_) return;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = GetHandle();
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = kTrayMessage;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"Simple Live");
  if (Shell_NotifyIconW(NIM_ADD, &icon)) {
    tray_icon_visible_ = true;
    tray_window_ = GetHandle();
  }
}

void FlutterWindow::HideToTray() {
  EnsureTrayIcon();
  if (tray_icon_visible_) ShowWindow(GetHandle(), SW_HIDE);
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_icon_visible_) return;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = tray_window_;
  icon.uID = 1;
  Shell_NotifyIconW(NIM_DELETE, &icon);
  tray_icon_visible_ = false;
  tray_window_ = nullptr;
}

void FlutterWindow::RestoreFromTray() {
  ShowWindow(GetHandle(), SW_RESTORE);
  SetForegroundWindow(GetHandle());
}

void FlutterWindow::ShowTrayNotification(const std::wstring& title,
                                         const std::wstring& body,
                                         const std::string& site_id,
                                         const std::string& room_id) {
  EnsureTrayIcon();
  if (!tray_icon_visible_) return;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = tray_window_;
  icon.uID = 1;
  icon.uFlags = NIF_INFO;
  icon.dwInfoFlags = NIIF_INFO;
  wcsncpy_s(icon.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(icon.szInfo, body.c_str(), _TRUNCATE);
  if (Shell_NotifyIconW(NIM_MODIFY, &icon)) {
    last_notify_site_id_ = site_id;
    last_notify_room_id_ = room_id;
  }
}

void FlutterWindow::InvalidateAppearance() {
  // Merge the activate/restore/display messages from one transition. Do not
  // force on WM_THEMECHANGED: setting our own DWM attributes can send it again.
  if (fullscreen_ || !window_channel_ || appearance_pending_) return;
  appearance_pending_ = PostMessageW(GetHandle(), kAppearanceMessage, 0, 0) != FALSE;
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_NCCALCSIZE) {
    auto* rect = wparam ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                        : reinterpret_cast<RECT*>(lparam);
    if (!fullscreen_ && IsZoomed(hwnd)) {
      MONITORINFO monitor{};
      monitor.cbSize = sizeof(monitor);
      if (GetMonitorInfoW(MonitorFromRect(rect, MONITOR_DEFAULTTONEAREST),
                          &monitor)) {
        // The maximized frame extends outside the monitor's work area.
        *rect = monitor.rcWork;
        if (EqualRect(&monitor.rcWork, &monitor.rcMonitor)) {
          // Keep the reveal edge reachable when the taskbar auto-hides.
          APPBARDATA bar{};
          bar.cbSize = sizeof(bar);
          bar.rc = monitor.rcMonitor;
          for (UINT edge : {ABE_LEFT, ABE_TOP, ABE_RIGHT, ABE_BOTTOM}) {
            bar.uEdge = edge;
            if (!SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &bar)) continue;
            if (edge == ABE_LEFT) ++rect->left;
            if (edge == ABE_TOP) ++rect->top;
            if (edge == ABE_RIGHT) --rect->right;
            if (edge == ABE_BOTTOM) --rect->bottom;
          }
        }
      }
    }
    return 0;
  }
  if (message == WM_NCHITTEST) {
    const auto hit = CaptionHitTest(hwnd, lparam);
    if (hit == HTMAXBUTTON) {
      LRESULT ignored = 0;
      DwmDefWindowProc(hwnd, message, wparam, lparam, &ignored);
    }
    return hit;
  }
  if (message == WM_NCPAINT) return 0;
  if (message == WM_ERASEBKGND) return 1;
  if (message == WM_NCMOUSEMOVE && wparam == HTMAXBUTTON) {
    if (!maximize_hovered_) {
      TRACKMOUSEEVENT tracking{sizeof(tracking),
                               TME_NONCLIENT | TME_LEAVE | TME_HOVER,
                               hwnd, HOVER_DEFAULT};
      TrackMouseEvent(&tracking);
    }
    SetMaximizeFeedback(true, maximize_pressed_);
  } else if (message == WM_NCMOUSELEAVE ||
             (message == WM_NCMOUSEMOVE && wparam != HTMAXBUTTON)) {
    if (!maximize_pressed_) SetMaximizeFeedback(false, false);
  } else if (message == WM_CANCELMODE || message == WM_CAPTURECHANGED ||
             (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE)) {
    SetMaximizeFeedback(false, false);
  } else if (message == WM_NCLBUTTONDOWN && wparam == HTMAXBUTTON) {
    // The visible button uses our hit rectangle, which need not match DWM's
    // default caption metrics. Track the click with native mouse capture.
    SetCapture(hwnd);
    SetMaximizeFeedback(true, true);
    return 0;
  } else if (maximize_pressed_ &&
             (message == WM_MOUSEMOVE || message == WM_LBUTTONUP)) {
    POINT cursor{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    ClientToScreen(hwnd, &cursor);
    const bool over = CaptionHitTest(hwnd, MAKELPARAM(cursor.x, cursor.y)) ==
                      HTMAXBUTTON;
    const bool released = message == WM_LBUTTONUP;
    SetMaximizeFeedback(over, !released);
    if (released) {
      ReleaseCapture();
      if (over) {
        PostMessageW(hwnd, WM_SYSCOMMAND,
                     IsZoomed(hwnd) ? SC_RESTORE : SC_MAXIMIZE, 0);
      }
    }
    return 0;
  }
  if (message == WM_NCMOUSEMOVE || message == WM_NCMOUSEHOVER ||
      message == WM_NCMOUSELEAVE) {
    LRESULT result = 0;
    if (DwmDefWindowProc(hwnd, message, wparam, lparam, &result)) return result;
  }
  if (refresh_channel_ && (message == WM_MOVE || message == WM_DISPLAYCHANGE)) {
    const auto monitor = DisplayForWindow(hwnd);
    const bool moved = refresh_device_ != monitor.szDevice;
    if (message == WM_DISPLAYCHANGE || moved) {
      refresh_device_ = monitor.szDevice;
      refresh_channel_->InvokeMethod("displayChanged", nullptr);
    }
  }
  if (message == kAppearanceMessage) {
    appearance_pending_ = false;
    if (window_channel_ && !fullscreen_) {
      window_channel_->InvokeMethod("onAppearanceInvalidated", nullptr);
    }
    return 0;
  }
  if (message == WM_DWMCOMPOSITIONCHANGED || message == WM_DISPLAYCHANGE ||
      (message == WM_ACTIVATE && LOWORD(wparam) != WA_INACTIVE) ||
      (message == WM_SHOWWINDOW && wparam) ||
      (message == WM_POWERBROADCAST &&
       (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND))) {
    InvalidateAppearance();
  }
  if (message == WM_SIZE) {
    if (wparam != appearance_size_state_ && wparam != SIZE_MINIMIZED) {
      InvalidateAppearance();
      PublishChromeState();
    }
    appearance_size_state_ = wparam;
  }
  if (message == WM_STYLECHANGED && wparam == static_cast<WPARAM>(GWL_STYLE)) {
    const auto* style = reinterpret_cast<const STYLESTRUCT*>(lparam);
    if ((style->styleOld ^ style->styleNew) & (WS_POPUP | WS_CAPTION | WS_THICKFRAME)) {
      InvalidateAppearance();
    }
  }
  if ((message == WM_SETTINGCHANGE || message == WM_THEMECHANGED) && window_channel_) {
    window_channel_->InvokeMethod("onAppearanceChanged", nullptr);
  }
  if (message == WM_CLOSE) {
    if (window_channel_) {
      window_channel_->InvokeMethod("onCloseRequest", nullptr);
    }
    return 0;
  }
  if (message == kTrayMessage) {
    if (lparam == WM_LBUTTONDBLCLK) {
      RestoreFromTray();
    } else if (lparam == NIN_BALLOONUSERCLICK) {
      RestoreFromTray();
      if (window_channel_ && !last_notify_site_id_.empty() &&
          !last_notify_room_id_.empty()) {
        window_channel_->InvokeMethod(
            "onNotificationClick",
            std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                {flutter::EncodableValue("siteId"),
                 flutter::EncodableValue(last_notify_site_id_)},
                {flutter::EncodableValue("roomId"),
                 flutter::EncodableValue(last_notify_room_id_)},
            }));
      }
    } else if (lparam == WM_RBUTTONUP) {
      HMENU menu = CreatePopupMenu();
      AppendMenuW(menu, MF_STRING, kShowCommand, L"打开 Simple Live");
      AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      AppendMenuW(menu, MF_STRING, kExitCommand, L"退出 Simple Live");
      POINT cursor;
      GetCursorPos(&cursor);
      SetForegroundWindow(hwnd);
      UINT command = TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_RETURNCMD |
                                           TPM_NONOTIFY, cursor.x, cursor.y,
                                    0, hwnd, nullptr);
      DestroyMenu(menu);
      if (command == kShowCommand) {
        RestoreFromTray();
      } else if (command == kExitCommand) {
        RemoveTrayIcon();
        if (window_channel_) {
          window_channel_->InvokeMethod("onTrayExitRequest", nullptr);
          SetTimer(hwnd, kTrayExitFallbackTimer, 2500, nullptr);
        } else {
          PostMessageW(hwnd, kExitMessage, 0, 0);
        }
      }
    }
    return 0;
  }
  if (message == kExitMessage || message == kUpdateExitMessage) {
    KillTimer(hwnd, kTrayExitFallbackTimer);
    RemoveTrayIcon();
    SetTimer(hwnd, kExitTimer, 100, nullptr);
    return 0;
  }
  if (message == WM_TIMER && wparam == kExitTimer) {
    KillTimer(hwnd, kExitTimer);
    PostQuitMessage(0);
    return 0;
  }
  if (message == WM_TIMER && wparam == kTrayExitFallbackTimer) {
    KillTimer(hwnd, kTrayExitFallbackTimer);
    PostQuitMessage(0);
    return 0;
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
  if (message == WM_NCACTIVATE) {
    return DefWindowProcW(hwnd, message, wparam, -1);
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
