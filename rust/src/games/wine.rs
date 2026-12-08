//! A Windows program run by Wine (Proton, Lutris, Heroic; CrossOver on the
//! Mac): its process is Wine's loader, and the program it runs comes first in
//! its command line.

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
    fn a_command_that_is_no_program_is_skipped() {
        assert_eq!(windows_program("winedevice"), None);
    }
}
