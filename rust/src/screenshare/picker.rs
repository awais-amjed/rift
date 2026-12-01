//! What a desktop's own share picker answered, and what a capture that ended
//! before its first picture says because of it.
//!
//! A Mac picks what to share in Apple's picker, which libwebrtc's
//! ScreenCaptureKit capturer puts up as it starts (`picker_mac`). Whatever
//! went wrong there, libwebrtc says only that the capture failed for good: a
//! person closing the picker, a picker that could not open and a stream
//! macOS would not start all look the same to Rift. So the picker's answer is
//! heard beside it, and decides the words.

/// A picker closed without a choice: the person chose nothing and knows it,
/// so Dart says nothing (`ScreenshareCubit.pickerClosed`, which matches these
/// words). The Wayland portal's (`capture_pw`) and Apple's say the same.
pub(crate) const PICKER_CLOSED: &str = "The desktop's picker was closed without a choice";

/// The first answer a picker gave a new capture.
#[derive(Clone, Debug, PartialEq)]
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub(crate) enum PickerAnswer {
    /// Something was picked, so the first picture is due.
    Picked,
    /// Closed without a choice.
    Cancelled,
    /// The picker could not open, in macOS's words.
    Failed(String),
}

/// Keeps a capture's first answer: Apple's picker is one for the whole app,
/// and a share's own picker can be asked again later from the menu bar,
/// where libwebrtc answers it for the running stream. Whether `answer` was
/// the first.
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub(crate) fn note(first: &mut Option<PickerAnswer>, answer: PickerAnswer) -> bool {
    if first.is_some() {
        return false;
    }
    *first = Some(answer);
    true
}

/// Why a capture on Apple's picker ended before its first picture, from what
/// the picker answered, if anything.
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub(crate) fn why_no_picture(answer: Option<&PickerAnswer>) -> String {
    match answer {
        Some(PickerAnswer::Cancelled) => PICKER_CLOSED.to_string(),
        Some(PickerAnswer::Failed(why)) => format!("Apple's share picker could not open ({why})"),
        // ScreenCaptureKit refused the stream for what was picked.
        Some(PickerAnswer::Picked) => "macOS would not capture what was picked".to_string(),
        // libwebrtc never put the picker up: its count of open pickers was
        // full, or the picker said nothing before the capture gave up.
        None => "Apple's share picker did not open".to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_picker_closed_without_a_choice_is_no_failure() {
        // Dart matches the words exactly, for the portal and Apple's alike.
        assert_eq!(
            why_no_picture(Some(&PickerAnswer::Cancelled)),
            "The desktop's picker was closed without a choice"
        );
    }

    #[test]
    fn a_picker_that_could_not_open_says_why() {
        let why = why_no_picture(Some(&PickerAnswer::Failed("busy".to_string())));
        assert!(why.contains("could not open"), "{why}");
        assert!(why.contains("busy"), "{why}");
        assert_ne!(why, PICKER_CLOSED);
    }

    #[test]
    fn a_pick_macos_would_not_capture_is_a_failure() {
        let why = why_no_picture(Some(&PickerAnswer::Picked));
        assert_ne!(why, PICKER_CLOSED);
        assert!(why.contains("picked"), "{why}");
    }

    #[test]
    fn no_answer_is_a_picker_that_never_opened() {
        let why = why_no_picture(None);
        assert_ne!(why, PICKER_CLOSED);
        assert!(why.contains("did not open"), "{why}");
    }

    #[test]
    fn only_the_first_answer_counts() {
        let mut first = None;
        assert!(note(&mut first, PickerAnswer::Picked));
        // The menu bar's picker, for the stream now running, closed.
        assert!(!note(&mut first, PickerAnswer::Cancelled));
        assert_eq!(first, Some(PickerAnswer::Picked));
    }
}
