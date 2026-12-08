#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "win32_window.h"
#include "windows_share_bridge.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void EnsureTrayIcon();
  void HideToTray();
  void RestoreFromTray();
  void RemoveTrayIcon();
  void ShowTrayNotification(const std::wstring& title,
                            const std::wstring& body,
                            const std::string& site_id,
                            const std::string& room_id);
  void InvalidateAppearance();
  LRESULT CaptionHitTest(HWND window, LPARAM position) const;
  flutter::EncodableMap ChromeState();
  void PublishChromeState();
  void SetMaximizeFeedback(bool hovered, bool pressed);
  bool SetFullscreen(bool enabled);
  static LRESULT CALLBACK FlutterViewSubclass(HWND view, UINT message,
      WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR owner);
  HWND flutter_view_ = nullptr;
  LONG caption_height_ = 0;
  LONG caption_button_width_ = 0;
  LONG caption_drag_width_ = 0;
  bool fullscreen_ = false;
  bool compact_window_ = false;
  bool maximize_hovered_ = false;
  bool maximize_pressed_ = false;
  LONG_PTR windowed_style_ = 0;
  RECT windowed_bounds_{};
  WINDOWPLACEMENT windowed_placement_{};
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> chrome_channel_;
  flutter::EncodableMap DisplayCapabilities();
  std::wstring refresh_device_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> refresh_channel_;
  bool appearance_pending_ = false;
  WPARAM appearance_size_state_ = SIZE_RESTORED;
  bool tray_icon_visible_ = false;
  HWND tray_window_ = nullptr;
  std::string last_notify_site_id_;
  std::string last_notify_room_id_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
  std::unique_ptr<WindowsShareBridge> windows_share_bridge_;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
