#include "flutter_window.h"

#include <optional>
#include <windows.h>
#include <commctrl.h>

#include "flutter/generated_plugin_registrant.h"

#ifndef PEN_FLAG_BARREL
#define PEN_FLAG_BARREL 0x0001
#endif
#ifndef PEN_FLAG_INVERTED
#define PEN_FLAG_INVERTED 0x0002
#endif
#ifndef PEN_FLAG_ERASER
#define PEN_FLAG_ERASER 0x0004
#endif

// POINTER_FLAG button masks
#ifndef POINTER_FLAG_FIRSTBUTTON
#define POINTER_FLAG_FIRSTBUTTON  0x00000010
#endif
#ifndef POINTER_FLAG_SECONDBUTTON
#define POINTER_FLAG_SECONDBUTTON 0x00000020
#endif
#ifndef POINTER_FLAG_THIRDBUTTON
#define POINTER_FLAG_THIRDBUTTON  0x00000040
#endif
#ifndef POINTER_FLAG_FOURTHBUTTON
#define POINTER_FLAG_FOURTHBUTTON 0x00000080
#endif
#ifndef POINTER_FLAG_FIFTHBUTTON
#define POINTER_FLAG_FIFTHBUTTON  0x00000100
#endif

#define PEN_SUBCLASS_ID 1

static flutter::MethodChannel<flutter::EncodableValue>* g_pen_channel = nullptr;
static bool g_last_barrel_state = false;
static bool g_last_second_button_state = false;
static UINT32 g_last_pen_flags = 0; // For debugging raw flags

static LRESULT CALLBACK PenSubclassProc(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
    UINT_PTR subclass_id, DWORD_PTR ref_data) {

  switch (message) {
    case WM_POINTERDOWN:
    case WM_POINTERUPDATE:
    case WM_POINTERUP: {
      UINT32 pointer_id = GET_POINTERID_WPARAM(wparam);
      POINTER_INPUT_TYPE pointer_type = PT_POINTER;
      if (GetPointerType(pointer_id, &pointer_type) && pointer_type == PT_PEN) {
        POINTER_PEN_INFO pen_info = {};
        if (GetPointerPenInfo(pointer_id, &pen_info)) {
          
          // Debug output to see exactly what the Lenovo Pen 3 sends for each button
          if (pen_info.penFlags != g_last_pen_flags || message == WM_POINTERDOWN) {
            g_last_pen_flags = pen_info.penFlags;
            if (g_pen_channel) {
              flutter::EncodableMap map;
              map[flutter::EncodableValue("penFlags")] = flutter::EncodableValue((int32_t)pen_info.penFlags);
              map[flutter::EncodableValue("pointerFlags")] = flutter::EncodableValue((int32_t)pen_info.pointerInfo.pointerFlags);
              map[flutter::EncodableValue("buttonChange")] = flutter::EncodableValue((int32_t)pen_info.pointerInfo.ButtonChangeType);
              map[flutter::EncodableValue("message")] = flutter::EncodableValue((int32_t)message);
              g_pen_channel->InvokeMethod("penDebug", std::make_unique<flutter::EncodableValue>(map));
            }
          }

          // --- Button 1: Barrel button → Eraser ---
          bool barrel = (pen_info.penFlags & PEN_FLAG_BARREL) != 0;
          bool eraser_end = (pen_info.penFlags & PEN_FLAG_ERASER) != 0;
          bool is_eraser_active = barrel || eraser_end;

          if (is_eraser_active != g_last_barrel_state) {
            g_last_barrel_state = is_eraser_active;
            if (g_pen_channel) {
              g_pen_channel->InvokeMethod(
                  "barrelButton",
                  std::make_unique<flutter::EncodableValue>(is_eraser_active));
            }
          }

          // --- Button 2: Detect via pointerFlags ---
          UINT32 pf = pen_info.pointerInfo.pointerFlags;
          bool second_btn = (pf & POINTER_FLAG_THIRDBUTTON) != 0 ||
                            (pf & POINTER_FLAG_FOURTHBUTTON) != 0 ||
                            (pf & POINTER_FLAG_FIFTHBUTTON) != 0;

          auto bct = pen_info.pointerInfo.ButtonChangeType;
          if (bct == POINTER_CHANGE_THIRDBUTTON_DOWN ||
              bct == POINTER_CHANGE_FOURTHBUTTON_DOWN ||
              bct == POINTER_CHANGE_FIFTHBUTTON_DOWN) {
            second_btn = true;
          }
          if (bct == POINTER_CHANGE_THIRDBUTTON_UP ||
              bct == POINTER_CHANGE_FOURTHBUTTON_UP ||
              bct == POINTER_CHANGE_FIFTHBUTTON_UP) {
            second_btn = false;
          }

          if (second_btn != g_last_second_button_state) {
            g_last_second_button_state = second_btn;
            if (g_pen_channel) {
              g_pen_channel->InvokeMethod(
                  "secondButton",
                  std::make_unique<flutter::EncodableValue>(second_btn));
            }
          }
        }
      }
      break;
    }
    case WM_NCDESTROY:
      RemoveWindowSubclass(hwnd, PenSubclassProc, subclass_id);
      g_pen_channel = nullptr;
      break;
  }

  return DefSubclassProc(hwnd, message, wparam, lparam);
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) { return false; }
  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) { return false; }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  pen_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(),
      "inkflow/pen_barrel",
      &flutter::StandardMethodCodec::GetInstance());

  g_pen_channel = pen_channel_.get();
  g_last_barrel_state = false;
  g_last_second_button_state = false;
  g_last_pen_flags = 0;

  HWND child_hwnd = flutter_controller_->view()->GetNativeWindow();
  if (child_hwnd) {
    SetWindowSubclass(child_hwnd, PenSubclassProc, PEN_SUBCLASS_ID, 0);
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() { this->Show(); });
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  g_pen_channel = nullptr;
  if (flutter_controller_) { flutter_controller_ = nullptr; }
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam, LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) { return *result; }
  }
  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
