//! The Rust library's noise model for the microphone filter: DPDFNet
//! (`src/dpdfnet`).

/// Where the runner's filter calls a model: the addresses of the frame
/// function and the reset function, for Dart to pass on.
pub struct NoiseModelEntry {
    pub process: usize,
    pub reset: usize,
}

/// What runs DPDFNet here, which says what to download before
/// [`load_dpdfnet`].
pub enum DpdfnetRuntime {
    /// Not on this platform: DPDFNet runs only on Windows, Linux and the Mac.
    None,
    /// Ceva's own runtime, in the app: it needs the models' weights
    /// ([`set_dpdfnet_weights`]).
    Ceva,
    /// ONNX Runtime, where Ceva's cannot run (a CPU without AVX2 and FMA, a
    /// build without its library, or the Mac): it needs the runtime and the
    /// models as ONNX files ([`set_dpdfnet_onnx`]).
    Onnx,
}

/// On a blocking thread: the first ask opens Ceva's library.
pub async fn dpdfnet_runtime() -> DpdfnetRuntime {
    #[cfg(desktop)]
    {
        match tokio::task::spawn_blocking(crate::dpdfnet::on_ceva).await {
            Ok(true) => DpdfnetRuntime::Ceva,
            _ => DpdfnetRuntime::Onnx,
        }
    }
    #[cfg(not(desktop))]
    {
        DpdfnetRuntime::None
    }
}

/// Names the downloaded weights of DPDFNet-8 (`large`) and DPDFNet-2
/// (`small`), each a `weights.f32` whose hash Dart checked, for every model
/// loaded after: the call's and the mic test's.
#[flutter_rust_bridge::frb(sync)]
pub fn set_dpdfnet_weights(large: String, small: String) {
    #[cfg(desktop)]
    crate::dpdfnet::set_weights(large.into(), small.into());
    #[cfg(not(desktop))]
    let _ = (large, small);
}

/// Names the downloaded ONNX files of DPDFNet-8 (`large`) and DPDFNet-2
/// (`small`) and ONNX Runtime's library (`runtime`), each checked by Dart
/// against its hash, for every model loaded after.
#[flutter_rust_bridge::frb(sync)]
pub fn set_dpdfnet_onnx(large: String, small: String, runtime: String) {
    #[cfg(desktop)]
    crate::dpdfnet::set_onnx(large.into(), small.into(), runtime.into());
    #[cfg(not(desktop))]
    let _ = (large, small, runtime);
}

/// Loads DPDFNet's models, if they are not loaded already, and says where to
/// call them. On a blocking thread, since loading takes about a tenth of a
/// second. Off Windows, Linux and the Mac there is no model, and this says
/// so.
pub async fn load_dpdfnet() -> Result<NoiseModelEntry, String> {
    #[cfg(desktop)]
    {
        tokio::task::spawn_blocking(crate::dpdfnet::load)
            .await
            .map_err(|e| e.to_string())??;
        let (process, reset) = crate::dpdfnet::entry_points();
        Ok(NoiseModelEntry { process, reset })
    }
    #[cfg(not(desktop))]
    {
        Err("DPDFNet runs only on Windows, Linux and the Mac".to_string())
    }
}

/// Whether DPDFNet went over to its small model since the last call, because
/// this computer was too slow for the large one; Dart writes it to the log
/// after a call. Starts the count again.
#[flutter_rust_bridge::frb(sync)]
pub fn take_dpdfnet_fell_back() -> bool {
    #[cfg(desktop)]
    {
        crate::dpdfnet::take_fell_back()
    }
    #[cfg(not(desktop))]
    {
        false
    }
}

/// Whether the call's DPDFNet is on its small model because this computer was
/// too slow for the large one. Read when a game closes, to give the large one
/// another go if the game was why.
#[flutter_rust_bridge::frb(sync)]
pub fn dpdfnet_stepped_down() -> bool {
    #[cfg(desktop)]
    {
        crate::dpdfnet::stepped_down()
    }
    #[cfg(not(desktop))]
    {
        false
    }
}

/// How many frames DPDFNet sent unfiltered since the last call, because it
/// failed on them; Dart writes it to the log after a call. Starts the count
/// again.
#[flutter_rust_bridge::frb(sync)]
pub fn take_dpdfnet_unfiltered() -> u32 {
    #[cfg(desktop)]
    {
        crate::dpdfnet::take_unfiltered()
    }
    #[cfg(not(desktop))]
    {
        0
    }
}

/// Gives DPDFNet-8 another go in the next call, on a computer that was too
/// slow for it in this one.
#[flutter_rust_bridge::frb(sync)]
pub fn retry_large_dpdfnet() {
    #[cfg(desktop)]
    crate::dpdfnet::retry_large();
}

/// Runs DPDFNet-2 alone when `small`, as chosen in settings, in calls and the
/// mic test; otherwise DPDFNet-8, until this computer proves too slow for it.
#[flutter_rust_bridge::frb(sync)]
pub fn set_dpdfnet_small(small: bool) {
    #[cfg(desktop)]
    crate::dpdfnet::choose_small(small);
    #[cfg(not(desktop))]
    let _ = small;
}
