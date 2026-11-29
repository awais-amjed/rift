#include "global_key_hook.h"

// ----------------------------------------------------------------------------
// Module-level statics used by the static hook callback
// ----------------------------------------------------------------------------

// Window that receives kWmPttKeyEvent messages. Written on the main thread by
// Start() and Stop() while the hook thread reads it.
static std::atomic<HWND> g_target_hwnd{nullptr};

// The installed hook handles.  Owned by the hook thread.
static HHOOK g_hook = nullptr;
static HHOOK g_mouse_hook = nullptr;

// What Dart wants installed (GlobalKeyHook::Want): bit 1 the keyboard hook,
// bit 2 the mouse hook. Written on the main thread, read on the hook thread.
static constexpr int kWantKeyboard = 1;
static constexpr int kWantMouse = 2;
static std::atomic<int> g_wanted{0};

// ----------------------------------------------------------------------------
// Held-key check
// ----------------------------------------------------------------------------
//
// The hook can miss a key-up. Windows does not run a low-level hook for input
// going to an elevated window — a game started as administrator, Task Manager
// — so a push-to-talk key let go there is never reported, and Dart goes on
// believing it is held: the mic stays open, and the next press changes
// nothing because the key is already "down". So while the hook believes any
// key is down, a timer on the hook thread asks Windows whether it still is,
// and reports the release itself when it is not.
//
// Windows' answer can be wrong the other way. Another program's hook that
// swallows the key — a macro tool, keyboard software, some games — runs after
// ours, and Windows then never records the key as down at all. Believing it
// reported a release every 100 ms of a hold, and each auto-repeat after it a
// new press: the push-to-talk tones played over and over, piling up louder
// (a tester's report, Oct 14; reproduced in the Windows VM with such a hook).
// A held key keeps sending auto-repeat downs, so a key still repeating is
// held whatever Windows says, and its release is believed only once the
// repeats stop.
//
// Mouse buttons do not repeat, so that cannot save them. A tester's Mouse 5,
// which an AutoHotkey script also used, played both tones on every press and
// went quiet a tenth of a second in (Oct 19; reproduced in the Windows VM
// with a hook eating Mouse 5). So for a button, Windows saying "up" is
// believed only once it has said "down" during this press. A button something
// else eats is never down to Windows at all, and its release comes from the
// hook. Keys are left to the repeat rule: held to Windows for less than the
// first check, as Win in a quick Win+L is before the lock hides every key-up,
// a key was otherwise kept down until it was pressed again, and no shortcut
// without it matched meanwhile.
//
// Windows repeats only the key pressed last, though. A swallowed push-to-talk
// key held while W is pressed to walk stops repeating, and the repeat rule let
// go of it about 150 ms later with the finger still on it: the mic shut every
// time someone talked while moving (review, Nov 29). So a key Windows has not
// seen down that another key went down after is held until the hook hears it
// let go. Only a release the check itself makes, which says key-ups are being
// lost (the lock, an elevated window), lets go of those keys too.

// When each key the hook reported down went down, 0 for keys that are up.
// Hook thread only: the procedures and the timer both run on it.
static ULONGLONG g_down_since[256] = {};
// The latest down the hook saw for each keyboard key, auto-repeats included,
// and the gap before it (0 until the second down). Mouse buttons stay 0.
static ULONGLONG g_last_down[256] = {};
static ULONGLONG g_repeat_gap[256] = {};
// Whether Windows has reported each key down since the hook saw it pressed.
static bool g_windows_saw_down[256] = {};
// Whether another keyboard key went down after each key's latest down, which
// moves auto-repeat off it. The keyboard key that went down last, 0 for none.
static bool g_superseded[256] = {};
static UINT g_last_key = 0;
static UINT_PTR g_held_check_timer = 0;

// When the hook last heard anything, as GetTickCount. Windows takes a
// low-level hook out without a word when it is slow to answer
// (LowLevelHooksTimeout), as it can be with a game holding every core, and
// push-to-talk was then dead until a keybind changed or Rift restarted. So
// while a hook is in, a timer compares this with the last input Windows saw,
// and puts the hooks in again when input has gone by without them.
static std::atomic<DWORD> g_last_heard{0};
static UINT_PTR g_rehook_timer = 0;
static constexpr UINT kRehookCheckMs = 5000;

// How often a held key is checked, and how long a fresh press is left alone
// first: the hook runs before Windows records the press, so asking at once
// could hear the key as still up.
static constexpr UINT kHeldCheckMs = 100;

static void PostKey(UINT vk, bool is_down, bool by_check = false) {
  const HWND target = g_target_hwnd.load();
  if (target == nullptr) return;
  // WPARAM carries the virtual-key code, LPARAM carries the direction, and
  // for a release whether the check below made it, which Rift's log names.
  PostMessage(target, kWmPttKeyEvent, static_cast<WPARAM>(vk),
              static_cast<LPARAM>(is_down ? 1 : by_check ? 2 : 0));
}

// How long after a keyboard key's latest down another one is still due: the
// typematic delay before the first repeat, then a few repeat gaps. Either way
// with room for a busy machine, and never more than the first wait.
static ULONGLONG RepeatDueWithin(UINT vk) {
  UINT delay = 1;  // Windows' default, 500 ms
  SystemParametersInfo(SPI_GETKEYBOARDDELAY, 0, &delay, 0);
  const ULONGLONG first = (delay + 1) * 250ULL + 150;
  const ULONGLONG gap = g_repeat_gap[vk];
  if (gap == 0) return first;
  return gap * 3 + 50 < first ? gap * 3 + 50 : first;
}

static bool IsMouseButton(UINT vk) {
  return vk == VK_MBUTTON || vk == VK_XBUTTON1 || vk == VK_XBUTTON2;
}

// The hook's record of |vk| goes back to "up".
static void Forget(UINT vk) {
  g_down_since[vk] = 0;
  g_last_down[vk] = 0;
  g_repeat_gap[vk] = 0;
  g_windows_saw_down[vk] = false;
  g_superseded[vk] = false;
  if (g_last_key == vk) g_last_key = 0;
}

static bool StillRepeating(UINT vk, ULONGLONG now) {
  const ULONGLONG last = g_last_down[vk];
  return last != 0 && now - last < RepeatDueWithin(vk);
}

static VOID CALLBACK CheckHeldKeys(HWND, UINT, UINT_PTR, DWORD) {
  const ULONGLONG now = GetTickCount64();
  bool any_held = false;
  bool released_by_check = false;
  for (UINT vk = 0; vk < 256; ++vk) {
    const ULONGLONG since = g_down_since[vk];
    if (since == 0) continue;
    if (now - since < kHeldCheckMs) {
      any_held = true;
      continue;
    }
    if (GetAsyncKeyState(vk) & 0x8000) {
      g_windows_saw_down[vk] = true;
      any_held = true;
      continue;
    }
    if ((IsMouseButton(vk) && !g_windows_saw_down[vk]) ||
        (g_superseded[vk] && !g_windows_saw_down[vk]) ||
        StillRepeating(vk, now)) {
      any_held = true;
      continue;
    }
    Forget(vk);
    PostKey(vk, false, true);
    released_by_check = true;
  }
  // Key-ups are going missing, so the keys only the hook's key-up could let
  // go of would never be let go of either.
  if (released_by_check) {
    for (UINT vk = 0; vk < 256; ++vk) {
      if (g_down_since[vk] == 0 || !g_superseded[vk] ||
          g_windows_saw_down[vk]) {
        continue;
      }
      Forget(vk);
      PostKey(vk, false, true);
    }
    any_held = false;
    for (UINT vk = 0; vk < 256; ++vk) {
      if (g_down_since[vk] != 0) any_held = true;
    }
  }
  if (!any_held && g_held_check_timer != 0) {
    KillTimer(nullptr, g_held_check_timer);
    g_held_check_timer = 0;
  }
}

// Posts a key or button event and keeps the held-key record in step with it.
// |from_keyboard| for a key, whose auto-repeat says it is still held.
static void ReportKey(UINT vk, bool is_down, bool from_keyboard) {
  // The main buttons are left out: Windows reports their logical state to the
  // hook but their physical one to GetAsyncKeyState, and the two differ on a
  // mouse set up for the left hand.
  if (vk >= 256 || vk == VK_LBUTTON || vk == VK_RBUTTON) {
    PostKey(vk, is_down);
    return;
  }
  if (!is_down) {
    PostKey(vk, false);
    Forget(vk);
    return;
  }
  // Only a new press goes to Dart. Every auto-repeat of whatever key is held
  // in any app was a message on Rift's main thread, about 30 a second through
  // a whole game, which Dart threw away. A release the check made clears
  // |g_down_since|, so the next repeat is a new press again.
  if (g_down_since[vk] == 0) PostKey(vk, true);
  const ULONGLONG now = GetTickCount64();
  if (from_keyboard) {
    if (g_last_down[vk] != 0) g_repeat_gap[vk] = now - g_last_down[vk];
    g_last_down[vk] = now;
    if (g_last_key != vk && g_last_key != 0 && g_down_since[g_last_key] != 0) {
      g_superseded[g_last_key] = true;
    }
    g_last_key = vk;
    g_superseded[vk] = false;
  }
  // Auto-repeat sends more downs; the press is when it first went down.
  if (g_down_since[vk] == 0) g_down_since[vk] = now;
  if (g_held_check_timer == 0) {
    g_held_check_timer = SetTimer(nullptr, 0, kHeldCheckMs, CheckHeldKeys);
  }
}

// Lets go of everything the hook believes is down from the keyboard
// (|keyboard|) or the mouse, before that hook comes out: its key-ups would
// never be heard, and Dart would go on holding the keys.
static void ReleaseHeld(bool keyboard) {
  for (UINT vk = 0; vk < 256; ++vk) {
    if (g_down_since[vk] == 0 || IsMouseButton(vk) == keyboard) continue;
    Forget(vk);
    PostKey(vk, false, true);
  }
}

// Puts a hook in again: the new one first, so no event falls between the two.
// One heard twice meanwhile does nothing, since only a new press is posted.
static void Rehook(HHOOK& hook, int id, HOOKPROC proc) {
  if (hook == nullptr) return;
  HHOOK fresh = SetWindowsHookEx(id, proc, nullptr, 0);
  if (fresh == nullptr) return;
  UnhookWindowsHookEx(hook);
  hook = fresh;
}

// Starts or stops the timer that checks the hooks are still in, |check|.
static void WatchHooks(TIMERPROC check) {
  const bool any = g_hook != nullptr || g_mouse_hook != nullptr;
  if (any && g_rehook_timer == 0) {
    g_last_heard.store(::GetTickCount());
    g_rehook_timer = SetTimer(nullptr, 0, kRehookCheckMs, check);
  } else if (!any && g_rehook_timer != 0) {
    KillTimer(nullptr, g_rehook_timer);
    g_rehook_timer = 0;
  }
}

// ----------------------------------------------------------------------------
// GlobalKeyHook implementation
// ----------------------------------------------------------------------------

GlobalKeyHook& GlobalKeyHook::Instance() {
  static GlobalKeyHook instance;
  return instance;
}

// Input Windows saw that no hook heard, a second or more after the hooks last
// heard anything. With only the keyboard's in, a mouse move counts too and
// puts it in again for nothing, at most once a check: two calls.
VOID CALLBACK GlobalKeyHook::CheckHooksAlive(HWND, UINT, UINT_PTR, DWORD) {
  LASTINPUTINFO input = {};
  input.cbSize = sizeof(input);
  if (!GetLastInputInfo(&input)) return;
  const DWORD heard = g_last_heard.load(std::memory_order_relaxed);
  if (static_cast<LONG>(input.dwTime - heard) < 1000) return;
  Rehook(g_hook, WH_KEYBOARD_LL, LowLevelKeyboardProc);
  Rehook(g_mouse_hook, WH_MOUSE_LL, LowLevelMouseProc);
  g_last_heard.store(::GetTickCount(), std::memory_order_relaxed);
}

LRESULT CALLBACK GlobalKeyHook::LowLevelKeyboardProc(int nCode, WPARAM wParam,
                                                      LPARAM lParam) {
  g_last_heard.store(::GetTickCount(), std::memory_order_relaxed);
  if (nCode >= 0 && g_target_hwnd != nullptr) {
    const auto* kbd = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lParam);
    const bool is_down =
        (wParam == WM_KEYDOWN || wParam == WM_SYSKEYDOWN);
    const bool is_up =
        (wParam == WM_KEYUP || wParam == WM_SYSKEYUP);

    if (is_down || is_up) {
      ReportKey(static_cast<UINT>(kbd->vkCode), is_down, true);
    }
  }
  return CallNextHookEx(nullptr, nCode, wParam, lParam);
}

LRESULT CALLBACK GlobalKeyHook::LowLevelMouseProc(int nCode, WPARAM wParam,
                                                   LPARAM lParam) {
  g_last_heard.store(::GetTickCount(), std::memory_order_relaxed);
  if (nCode >= 0 && g_target_hwnd != nullptr) {
    // Every pointer move passes through here too, so anything that is not a
    // button goes straight on.
    UINT vk = 0;
    bool is_down = false;
    switch (wParam) {
      case WM_LBUTTONDOWN: is_down = true; [[fallthrough]];
      case WM_LBUTTONUP: vk = VK_LBUTTON; break;
      case WM_RBUTTONDOWN: is_down = true; [[fallthrough]];
      case WM_RBUTTONUP: vk = VK_RBUTTON; break;
      case WM_MBUTTONDOWN: is_down = true; [[fallthrough]];
      case WM_MBUTTONUP: vk = VK_MBUTTON; break;
      case WM_XBUTTONDOWN: is_down = true; [[fallthrough]];
      case WM_XBUTTONUP: {
        const auto* mouse = reinterpret_cast<const MSLLHOOKSTRUCT*>(lParam);
        vk = HIWORD(mouse->mouseData) == XBUTTON1 ? VK_XBUTTON1 : VK_XBUTTON2;
        break;
      }
    }
    if (vk != 0) {
      // The same message as a key: a button's VK_*BUTTON code is one more
      // virtual-key code, and Dart compares codes without caring which.
      ReportKey(vk, is_down, false);
    }
  }
  return CallNextHookEx(nullptr, nCode, wParam, lParam);
}

void GlobalKeyHook::Start(HWND hwnd) {
  if (running_.exchange(true)) {
    return;  // Already running
  }

  g_target_hwnd = hwnd;

  // Use a Win32 auto-reset event so the calling thread can wait until the hook
  // thread has recorded its own thread-id (needed later for WM_QUIT).
  HANDLE ready_event = CreateEvent(nullptr, FALSE, FALSE, nullptr);

  hook_thread_ = std::thread([this, ready_event]() {
    hook_thread_id_ = GetCurrentThreadId();
    // Windows waits for this thread on every key, and with push-to-talk on a
    // mouse button on every pointer move, in every app: a game holding every
    // core made each wait input delay, and a long one gets the hook taken out.
    // Its work is microseconds.
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    // The thread's message queue, before Start() returns: a Stop() straight
    // after posts WM_QUIT, which a thread with no queue yet loses, and the
    // join then waits for ever.
    MSG queue;
    PeekMessage(&queue, nullptr, WM_USER, WM_USER, PM_NOREMOVE);
    SetEvent(ready_event);

    // Installs and removes the hooks to match what Dart wants. On this
    // thread, which is the one Windows calls them on.
    const auto apply_wanted = []() {
      const int wanted = g_wanted.load();
      const bool keyboard = (wanted & kWantKeyboard) != 0;
      const bool mouse = (wanted & kWantMouse) != 0;
      if (keyboard && !g_hook) {
        g_hook =
            SetWindowsHookEx(WH_KEYBOARD_LL, LowLevelKeyboardProc, nullptr, 0);
      } else if (!keyboard && g_hook) {
        ReleaseHeld(true);
        UnhookWindowsHookEx(g_hook);
        g_hook = nullptr;
      }
      // Push-to-talk on a mouse's side buttons. Windows calls this for every
      // move as well, on this thread, so the procedure has to stay trivial.
      if (mouse && !g_mouse_hook) {
        g_mouse_hook =
            SetWindowsHookEx(WH_MOUSE_LL, LowLevelMouseProc, nullptr, 0);
      } else if (!mouse && g_mouse_hook) {
        ReleaseHeld(false);
        UnhookWindowsHookEx(g_mouse_hook);
        g_mouse_hook = nullptr;
      }
      WatchHooks(CheckHooksAlive);
    };
    apply_wanted();
    MSG msg;
    while (GetMessage(&msg, nullptr, 0, 0)) {
      // A thread message: no window to dispatch it to.
      if (msg.hwnd == nullptr && msg.message == kWmHookWant) {
        apply_wanted();
        continue;
      }
      TranslateMessage(&msg);
      DispatchMessage(&msg);
    }
    if (g_hook) UnhookWindowsHookEx(g_hook);
    if (g_mouse_hook) UnhookWindowsHookEx(g_mouse_hook);
    g_hook = nullptr;
    g_mouse_hook = nullptr;
    if (g_held_check_timer != 0) KillTimer(nullptr, g_held_check_timer);
    g_held_check_timer = 0;
    if (g_rehook_timer != 0) KillTimer(nullptr, g_rehook_timer);
    g_rehook_timer = 0;
    for (auto& since : g_down_since) since = 0;
    for (auto& last : g_last_down) last = 0;
    for (auto& gap : g_repeat_gap) gap = 0;
    for (auto& saw : g_windows_saw_down) saw = false;
    for (auto& superseded : g_superseded) superseded = false;
    g_last_key = 0;
  });

  // Wait until the hook thread has stored its ID.
  WaitForSingleObject(ready_event, INFINITE);
  CloseHandle(ready_event);
}

void GlobalKeyHook::Want(bool keyboard, bool mouse) {
  g_wanted = (keyboard ? kWantKeyboard : 0) | (mouse ? kWantMouse : 0);
  // Not running yet: the thread reads it when it starts.
  if (running_.load() && hook_thread_id_ != 0) {
    PostThreadMessage(hook_thread_id_, kWmHookWant, 0, 0);
  }
}

void GlobalKeyHook::Stop() {
  if (!running_.exchange(false)) {
    return;  // Not running
  }

  g_target_hwnd = nullptr;

  if (hook_thread_id_ != 0) {
    PostThreadMessage(hook_thread_id_, WM_QUIT, 0, 0);
    hook_thread_id_ = 0;
  }

  if (hook_thread_.joinable()) {
    hook_thread_.join();
  }
}

