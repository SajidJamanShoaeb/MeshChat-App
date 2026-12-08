#include "flutter_window.h"

#include "flutter/generated_plugin_registrant.h"

#include <cstring>

Win32Window::Win32Window() = default;

Win32Window::~Win32Window() {
  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
}

bool Win32Window::Create(const std::wstring& title, const Point& origin,
                         const Size& size) {
  WNDCLASS window_class = {};
  window_class.lpfnWndProc = Win32Window::WndProc;
  window_class.hInstance = GetModuleHandle(nullptr);
  window_class.lpszClassName = L"MESHCHAT_FLUTTER_WIN32";
  window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
  RegisterClass(&window_class);

  window_handle_ = CreateWindow(
      window_class.lpszClassName, title.c_str(), WS_OVERLAPPEDWINDOW,
      origin.x, origin.y, size.width, size.height, nullptr, nullptr,
      window_class.hInstance, this);
  if (!window_handle_) {
    return false;
  }
  ShowWindow(window_handle_, SW_SHOWNORMAL);
  return OnCreate();
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame;
  GetClientRect(window_handle_, &frame);
  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);
  SetFocus(child_content_);
}

bool Win32Window::OnCreate() { return true; }
void Win32Window::OnDestroy() {}

LRESULT Win32Window::MessageHandler(HWND hwnd, UINT const message,
                                    WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  switch (message) {
    case WM_SIZE: {
      if (child_content_ != nullptr) {
        RECT rect;
        GetClientRect(hwnd, &rect);
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }
    case WM_DESTROY:
      OnDestroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;
  }
  return DefWindowProc(hwnd, message, wparam, lparam);
}

LRESULT CALLBACK Win32Window::WndProc(HWND const window, UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));
  } else if (Win32Window* that = reinterpret_cast<Win32Window*>(
                 GetWindowLongPtr(window, GWLP_USERDATA))) {
    return that->MessageHandler(window, message, wparam, lparam);
  }
  return DefWindowProc(window, message, wparam, lparam);
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() { StopWaveOut(); }

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame;
  GetClientRect(GetHandle(), &frame);
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }

  RegisterPlugins(flutter_controller_->engine());
  SetupAudioChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    ShowWindow(GetHandle(), SW_SHOWNORMAL);
  });
  return true;
}

void FlutterWindow::OnDestroy() {
  StopWaveOut();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) {
      return *result;
    }
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::SetupAudioChannel() {
  audio_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "meshchat/audio_player",
      &flutter::StandardMethodCodec::GetInstance());

  audio_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "start") {
          int sample_rate = 16000;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("sampleRate"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<int>(&it->second)) {
                sample_rate = *val;
              }
            }
          }
          StartWaveOut(sample_rate);
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "writePcm") {
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("pcm"));
            if (it != args->end()) {
              if (const auto* bytes = std::get_if<std::vector<uint8_t>>(&it->second)) {
                WriteWaveOutPcm(*bytes);
              }
            }
          }
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "setSpeakerphone") {
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "stop") {
          StopWaveOut();
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::StartWaveOut(int sample_rate) {
  StopWaveOut();
  std::lock_guard<std::mutex> lock(audio_mutex_);

  WAVEFORMATEX wfx = {};
  wfx.wFormatTag = WAVE_FORMAT_PCM;
  wfx.nChannels = 1;
  wfx.nSamplesPerSec = static_cast<DWORD>(sample_rate);
  wfx.wBitsPerSample = 16;
  wfx.nBlockAlign = (wfx.nChannels * wfx.wBitsPerSample) / 8;
  wfx.nAvgBytesPerSec = wfx.nSamplesPerSec * wfx.nBlockAlign;

  waveOutOpen(&wave_out_, WAVE_MAPPER, &wfx, 0, 0, CALLBACK_NULL);
}

void FlutterWindow::WriteWaveOutPcm(const std::vector<uint8_t>& pcm) {
  std::lock_guard<std::mutex> lock(audio_mutex_);
  if (!wave_out_ || pcm.empty()) return;

  // Reclaim finished buffers first
  auto it = inflight_headers_.begin();
  while (it != inflight_headers_.end()) {
    WAVEHDR* hdr = *it;
    if (hdr->dwFlags & WHDR_DONE) {
      waveOutUnprepareHeader(wave_out_, hdr, sizeof(WAVEHDR));
      delete[] hdr->lpData;
      delete hdr;
      it = inflight_headers_.erase(it);
    } else {
      ++it;
    }
  }

  auto* buffer = new char[pcm.size()];
  std::memcpy(buffer, pcm.data(), pcm.size());

  auto* header = new WAVEHDR();
  std::memset(header, 0, sizeof(WAVEHDR));
  header->lpData = buffer;
  header->dwBufferLength = static_cast<DWORD>(pcm.size());

  if (waveOutPrepareHeader(wave_out_, header, sizeof(WAVEHDR)) == MMSYSERR_NOERROR) {
    waveOutWrite(wave_out_, header, sizeof(WAVEHDR));
    inflight_headers_.push_back(header);
  } else {
    delete[] buffer;
    delete header;
  }
}

void FlutterWindow::StopWaveOut() {
  std::lock_guard<std::mutex> lock(audio_mutex_);
  if (wave_out_) {
    waveOutReset(wave_out_);
    for (WAVEHDR* hdr : inflight_headers_) {
      waveOutUnprepareHeader(wave_out_, hdr, sizeof(WAVEHDR));
      delete[] hdr->lpData;
      delete hdr;
    }
    inflight_headers_.clear();
    waveOutClose(wave_out_);
    wave_out_ = nullptr;
  }
}
