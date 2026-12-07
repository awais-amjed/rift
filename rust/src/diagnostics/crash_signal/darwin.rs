//! macOS: what the crash handler asks of the thread and the context the
//! kernel saved. Apple Silicon only, as the Mac app is.
use std::ffi::c_void;

/// The system's id for the crashing thread, as Apple's crash report and
/// Activity Monitor's sample name it.
pub(super) fn thread_id() -> u64 {
    let mut id = 0u64;
    // SAFETY: asks about this thread, into a local.
    unsafe { libc::pthread_threadid_np(libc::pthread_self(), &mut id) };
    id
}

/// The thread's name into `name`, false when it has none to give.
pub(super) fn thread_name(name: &mut [u8; 64]) -> bool {
    // SAFETY: writes at most `name.len()` bytes, NUL included.
    unsafe {
        libc::pthread_getname_np(
            libc::pthread_self(),
            name.as_mut_ptr().cast(),
            name.len(),
        ) == 0
            && name[0] != 0
    }
}

/// The start of `ucontext_t` from `<sys/_types/_ucontext.h>`, which the
/// `libc` crate does not define for Apple's systems: only the pointer to the
/// saved registers is read. Offsets checked against the macOS SDK with clang
/// (Dec 1 2026): `uc_mcontext` at 48, and the program counter at 272 in what
/// it points to (`__ss.__pc`, after the 16-byte exception state and 32
/// registers).
#[repr(C)]
struct UContext {
    uc_onstack: i32,
    uc_sigmask: u32,
    uc_stack: [usize; 3],
    uc_link: *mut c_void,
    uc_mcsize: usize,
    uc_mcontext: *const u8,
}

const _: () = assert!(std::mem::offset_of!(UContext, uc_mcontext) == 48);

const PC_IN_MCONTEXT: usize = 272;

/// The faulting instruction, from the context the kernel saved.
///
/// # Safety
/// `context` is null or the handler's third argument.
pub(super) unsafe fn program_counter(context: *mut c_void) -> usize {
    if context.is_null() {
        return 0;
    }
    let mcontext = (*context.cast::<UContext>()).uc_mcontext;
    if mcontext.is_null() {
        return 0;
    }
    #[cfg(target_arch = "aarch64")]
    return mcontext.add(PC_IN_MCONTEXT).cast::<u64>().read_unaligned() as usize;
    #[cfg(not(target_arch = "aarch64"))]
    {
        let _ = PC_IN_MCONTEXT;
        0
    }
}

/// Whether the signal must be raised again once the default action is back.
/// Always here: XNU fills a SIGSEGV's, SIGBUS's, SIGILL's and SIGFPE's code
/// from the thread's last fault however the signal came, so a `kill -SEGV`
/// read as a fault, was never sent again, and the app ran on after writing
/// its crash (Dec 1 2026). Raised inside the handler, the signal waits until
/// the handler returns, so a fault still ends the process at the faulting
/// instruction.
///
/// # Safety
/// `info` is the handler's second argument, not null.
pub(super) unsafe fn raise_again(_info: *const libc::siginfo_t) -> bool {
    true
}
