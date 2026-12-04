#include "flutter_window.h"

#include <commdlg.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

#pragma comment(lib, "dwmapi.lib")

namespace {
constexpr UINT kWmTrayIcon = WM_APP + 101;
constexpr UINT kWmShowExisting = WM_APP + 102;
constexpr ULONG_PTR kCopyDataOpenVC = 0x56324331;
constexpr UINT kTrayIconId = 1;
constexpr UINT kCmdTrayShow = 2001;
constexpr UINT kCmdTrayToggle = 2002;
constexpr UINT kCmdTrayQuit = 2003;
constexpr wchar_t kBannerClassName[] = L"V2ConnectLiveBannerClass";

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (len <= 0) return L"";
  std::wstring out(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, out.data(), len);
  if (!out.empty() && out.back() == L'\0') out.pop_back();
  return out;
}

std::optional<std::string> RunOpenFileDialog(HWND hwnd, const wchar_t* filter) {
  wchar_t path_buf[MAX_PATH] = L"";
  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = hwnd;
  ofn.lpstrFilter = filter;
  ofn.lpstrFile = path_buf;
  ofn.nMaxFile = MAX_PATH;
  ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
  if (::GetOpenFileNameW(&ofn)) {
    return Utf8FromUtf16(path_buf);
  }
  return std::nullopt;
}

std::optional<std::string> RunSaveFileDialog(HWND hwnd,
                                             const wchar_t* filter,
                                             const wchar_t* def_ext,
                                             const std::string& suggested,
                                             const wchar_t* fallback_name) {
  wchar_t path_buf[MAX_PATH] = L"";
  if (!suggested.empty()) {
    int wlen = ::MultiByteToWideChar(CP_UTF8, 0, suggested.c_str(), -1,
                                     path_buf, MAX_PATH - 1);
    if (wlen <= 0) {
      wcscpy_s(path_buf, fallback_name);
    }
  } else {
    wcscpy_s(path_buf, fallback_name);
  }
  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = hwnd;
  ofn.lpstrFilter = filter;
  ofn.lpstrDefExt = def_ext;
  ofn.lpstrFile = path_buf;
  ofn.nMaxFile = MAX_PATH;
  ofn.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
  if (::GetSaveFileNameW(&ofn)) {
    return Utf8FromUtf16(path_buf);
  }
  return std::nullopt;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_minimized)
    : project_(project), start_minimized_(start_minimized) {}

FlutterWindow::~FlutterWindow() {
  DestroyLiveBanner();
  RemoveTrayIcon();
}

bool FlutterWindow::IsProcessElevated() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION elev{};
  DWORD cb = sizeof(elev);
  BOOL ok = ::GetTokenInformation(token, TokenElevation, &elev, sizeof(elev), &cb);
  ::CloseHandle(token);
  return ok && elev.TokenIsElevated != 0;
}

bool FlutterWindow::RestartElevated() {
  wchar_t exe_path[MAX_PATH] = L"";
  if (::GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) {
    return false;
  }
  HINSTANCE res = ::ShellExecuteW(this->GetHandle(), L"runas", exe_path,
                                  L"--elevated", nullptr, SW_SHOWNORMAL);
  if (reinterpret_cast<INT_PTR>(res) > 32) {
    ::PostMessageW(this->GetHandle(), WM_CLOSE, 0, 0);
    return true;
  }
  return false;
}

bool FlutterWindow::AllowFirewallPorts(int http_port, int socks_port) {
  wchar_t exe_path[MAX_PATH] = L"";
  ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  std::wstring cmd =
      L"/c netsh advfirewall firewall delete rule name=\"V2connect Hotspot Proxy\" >nul 2>&1 & "
      L"netsh advfirewall firewall add rule name=\"V2connect Hotspot Proxy\" "
      L"dir=in action=allow protocol=TCP localport=" +
      std::to_wstring(http_port) + L"," + std::to_wstring(socks_port) +
      L" profile=private,public";
  HINSTANCE res = ::ShellExecuteW(this->GetHandle(), L"runas", L"cmd.exe",
                                  cmd.c_str(), nullptr, SW_HIDE);
  return reinterpret_cast<INT_PTR>(res) > 32;
}

HICON FlutterWindow::CreateStatusTrayIcon(bool connected) {
  constexpr int kSize = 16;
  BITMAPV5HEADER bi{};
  bi.bV5Size = sizeof(bi);
  bi.bV5Width = kSize;
  bi.bV5Height = -kSize;
  bi.bV5Planes = 1;
  bi.bV5BitCount = 32;
  bi.bV5Compression = BI_BITFIELDS;
  bi.bV5RedMask = 0x00FF0000;
  bi.bV5GreenMask = 0x0000FF00;
  bi.bV5BlueMask = 0x000000FF;
  bi.bV5AlphaMask = 0xFF000000;

  void* bits = nullptr;
  HDC hdc = ::GetDC(nullptr);
  HBITMAP color_bmp = ::CreateDIBSection(
      hdc, reinterpret_cast<BITMAPINFO*>(&bi), DIB_RGB_COLORS, &bits, nullptr, 0);
  ::ReleaseDC(nullptr, hdc);
  if (!color_bmp || !bits) {
    return ::LoadIcon(::GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  }

  auto* pixels = static_cast<uint32_t*>(bits);
  const uint32_t ring_color = connected ? 0xFF00E5A0 : 0xFF8B5CF6;
  const uint32_t bg_color = 0xFF0D1117;
  const uint32_t core_color = connected ? 0xFF00E5A0 : 0xFFFFFFFF;

  for (int y = 0; y < kSize; ++y) {
    for (int x = 0; x < kSize; ++x) {
      float dx = (x + 0.5f) - 8.0f;
      float dy = (y + 0.5f) - 8.0f;
      float d2 = dx * dx + dy * dy;
      uint32_t px = 0x00000000;
      if (d2 <= 56.25f) {
        if (d2 >= 32.0f) {
          px = ring_color;
        } else if (d2 <= 12.25f) {
          px = core_color;
        } else {
          px = bg_color;
        }
      }
      pixels[y * kSize + x] = px;
    }
  }

  HBITMAP mask_bmp = ::CreateBitmap(kSize, kSize, 1, 1, nullptr);
  ICONINFO ii{};
  ii.fIcon = TRUE;
  ii.hbmColor = color_bmp;
  ii.hbmMask = mask_bmp;
  HICON icon = ::CreateIconIndirect(&ii);

  ::DeleteObject(color_bmp);
  ::DeleteObject(mask_bmp);
  if (!icon) {
    return ::LoadIcon(::GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  }
  return icon;
}

void FlutterWindow::InitTrayIcon(HWND hwnd) {
  if (tray_added_ || !hwnd) return;
  tray_icon_ = CreateStatusTrayIcon(false);
  tray_nid_ = {};
  tray_nid_.cbSize = sizeof(tray_nid_);
  tray_nid_.hWnd = hwnd;
  tray_nid_.uID = kTrayIconId;
  tray_nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  tray_nid_.uCallbackMessage = kWmTrayIcon;
  tray_nid_.hIcon = tray_icon_;
  wcscpy_s(tray_nid_.szTip, L"V2connect \u2014 Disconnected");
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &tray_nid_) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_nid_);
    tray_added_ = false;
  }
  if (tray_icon_) {
    ::DestroyIcon(tray_icon_);
    tray_icon_ = nullptr;
  }
}

void FlutterWindow::UpdateTrayStatus(bool connected,
                                     const std::string& tooltip_utf8) {
  if (!tray_added_) return;
  bool icon_changed = (tray_connected_ != connected);
  tray_connected_ = connected;
  if (icon_changed) {
    HICON next_icon = CreateStatusTrayIcon(connected);
    if (next_icon) {
      if (tray_icon_) ::DestroyIcon(tray_icon_);
      tray_icon_ = next_icon;
      tray_nid_.hIcon = tray_icon_;
    }
  }
  std::wstring tip = Utf16FromUtf8(tooltip_utf8);
  if (tip.empty()) {
    tip = connected ? L"V2connect \u2014 Connected" : L"V2connect \u2014 Disconnected";
  }
  tray_nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  wcsncpy_s(tray_nid_.szTip, tip.c_str(), _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &tray_nid_);
}

void FlutterWindow::ShowTrayBalloon(const std::string& title_utf8,
                                    const std::string& body_utf8) {
  if (!tray_added_) return;
  NOTIFYICONDATAW nid = tray_nid_;
  nid.uFlags = NIF_INFO;
  nid.dwInfoFlags = NIIF_INFO;
  std::wstring title = Utf16FromUtf8(title_utf8);
  std::wstring body = Utf16FromUtf8(body_utf8);
  wcsncpy_s(nid.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(nid.szInfo, body.c_str(), _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &nid);
}

LRESULT CALLBACK FlutterWindow::LiveBannerWndProc(HWND hwnd, UINT msg,
                                                  WPARAM wp, LPARAM lp) {
  auto* self = reinterpret_cast<FlutterWindow*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  switch (msg) {
    case WM_PAINT: {
      PAINTSTRUCT ps{};
      HDC hdc = ::BeginPaint(hwnd, &ps);
      RECT rc{};
      ::GetClientRect(hwnd, &rc);

      // Dark obsidian card with emerald green live border
      HBRUSH bg = ::CreateSolidBrush(RGB(13, 17, 23));
      ::FillRect(hdc, &rc, bg);
      ::DeleteObject(bg);

      HPEN border_pen = ::CreatePen(PS_SOLID, 2, RGB(0, 229, 160));
      HGDIOBJ old_pen = ::SelectObject(hdc, border_pen);
      HGDIOBJ old_brush = ::SelectObject(hdc, ::GetStockObject(NULL_BRUSH));
      ::RoundRect(hdc, 1, 1, rc.right - 1, rc.bottom - 1, 12, 12);
      ::SelectObject(hdc, old_brush);
      ::SelectObject(hdc, old_pen);
      ::DeleteObject(border_pen);

      // Glowing emerald status dot
      HBRUSH dot = ::CreateSolidBrush(RGB(0, 229, 160));
      HPEN dot_pen = ::CreatePen(PS_SOLID, 1, RGB(0, 229, 160));
      old_pen = ::SelectObject(hdc, dot_pen);
      old_brush = ::SelectObject(hdc, dot);
      ::Ellipse(hdc, 12, 15, 22, 25);
      ::SelectObject(hdc, old_brush);
      ::SelectObject(hdc, old_pen);
      ::DeleteObject(dot);
      ::DeleteObject(dot_pen);

      ::SetBkMode(hdc, TRANSPARENT);
      if (self) {
        HFONT title_font = ::CreateFontW(
            15, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
            DEFAULT_PITCH, L"Segoe UI");
        HFONT stats_font = ::CreateFontW(
            13, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
            FIXED_PITCH, L"Consolas");

        HGDIOBJ old_font = ::SelectObject(hdc, title_font);
        ::SetTextColor(hdc, RGB(240, 246, 252));
        RECT trc = {30, 8, rc.right - 10, 27};
        ::DrawTextW(hdc, self->banner_title_.c_str(), -1, &trc,
                    DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS);

        ::SelectObject(hdc, stats_font);
        ::SetTextColor(hdc, RGB(0, 229, 160));
        RECT src = {30, 28, rc.right - 10, 48};
        ::DrawTextW(hdc, self->banner_stats_.c_str(), -1, &src,
                    DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS);

        ::SelectObject(hdc, old_font);
        ::DeleteObject(title_font);
        ::DeleteObject(stats_font);
      }

      ::EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_LBUTTONUP:
      if (self) {
        self->RestoreFromTray(self->GetHandle());
      }
      return 0;
    case WM_RBUTTONUP:
      if (self && self->window_channel_) {
        self->window_channel_->InvokeMethod("trayToggleConnect", nullptr);
      }
      return 0;
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

void FlutterWindow::UpdateLiveBanner(const std::string& title_utf8,
                                     const std::string& stats_utf8) {
  banner_title_ = Utf16FromUtf8(title_utf8);
  banner_stats_ = Utf16FromUtf8(stats_utf8);

  if (!banner_hwnd_) {
    static bool registered = false;
    HINSTANCE hinst = ::GetModuleHandleW(nullptr);
    if (!registered) {
      WNDCLASSEXW wc{};
      wc.cbSize = sizeof(wc);
      wc.lpfnWndProc = LiveBannerWndProc;
      wc.hInstance = hinst;
      wc.hCursor = ::LoadCursorW(nullptr, IDC_HAND);
      wc.lpszClassName = kBannerClassName;
      ::RegisterClassExW(&wc);
      registered = true;
    }
    RECT wa{};
    ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
    constexpr int kW = 292;
    constexpr int kH = 54;
    int x = wa.right - kW - 14;
    int y = wa.bottom - kH - 12;

    banner_hwnd_ = ::CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
        kBannerClassName, L"V2connect Live Usage",
        WS_POPUP, x, y, kW, kH, nullptr, nullptr, hinst, nullptr);
    if (banner_hwnd_) {
      ::SetWindowLongPtrW(banner_hwnd_, GWLP_USERDATA,
                          reinterpret_cast<LONG_PTR>(this));
      // Windows 11 rounded corners when supported
      const DWORD round_pref = 2;  // DWMWCP_ROUND
      ::DwmSetWindowAttribute(banner_hwnd_, 33, &round_pref, sizeof(round_pref));
    }
  }

  if (banner_hwnd_) {
    if (!::IsWindowVisible(banner_hwnd_)) {
      ::ShowWindow(banner_hwnd_, SW_SHOWNOACTIVATE);
    }
    ::InvalidateRect(banner_hwnd_, nullptr, FALSE);
  }
}

void FlutterWindow::HideLiveBanner() {
  if (banner_hwnd_ && ::IsWindowVisible(banner_hwnd_)) {
    ::ShowWindow(banner_hwnd_, SW_HIDE);
  }
}

void FlutterWindow::DestroyLiveBanner() {
  if (banner_hwnd_) {
    ::DestroyWindow(banner_hwnd_);
    banner_hwnd_ = nullptr;
  }
}

void FlutterWindow::RestoreFromTray(HWND hwnd) {
  if (!hwnd) return;
  ::ShowWindow(hwnd, SW_SHOW);
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  }
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;
  ::AppendMenuW(menu, MF_STRING, kCmdTrayShow, L"Show V2connect");
  ::AppendMenuW(menu, MF_STRING, kCmdTrayToggle,
                tray_connected_ ? L"Disconnect Tunnel" : L"Connect Tunnel");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kCmdTrayQuit, L"Quit V2connect");

  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  UINT cmd = ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y,
                              0, hwnd, nullptr);
  ::DestroyMenu(menu);

  if (cmd == kCmdTrayShow) {
    RestoreFromTray(hwnd);
  } else if (cmd == kCmdTrayToggle) {
    if (window_channel_) {
      window_channel_->InvokeMethod("trayToggleConnect", nullptr);
    }
  } else if (cmd == kCmdTrayQuit) {
    if (window_channel_) {
      window_channel_->InvokeMethod("trayQuit", nullptr);
    } else {
      ::PostMessage(hwnd, WM_CLOSE, 0, 0);
    }
  }
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  InitTrayIcon(this->GetHandle());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "v2connect/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd = this->GetHandle();
        const std::string& method = call.method_name();
        if (method == "minimize") {
          if (hwnd) ::ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "hideToTray") {
          if (hwnd) ::ShowWindow(hwnd, SW_HIDE);
          result->Success();
        } else if (method == "showWindow") {
          RestoreFromTray(hwnd);
          result->Success();
        } else if (method == "isElevated") {
          result->Success(flutter::EncodableValue(IsProcessElevated()));
        } else if (method == "restartAsAdmin") {
          result->Success(flutter::EncodableValue(RestartElevated()));
        } else if (method == "allowHotspotFirewall") {
          int hp = 10809;
          int sp = 10808;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto h_it = map->find(flutter::EncodableValue("httpPort"));
            if (h_it != map->end()) {
              if (const auto* v = std::get_if<int>(&h_it->second)) hp = *v;
            }
            auto s_it = map->find(flutter::EncodableValue("socksPort"));
            if (s_it != map->end()) {
              if (const auto* v = std::get_if<int>(&s_it->second)) sp = *v;
            }
          }
          result->Success(flutter::EncodableValue(AllowFirewallPorts(hp, sp)));
        } else if (method == "updateTrayStatus") {
          bool connected = false;
          std::string tooltip;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto c_it = map->find(flutter::EncodableValue("connected"));
            if (c_it != map->end()) {
              if (const auto* b = std::get_if<bool>(&c_it->second)) {
                connected = *b;
              }
            }
            auto t_it = map->find(flutter::EncodableValue("tooltip"));
            if (t_it != map->end()) {
              if (const auto* s = std::get_if<std::string>(&t_it->second)) {
                tooltip = *s;
              }
            }
          }
          UpdateTrayStatus(connected, tooltip);
          result->Success();
        } else if (method == "showNotification") {
          std::string title, body;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto t_it = map->find(flutter::EncodableValue("title"));
            if (t_it != map->end()) {
              if (const auto* s = std::get_if<std::string>(&t_it->second)) {
                title = *s;
              }
            }
            auto b_it = map->find(flutter::EncodableValue("body"));
            if (b_it != map->end()) {
              if (const auto* s = std::get_if<std::string>(&b_it->second)) {
                body = *s;
              }
            }
          }
          ShowTrayBalloon(title, body);
          result->Success();
        } else if (method == "updateLiveBanner") {
          std::string title, stats;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto t_it = map->find(flutter::EncodableValue("title"));
            if (t_it != map->end()) {
              if (const auto* s = std::get_if<std::string>(&t_it->second)) {
                title = *s;
              }
            }
            auto s_it = map->find(flutter::EncodableValue("stats"));
            if (s_it != map->end()) {
              if (const auto* s = std::get_if<std::string>(&s_it->second)) {
                stats = *s;
              }
            }
          }
          UpdateLiveBanner(title, stats);
          result->Success();
        } else if (method == "hideLiveBanner") {
          HideLiveBanner();
          result->Success();
        } else if (method == "close") {
          HideLiveBanner();
          if (hwnd) ::PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "startDrag") {
          if (hwnd) {
            ::ReleaseCapture();
            ::SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          }
          result->Success();
        } else if (method == "pickOpenVCFile") {
          auto path = RunOpenFileDialog(
              hwnd, L"V2connect Config (*.vc)\0*.vc\0All Files (*.*)\0*.*\0");
          result->Success(path ? flutter::EncodableValue(*path)
                               : flutter::EncodableValue());
        } else if (method == "pickSaveVCFile") {
          std::string suggested;
          if (const auto* s = std::get_if<std::string>(call.arguments())) {
            suggested = *s;
          }
          auto path = RunSaveFileDialog(
              hwnd, L"V2connect Config (*.vc)\0*.vc\0All Files (*.*)\0*.*\0",
              L"vc", suggested, L"config.vc");
          result->Success(path ? flutter::EncodableValue(*path)
                               : flutter::EncodableValue());
        } else if (method == "pickSaveTextFile") {
          std::string suggested;
          if (const auto* s = std::get_if<std::string>(call.arguments())) {
            suggested = *s;
          }
          auto path = RunSaveFileDialog(
              hwnd, L"Text Log (*.txt)\0*.txt\0All Files (*.*)\0*.*\0",
              L"txt", suggested, L"v2connect-logs.txt");
          result->Success(path ? flutter::EncodableValue(*path)
                               : flutter::EncodableValue());
        } else if (method == "pickSaveJsonFile") {
          std::string suggested;
          if (const auto* s = std::get_if<std::string>(call.arguments())) {
            suggested = *s;
          }
          auto path = RunSaveFileDialog(
              hwnd, L"V2connect Backup (*.json)\0*.json\0All Files (*.*)\0*.*\0",
              L"json", suggested, L"v2connect-backup.json");
          result->Success(path ? flutter::EncodableValue(*path)
                               : flutter::EncodableValue());
        } else if (method == "pickOpenJsonFile") {
          auto path = RunOpenFileDialog(
              hwnd, L"V2connect Backup (*.json)\0*.json\0All Files (*.*)\0*.*\0");
          result->Success(path ? flutter::EncodableValue(*path)
                               : flutter::EncodableValue());
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (!start_minimized_) {
      this->Show();
    }
  });

  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  DestroyLiveBanner();
  RemoveTrayIcon();
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kWmTrayIcon) {
    if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
      RestoreFromTray(hwnd);
      return 0;
    } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
      ShowTrayMenu(hwnd);
      return 0;
    }
  }

  if (message == kWmShowExisting) {
    RestoreFromTray(hwnd);
    return 0;
  }

  // Receive .vc file path forwarded by a second instance click in File Explorer!
  if (message == WM_COPYDATA && lparam != 0) {
    const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
    if (cds->dwData == kCopyDataOpenVC && cds->lpData && cds->cbData > 1) {
      std::string vc_path(static_cast<const char*>(cds->lpData));
      if (window_channel_) {
        window_channel_->InvokeMethod(
            "openVCFile",
            std::make_unique<flutter::EncodableValue>(vc_path));
      }
      RestoreFromTray(hwnd);
      return TRUE;
    }
  }

  if (message == WM_QUERYENDSESSION) {
    if (window_channel_) {
      window_channel_->InvokeMethod("trayQuit", nullptr);
    }
    return TRUE;
  }
  if (message == WM_ENDSESSION && wparam == TRUE) {
    DestroyLiveBanner();
    RemoveTrayIcon();
    return 0;
  }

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
