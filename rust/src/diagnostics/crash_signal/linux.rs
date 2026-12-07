//! Linux and Android: what the crash handler asks of the thread and the
//! context the kernel saved.
use std::ffi::c_void;

/// The kernel's id for the crashing thread, as `top -H` and the log's other
/// lines name it.
pub(super) fn thread_id() -> u64 {
    // SAFETY: gettid takes nothing and cannot fail.
    unsafe { libc::syscall(libc::SYS_gettid) as u64 }
}

/// The thread's name into `name`, false when it has none to give.
pub(super) fn thread_name(name: &mut [u8; 64]) -> bool {
    // SAFETY: PR_GET_NAME writes at most 16 bytes, NUL included.
    unsafe { libc::prctl(libc::PR_GET_NAME, name.as_mut_ptr()) == 0 }
}

/// The faulting instruction, from the context the kernel saved.
///
/// # Safety
/// `context` is null or the handler's third argument.
pub(super) unsafe fn program_counter(context: *mut c_void) -> usize {
    if context.is_null() {
        return 0;
    }
    let context = &*context.cast::<libc::ucontext_t>();
    #[cfg(target_arch = "x86_64")]
    return context.uc_mcontext.gregs[libc::REG_RIP as usize] as usize;
    #[cfg(target_arch = "x86")]
    return context.uc_mcontext.gregs[libc::REG_EIP as usize] as usize;
    #[cfg(target_arch = "aarch64")]
    return context.uc_mcontext.pc as usize;
    #[cfg(target_arch = "arm")]
    return context.uc_mcontext.arm_pc as usize;
    #[cfg(not(any(
        target_arch = "x86_64",
        target_arch = "x86",
        target_arch = "aarch64",
        target_arch = "arm"
    )))]
    {
        let _ = context;
        0
    }
}

/// Whether the signal must be raised again once the default action is back:
/// one a process sent (kill, abort) does not come again by itself, while a
/// fault does, as the handler returns to the faulting instruction.
///
/// # Safety
/// `info` is the handler's second argument, not null.
pub(super) unsafe fn raise_again(info: *const libc::siginfo_t) -> bool {
    (*info).si_code <= 0
}
