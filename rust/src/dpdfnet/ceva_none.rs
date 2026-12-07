//! Ceva's runtime where it cannot run: the Mac. Its matrix products are AVX2
//! assembly (`native/dpdfnet`), and Rift's Macs are Apple Silicon, so it is
//! never available there, and DPDFNet runs on ONNX Runtime ([`super::onnx`]),
//! which Dart downloads with its own copy of the models.

use std::path::PathBuf;

use super::{Size, SPECTRUM};

/// No model is ever loaded here, so there is none to hold.
pub(super) enum Net {}

impl Net {
    pub(super) fn load(_size: Size) -> Result<Net, String> {
        Err("Ceva's runtime is built for x86 only".to_string())
    }

    pub(super) fn run(&mut self, _spectrum: &mut [f32; SPECTRUM]) -> bool {
        match *self {}
    }

    pub(super) fn reset(&mut self) {
        match *self {}
    }
}

/// Never: ONNX Runtime runs the models here.
pub(crate) fn available() -> bool {
    false
}

/// Never asked for, as [`available`] is false; nothing to name.
pub(crate) fn set_weights(_large: PathBuf, _small: PathBuf) {}
