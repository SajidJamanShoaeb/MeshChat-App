#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <mmsystem.h>
#include <windows.h>

#include <atomic>
#include <memory>
#include <mutex>
#include <queue>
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
  static constexpr UINT kWmMicData = WM_APP + 101;
  static void CALLBACK WaveInProc(HWAVEIN hwi, UINT uMsg, DWORD_PTR dwInstance,
                                  DWORD_PTR dwParam1, DWORD_PTR dwParam2);

  void SetupAudioChannel();
  void StartWaveOut(int sample_rate);
  void WriteWaveOutPcm(const std::vector<uint8_t>& pcm);
  void StopWaveOut();
  void StartWaveIn(int sample_rate);
  void StopWaveIn();
  void DrainMicQueueToFlutter();

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> audio_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> mic_event_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> mic_sink_;

  std::mutex audio_mutex_;
  HWAVEOUT wave_out_ = nullptr;
  std::vector<WAVEHDR*> inflight_headers_;

  std::mutex mic_mutex_;
  HWAVEIN wave_in_ = nullptr;
  std::atomic<bool> mic_active_{false};
  std::vector<WAVEHDR*> mic_headers_;
  std::queue<std::vector<uint8_t>> mic_pcm_queue_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
