import 'package:flutter/scheduler.dart';
import 'package:toastification/toastification.dart';

/// Closes [item], whether or not it is on screen yet.
///
/// toastification puts a toast on its list only after the next frame, but
/// starts its timer at once, and dismissing a toast not on the list does
/// nothing. So a toast asked for while Rift drew no frames — in the
/// background on Windows — ran out before it was shown, then went up when
/// Rift was next drawn and stayed until closed by hand (Nov 29: "Clipping"
/// and "Clipped" left in a friend's stream). One closed before it is shown
/// is now taken off as it lands, without its exit animation, so it is never
/// seen: coming back to Rift does not bring a pile of old toasts with it.
void dismissToast(ToastificationItem item) {
  if (toastification.findToastificationItem(item.id) != null) {
    toastification.dismiss(item);
    return;
  }
  // Runs after toastification's own callback that lists it, registered when
  // the toast was asked for. Does nothing for one already gone.
  SchedulerBinding.instance.addPostFrameCallback(
    (_) => toastification.dismiss(item, showRemoveAnimation: false),
  );
}
