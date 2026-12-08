#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <mmsystem.h>
#include <windows.h>

#include <memory>
#include <mutex>
#include <vector>

class Win32Window {
 public:
  struct Point {
    unsigned int x;
    unsigned int y;
    Point(unsigned int x, unsigned int y) : x(x), y(y) {}
  };
  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height) : width(width), height(height) {}
  };

  Win32Window();
  virtual ~Win32Window();
  bool Create(const std::wstring& title, const Point& origin, const Size& size);
  void SetQuitOnClose(bool quit_on_close);
  HWND GetHandle() { return window_handle_; }

 protected:
  virtual bool OnCreate();
  virtual void OnDestroy();
  virtual LRESULT MessageHandler(HWND window, UINT const message,
                                 WPARAM const wparam, LPARAM const lparam) noexcept;
  void SetChildContent(HWND content);

 private:
  static LRESULT CALLBACK WndProc(HWND const window, UINT const message,
                                  WPARAM const wparam, LPARAM const lparam) noexcept;
  bool quit_on_close_ = false;
  HWND window_handle_ = nullptr;
  HWND child_content_ = nullptr;
};

class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message,
                         WPARAM const wparam, LPARAM const lparam) noexcept override;

 private:
  void SetupAudioChannel();
  void StartWaveOut(int sample_rate);
  void WriteWaveOutPcm(const std::vector<uint8_t>& pcm);
  void StopWaveOut();

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> audio_channel_;

  std::mutex audio_mutex_;
  HWAVEOUT wave_out_ = nullptr;
  std::vector<WAVEHDR*> inflight_headers_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
