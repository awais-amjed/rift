//! A Windows program run by Wine (Proton, Lutris, Heroic; CrossOver on the
//! Mac): its process is Wine's loader, and the program it runs is in its
//! command line.

/// Whether the executable is Wine's: its loader, which every Windows program
/// under Wine runs as.
pub(super) fn is_wine(exe: &str) -> bool {
    let file = exe.rsplit('/').next().unwrap_or(exe);
    file.starts_with("wine") && (file.contains("preloader") || file == "wine" || file == "wine64")
}

/// A Windows program's path as Linux sees it: `Z:` is the root of the Linux
/// filesystem under Wine. On any other drive the path stays Windows', which
/// still names the program's file.
pub(super) fn windows_program(program: &str) -> Option<String> {
    let lower = program.to_ascii_lowercase();
    if !lower.ends_with(".exe") {
        return None;
    }
    match program.strip_prefix("Z:").or_else(|| program.strip_prefix("z:")) {
        Some(rest) => Some(rest.replace('\\', "/")),
        None => Some(program.to_string()),
    }
}

/// The Windows program in a Wine process's command line: Wine puts it first,
/// unless the loader was started by hand (`wine64 Game.exe`), when it follows.
pub(super) fn program_arg(cmd: &[String]) -> Option<&str> {
    cmd.iter()
        .take(3)
        .map(String::as_str)
        .find(|arg| arg.to_ascii_lowercase().ends_with(".exe"))
}

/// Where Wine mapped a Windows program from, as Linux sees it: a program on
/// `C:` (or any drive but `Z:`) lives inside a prefix the path does not name,
/// but its file is in the process's memory map under its real path. The
/// mapping must end with the program's own folder and file name, any case.
// Read on Linux alone, where `/proc` has the map; tested everywhere.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
pub(super) fn linux_path_in_maps(maps: &str, windows: &str) -> Option<String> {
    let parts: Vec<String> = windows
        .split(['\\', '/'])
        .filter(|part| !part.is_empty() && !part.ends_with(':'))
        .map(str::to_lowercase)
        .collect();
    let tail = &parts[parts.len().saturating_sub(2)..];
    if tail.is_empty() {
        return None;
    }
    maps.lines().find_map(|line| {
        // address perms offset dev inode path; the path may hold spaces.
        let path = line.splitn(6, char::is_whitespace).nth(5)?.trim_start();
        if !path.starts_with('/') {
            return None;
        }
        let lower: Vec<String> = path.split('/').map(str::to_lowercase).collect();
        lower.ends_with(tail).then(|| path.to_string())
    })
}

/// [linux_path_in_maps] for process `pid`.
#[cfg(target_os = "linux")]
pub(super) fn linux_path(pid: u32, windows: &str) -> Option<String> {
    let maps = std::fs::read_to_string(format!("/proc/{pid}/maps")).ok()?;
    linux_path_in_maps(&maps, windows)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wine_runs_as_its_preloader() {
        assert!(is_wine("/home/u/.local/share/Steam/steamapps/common/Proton 9.0/files/bin/wine64-preloader"));
        assert!(is_wine("/usr/bin/wine-preloader"));
        assert!(!is_wine("/usr/bin/wineserver"));
        assert!(!is_wine("/usr/bin/firefox"));
    }

    #[test]
    fn a_program_on_z_is_on_linux() {
        assert_eq!(
            windows_program(r"Z:\home\u\.local\share\Steam\steamapps\common\Game\Game.exe").as_deref(),
            Some("/home/u/.local/share/Steam/steamapps/common/Game/Game.exe")
        );
    }

    #[test]
    fn a_program_on_c_keeps_its_windows_path() {
        assert_eq!(
            windows_program(r"C:\Riot Games\League of Legends\League of Legends.exe").as_deref(),
            Some(r"C:\Riot Games\League of Legends\League of Legends.exe")
        );
    }

    #[test]
    fn the_program_is_the_first_exe_in_the_command_line() {
        let cmd = |args: &[&str]| args.iter().map(|a| a.to_string()).collect::<Vec<_>>();
        assert_eq!(program_arg(&cmd(&[r"C:\Games\Game.exe", "-dx12"])), Some(r"C:\Games\Game.exe"));
        assert_eq!(
            program_arg(&cmd(&["/usr/bin/wine64", r"C:\Games\Game.exe"])),
            Some(r"C:\Games\Game.exe")
        );
        assert_eq!(program_arg(&cmd(&["/usr/bin/wine64", "--version"])), None);
    }

    #[test]
    fn a_program_on_another_drive_is_found_where_wine_mapped_it() {
        let maps = "\
55d0 r--p 00000000 103:02 11 /usr/lib/wine/x86_64-unix/ntdll.so
1400 r--p 00000000 103:02 12 /home/u/Games/lol/drive_c/Riot Games/League of Legends/League of Legends.exe
1401 r-xp 00001000 103:02 12 /home/u/Games/lol/drive_c/Riot Games/League of Legends/League of Legends.exe
7f00 r--p 00000000 00:00 0 [heap]
";
        assert_eq!(
            linux_path_in_maps(maps, r"C:\Riot Games\League of Legends\League of Legends.exe").as_deref(),
            Some("/home/u/Games/lol/drive_c/Riot Games/League of Legends/League of Legends.exe")
        );
        // Another program of the same file name, in another folder, is not it.
        assert_eq!(linux_path_in_maps(maps, r"D:\Other\League of Legends.exe"), None);
    }

    #[test]
    fn a_command_that_is_no_program_is_skipped() {
        assert_eq!(windows_program("winedevice"), None);
    }
}
