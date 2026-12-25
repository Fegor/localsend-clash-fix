#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <wlanapi.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kNotifyIconId = 0x5153;
constexpr UINT_PTR kNotifyCleanupTimerId = 0x5154;
constexpr UINT kNotifyCleanupDelayMs = 9000;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int required = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (required <= 0) {
    return std::wstring();
  }
  std::wstring result(static_cast<size_t>(required), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        result.data(), required);
  return result;
}

std::string WideToUtf8(const wchar_t* wide) {
  if (wide == nullptr || wide[0] == L'\0') {
    return std::string();
  }
  const int required = ::WideCharToMultiByte(
      CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  if (required <= 1) {
    return std::string();
  }
  std::string result(static_cast<size_t>(required - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, result.data(), required - 1,
                        nullptr, nullptr);
  return result;
}

std::string QueryConnectedWifiSsid() {
  DWORD negotiated_version = 0;
  HANDLE client_handle = nullptr;
  if (::WlanOpenHandle(2, nullptr, &negotiated_version, &client_handle) !=
      ERROR_SUCCESS) {
    return std::string();
  }

  std::string ssid;
  PWLAN_INTERFACE_INFO_LIST iface_list = nullptr;
  if (::WlanEnumInterfaces(client_handle, nullptr, &iface_list) ==
          ERROR_SUCCESS &&
      iface_list != nullptr) {
    for (DWORD i = 0; i < iface_list->dwNumberOfItems; ++i) {
      const WLAN_INTERFACE_INFO& info = iface_list->InterfaceInfo[i];
      if (info.isState != wlan_interface_state_connected) {
        continue;
      }
      DWORD data_size = 0;
      PWLAN_CONNECTION_ATTRIBUTES conn_attrs = nullptr;
      WLAN_OPCODE_VALUE_TYPE value_type = wlan_opcode_value_type_invalid;
      if (::WlanQueryInterface(
              client_handle, &info.InterfaceGuid,
              wlan_intf_opcode_current_connection, nullptr, &data_size,
              reinterpret_cast<PVOID*>(&conn_attrs), &value_type) ==
              ERROR_SUCCESS &&
          conn_attrs != nullptr) {
        const DOT11_SSID& dot11 =
            conn_attrs->wlanAssociationAttributes.dot11Ssid;
        if (dot11.uSSIDLength > 0 &&
            dot11.uSSIDLength <= DOT11_SSID_MAX_LENGTH) {
          ssid.assign(reinterpret_cast<const char*>(dot11.ucSSID),
                      static_cast<size_t>(dot11.uSSIDLength));
        } else if (conn_attrs->strProfileName[0] != L'\0') {
          ssid = WideToUtf8(conn_attrs->strProfileName);
        }
        ::WlanFreeMemory(conn_attrs);
        if (!ssid.empty()) {
          break;
        }
      }
    }
    ::WlanFreeMemory(iface_list);
  }
  ::WlanCloseHandle(client_handle, nullptr);
  return ssid;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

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

  notify_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "org.localsend.localsend_app/windows_notify",
          &flutter::StandardMethodCodec::GetInstance());
  notify_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "showNotification") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) {
            std::string title;
            std::string body;
            const auto title_it =
                args->find(flutter::EncodableValue("title"));
            if (title_it != args->end()) {
              if (const auto* s = std::get_if<std::string>(&title_it->second)) {
                title = *s;
              }
            }
            const auto body_it = args->find(flutter::EncodableValue("body"));
            if (body_it != args->end()) {
              if (const auto* s = std::get_if<std::string>(&body_it->second)) {
                body = *s;
              }
            }
            ShowBalloonNotification(title, body);
            result->Success(flutter::EncodableValue(true));
            return;
          }
          result->Error("INVALID_ARGS", "Expected map with title and body");
          return;
        }
        if (call.method_name() == "getWifiSsid") {
          const std::string ssid = QueryConnectedWifiSsid();
          if (ssid.empty()) {
            result->Success(flutter::EncodableValue());
          } else {
            result->Success(flutter::EncodableValue(ssid));
          }
          return;
        }
        result->NotImplemented();
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  return true;
}

void FlutterWindow::ShowBalloonNotification(const std::string& title,
                                            const std::string& body) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }

  const std::wstring wide_title = Utf8ToWide(title);
  const std::wstring wide_body = Utf8ToWide(body);

  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd;
  nid.uID = kNotifyIconId;
  nid.uFlags = NIF_ICON | NIF_TIP | NIF_INFO;
  nid.hIcon =
      ::LoadIcon(::GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcsncpy_s(nid.szTip, L"LocalSend - Jeff Modified", _TRUNCATE);
  wcsncpy_s(nid.szInfoTitle, wide_title.c_str(), _TRUNCATE);
  wcsncpy_s(nid.szInfo, wide_body.c_str(), _TRUNCATE);
  nid.dwInfoFlags = NIIF_INFO;

  if (!notify_icon_added_) {
    if (::Shell_NotifyIconW(NIM_ADD, &nid)) {
      notify_icon_added_ = true;
    }
  } else {
    ::Shell_NotifyIconW(NIM_MODIFY, &nid);
  }

  ::SetTimer(hwnd, kNotifyCleanupTimerId, kNotifyCleanupDelayMs, nullptr);
}

void FlutterWindow::RemoveBalloonIcon() {
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kNotifyCleanupTimerId);
  }
  if (!notify_icon_added_ || hwnd == nullptr) {
    return;
  }
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd;
  nid.uID = kNotifyIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &nid);
  notify_icon_added_ = false;
}

void FlutterWindow::OnDestroy() {
  RemoveBalloonIcon();
  notify_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case WM_TIMER:
      if (wparam == kNotifyCleanupTimerId) {
        RemoveBalloonIcon();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
