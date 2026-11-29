#ifndef RUNNER_GLOBAL_KEY_HOOK_H_
#define RUNNER_GLOBAL_KEY_HOOK_H_

#include <windows.h>

#include <atomic>
#include <thread>

// Application-defined window message sent by the low-level hook thread to the
// Flutter window on every key or mouse button down/up event.
//   WPARAM = Win32 virtual-key code (DWORD); VK_LBUTTON..VK_XBUTTON2 for a
//            mouse button
//   LPARAM = 1 for key-down, 0 for key-up, 2 for a key-up the held-key check
//            decided on (global_key_hook.cpp) rather than one the hook saw
static constexpr UINT kWmPttKeyEvent = WM_APP + 100;

// Posted to the hook thread when Dart changes which hooks it wants.
static constexpr UINT kWmHookWant = WM_APP + 104;

// Singleton that installs WH_KEYBOARD_LL and WH_MOUSE_LL hooks on a dedicated
// thread so that key and mouse button events are received even when the
// application is not in the foreground.
// The hook thread posts kWmPttKeyEvent messages to |target_hwnd| for every
// key-down and key-up event; the main Flutter window processes those messages
// and forwards them to Dart through an EventChannel.
class GlobalKeyHook {
 public:
  static GlobalKeyHook& Instance();

  // Start the hook thread, which posts messages to |hwnd| once Want() asks
  // for a hook. Safe to call multiple times; a second call is a no-op.
  void Start(HWND hwnd);

  // Uninstall the hook and join the hook thread.
  // Safe to call even if Start() was never called.
  void Stop();

  bool IsRunning() const { return running_.load(); }

  // Which hooks to keep installed: the keyboard's while a key is bound, the
  // mouse's only while push-to-talk is on a mouse button. Windows calls a
  // mouse hook for every move in every app, a game's too, and waits for it
  // each time, so it is not left in for nothing. Either may be called first.
  void Want(bool keyboard, bool mouse);

 private:
  GlobalKeyHook() = default;
  ~GlobalKeyHook() { Stop(); }
  GlobalKeyHook(const GlobalKeyHook&) = delete;
  GlobalKeyHook& operator=(const GlobalKeyHook&) = delete;

  static LRESULT CALLBACK LowLevelKeyboardProc(int nCode, WPARAM wParam,
                                                LPARAM lParam);
  static LRESULT CALLBACK LowLevelMouseProc(int nCode, WPARAM wParam,
                                             LPARAM lParam);
  // The hook thread's timer that puts back a hook Windows took out.
  static VOID CALLBACK CheckHooksAlive(HWND, UINT, UINT_PTR, DWORD);

  std::thread hook_thread_;
  DWORD hook_thread_id_ = 0;
  std::atomic<bool> running_{false};
};

#endif  // RUNNER_GLOBAL_KEY_HOOK_H_

