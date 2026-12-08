//! Games added to Steam by hand ("Add a Non-Steam Game"), common on Linux
//! and the Steam Deck for a game from another store run through Proton, or
//! an emulator. Steam keeps each one's name and program (read by
//! `steamlocate`); a program in that program's folder is that game, when
//! Steam started it: anything can be added, a browser as well as a game.

use std::path::PathBuf;

use super::installs::Install;

/// Every non-Steam game added to each Steam install here.
pub(super) fn installs(roots: &[PathBuf]) -> Vec<Install> {
    let mut installs = Vec::new();
    for root in roots {
        let Ok(steam) = steamlocate::SteamDir::from_dir(root) else {
            continue;
        };
        let Ok(shortcuts) = steam.shortcuts() else {
            continue;
        };
        for shortcut in shortcuts.flatten() {
            if let Some(install) = install(shortcut.app_id, &shortcut.app_name, &shortcut.executable) {
                installs.push(install);
            }
        }
    }
    installs
}

/// The game a shortcut names, unless what it runs is a launcher (Rift would
/// say you were playing Battle.net all evening), or something that runs
/// other programs (`flatpak run …`, a script), whose folder holds the whole
/// system's programs.
fn install(app_id: u32, name: &str, executable: &str) -> Option<Install> {
    const NOT_GAMES: [&str; 22] = [
        "battle.net.exe",
        "battle.net launcher.exe",
        "epicgameslauncher.exe",
        "eadesktop.exe",
        "origin.exe",
        "upc.exe",
        "ubisoftconnect.exe",
        "riotclientservices.exe",
        "galaxyclient.exe",
        "amazon games.exe",
        "playnite.desktopapp.exe",
        "playnite.fullscreenapp.exe",
        "heroic",
        "heroic.exe",
        "lutris",
        "flatpak",
        "env",
        "sh",
        "bash",
        "steam",
        "xdg-open",
        "gamemoderun",
    ];
    let program = executable.trim().trim_matches('"');
    let file = program.rsplit(['/', '\\']).next()?.to_lowercase();
    if NOT_GAMES.contains(&file.as_str()) || file.starts_with("python") || file.ends_with(".sh") {
        return None;
    }
    // Either separator, so the same rule reads a Windows path anywhere.
    let program = program.replace('\\', "/");
    let (folder, _) = program.rsplit_once('/')?;
    let system = folder.to_lowercase();
    if ["/usr/", "/bin", "/snap/", "c:/windows"]
        .iter()
        .any(|place| system.starts_with(place) || system == place.trim_end_matches('/'))
    {
        return None;
    }
    Install::new(folder, format!("steamshortcut:{app_id}"), name).map(Install::only_from_steam)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_game_added_to_steam_is_found_by_its_folder() {
        let found = install(
            3_000_000_001,
            "Overwatch",
            r#""C:\Program Files (x86)\Overwatch\_retail_\Overwatch.exe""#,
        )
        .unwrap();
        assert_eq!(found.key, "steamshortcut:3000000001");
        assert_eq!(found.folder, "c:/program files (x86)/overwatch/_retail_");
    }

    #[test]
    fn a_launcher_or_a_wrapper_is_not() {
        assert!(install(1, "Battle.net", r#""C:\Program Files (x86)\Battle.net\Battle.net.exe""#).is_none());
        assert!(install(2, "Heroic", "\"/usr/bin/flatpak\"").is_none());
        assert!(install(3, "Some Tool", "\"/usr/local/bin/tool\"").is_none());
        assert!(install(4, "A Script", "\"/home/u/run-game.sh\"").is_none());
    }
}
