//! DPDFNet where it is not built yet: the Mac, until its runtime (ONNX
//! Runtime's `osx-arm64` build) and the spectrum code come there. The mic
//! test (`mic_test::clean`) asks for a model and is told it will not load, so
//! it runs RNNoise instead, as the call does when DPDFNet will not load.

/// What libwebrtc hands over: 10 ms at 48 kHz, which is also the models' hop.
pub(crate) const FRAME: usize = 480;

pub(crate) struct Model;

impl Model {
    pub(crate) fn new() -> Result<Model, String> {
        Err("DPDFNet is not built for this computer".to_string())
    }

    pub(crate) fn reset(&mut self) {}

    /// Never reached: no model is ever made.
    pub(crate) fn process(&mut self, _frame: &mut [f32; FRAME]) -> bool {
        false
    }
}
