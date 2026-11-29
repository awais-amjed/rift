#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "gpu_watch.h"
#include "mic_badge.h"
#include "seen_watch.h"
#include "single_instance.h"
#include "stream_texture.h"
#include "tray_icon.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // |single_instance| is told when Dart begins to quit, and outlives this.
  FlutterWindow(const flutter::DartProject& project,
                SingleInstance* single_instance);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // EventChannel that forwards Win32 global keyboard hook events to Dart.
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> ptt_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> ptt_event_sink_;

  // MethodChannel on which Dart says which hooks it needs
  // (GlobalKeyHook::Want).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      ptt_want_channel_;

  // Configure |ptt_channel_| and |ptt_want_channel_| against the running
  // Flutter engine.
  void SetupPttChannel();

  // EventChannel that tells Dart whether anybody can see this window, while
  // Dart listens (SeenWatch).
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>>
      seen_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>
      seen_event_sink_;
  std::unique_ptr<SeenWatch> seen_watch_;

  // Configure |seen_channel_| against the running Flutter engine.
  void SetupSeenChannel();

  // MethodChannel between Dart and the tray icon: Dart adds and removes it,
  // and hears what was chosen on it.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> tray_channel_;
  std::unique_ptr<TrayIcon> tray_icon_;

  // Configure |tray_channel_| against the running Flutter engine.
  void SetupTrayChannel();

  // MethodChannel on which Dart says it has begun to quit
  // (SingleInstance::Quitting), as the Linux runner hears it too.
  SingleInstance* single_instance_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      single_instance_channel_;
  void SetupSingleInstanceChannel();

  // MethodChannel on which Dart says whether people in the call can hear the
  // person: the taskbar's badge and the tray's icon show it.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      mic_badge_channel_;
  std::unique_ptr<MicBadge> mic_badge_;
  // What Dart last said, for a tray icon put up after it.
  bool mic_on_ = false;

  // Configure |mic_badge_channel_| against the running Flutter engine.
  void SetupMicBadge();

  // Watched shares' pictures, drawn by the runner (stream_texture.h).
  std::unique_ptr<rift::StreamTextures> stream_textures_;

  // MethodChannel between Dart and the watch on Flutter's GPU: the runner
  // says it was lost, and Dart asks for Rift to be started again.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> gpu_channel_;
  std::unique_ptr<GpuWatch> gpu_watch_;
  // Said once: a lost device stays lost.
  bool gpu_lost_said_ = false;

  // Configure |gpu_channel_| and watch the adapter Flutter draws with.
  void SetupGpuWatch();
  // Tells Dart, once, that the GPU went, with |reason|.
  void SayGpuLost(HRESULT reason);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
