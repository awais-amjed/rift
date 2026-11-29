#include "single_instance.h"

#include <string>

#include "utils.h"

namespace {

// Named kernel objects for this profile, in the session's own namespace.
std::wstring ObjectName(const wchar_t* what) {
  std::wstring profile = RiftProfile();
  // A backslash would start a namespace of its own.
  for (auto& c : profile) {
    if (c == L'\\') c = L'_';
  }
  return L"Local\\com.codingfries.rift." + profile + L"." + what;
}

}  // namespace

SingleInstance::~SingleInstance() {
  // Waits for a callback in flight, so none runs after this.
  if (wait_) ::UnregisterWaitEx(wait_, INVALID_HANDLE_VALUE);
  if (launched_) ::CloseHandle(launched_);
  // |running_| and |quitting_| are left for Windows to close as the process
  // ends, after every library is unloaded: a launch waiting for this copy to
  // go (Quitting) goes on when the mutex is abandoned then. Released here, it
  // could start while this copy's graphics driver was still being unloaded;
  // one such start in six crashed inside NVIDIA's (Nov 29, Windows 11 VM).
  // Closed here, the names went with them, and a launch in that moment took
  // itself for the only copy.
}

bool SingleInstance::Acquire() {
  launched_ = ::CreateEventW(nullptr, FALSE, FALSE,
                             ObjectName(L"launched").c_str());
  // Owned by this thread when it is the first copy, so a launch during its
  // quit can wait for it to let go.
  running_ = ::CreateMutexW(nullptr, TRUE, ObjectName(L"running").c_str());
  const DWORD error = ::GetLastError();
  if (running_ == nullptr) {
    // A running copy started as administrator: its mutex is there, and this
    // copy may not open it. Anything else, and there is nothing to defer to.
    if (error != ERROR_ACCESS_DENIED) return true;
  } else if (error != ERROR_ALREADY_EXISTS) {
    owned_ = true;
    return true;
  } else if (LeavingCopyGone()) {
    owned_ = true;
    return true;
  }
  // This process was started by the user, so it may hand the foreground on.
  ::AllowSetForegroundWindow(ASFW_ANY);
  if (launched_) ::SetEvent(launched_);
  return false;
}

bool SingleInstance::LeavingCopyGone() {
  HANDLE quitting =
      ::OpenEventW(SYNCHRONIZE, FALSE, ObjectName(L"quitting").c_str());
  if (quitting == nullptr) return false;
  const bool leaving = ::WaitForSingleObject(quitting, 0) == WAIT_OBJECT_0;
  ::CloseHandle(quitting);
  if (!leaving) return false;
  // Its quit saves for up to three seconds, then closes the window and the
  // engine. Longer than this, and it is stuck: handed the launch, it may yet
  // show itself.
  const DWORD waited = ::WaitForSingleObject(running_, 10000);
  return waited == WAIT_OBJECT_0 || waited == WAIT_ABANDONED;
}

void SingleInstance::Quitting() {
  if (quitting_ != nullptr || !owned_) return;
  quitting_ = ::CreateEventW(nullptr, TRUE, TRUE,
                             ObjectName(L"quitting").c_str());
}

void SingleInstance::ListenForLaunches(HWND window) {
  if (launched_ == nullptr || wait_ != nullptr) return;
  ::RegisterWaitForSingleObject(&wait_, launched_, OnLaunch, window, INFINITE,
                                WT_EXECUTEDEFAULT);
}

void CALLBACK SingleInstance::OnLaunch(PVOID window, BOOLEAN /*timed_out*/) {
  ::PostMessage(static_cast<HWND>(window), kWmShowRunningCopy, 0, 0);
}
