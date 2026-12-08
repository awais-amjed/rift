//! Games from GOG, Battle.net, Ubisoft Connect, the EA app, Riot, Rockstar
//! and Amazon on Windows: each installs its games as programs Windows can
//! remove, so each game has an entry in Windows' list of installed programs
//! with its name and folder, and something in the entry says which launcher
//! put it there. The rules are Playnite's (MIT, JosefNemec/PlayniteExtensions,
//! `GogLibrary`, `BattleNetLibrary`, `UplayLibrary`,
//! `RockstarGamesLibrary`); EA's, Riot's and Amazon's follow the same pattern,
//! and are not yet checked against a real install (Playnite reads Amazon's
//! own database instead, which would need SQLite).

// What reads the records runs on Windows alone; the rest is tested everywhere.
#![cfg_attr(not(target_os = "windows"), allow(dead_code))]

use super::installs::Install;

/// An entry of Windows' list of installed programs, as far as it matters.
#[derive(Default)]
pub(super) struct Entry {
    /// The entry's own key name (`1207664663_is1`, `Uplay Install 4923`).
    pub key: String,
    pub display_name: String,
    pub publisher: String,
    pub uninstall: String,
    pub install_location: String,
}

/// The game `entry` is, if a game launcher made it. `ubisoft_dir` is the
/// folder Ubisoft Connect records for one of its games, where the entry
/// itself gives none.
pub(super) fn install(entry: &Entry, ubisoft_dir: impl Fn(&str) -> Option<String>) -> Option<Install> {
    let uninstall = entry.uninstall.to_lowercase();
    let key = if let Some(id) = gog_id(entry) {
        format!("gog:{id}")
    } else if let Some(uid) = argument(&uninstall, "--uid=").filter(|_| uninstall.contains("battle.net")) {
        let name = entry.display_name.trim();
        // The launcher itself, and test realms of a game.
        if uid.starts_with("battle.net") || name.ends_with("Test") || name.ends_with("Beta") {
            return None;
        }
        format!("battlenet:{uid}")
    } else if let Some(id) = entry.key.strip_prefix("Uplay Install ") {
        let folder = match entry.install_location.trim() {
            "" => ubisoft_dir(id)?,
            folder => folder.to_string(),
        };
        return Install::new(&folder, format!("ubisoft:{id}"), &entry.display_name);
    } else if let Some(id) = argument(&uninstall, "uninstall=")
        .filter(|_| uninstall.contains("launcher.exe") || uninstall.contains("uninstall.exe"))
        .filter(|_| entry.publisher.contains("Rockstar"))
    {
        format!("rockstar:{id}")
    } else if let Some(product) =
        argument(&uninstall, "--uninstall-product=").filter(|_| uninstall.contains("riotclientservices"))
    {
        // The Riot Client records itself as a product too.
        if product.starts_with("riot_client") || product.starts_with("riot-client") {
            return None;
        }
        format!("riot:{product}")
    } else if let Some(id) = argument(&uninstall, "-p ").filter(|_| uninstall.contains("amazon game remover")) {
        format!("amazon:{id}")
    } else if uninstall.contains(r"\eainstaller\") {
        format!("ea:{}", entry.key.to_lowercase())
    } else {
        return None;
    };
    Install::new(&entry.install_location, key, &entry.display_name)
}

/// The id of a game GOG's installer put there: a key named `<digits>_is1`
/// from GOG.com, not one of its bundles (`GOGPACK…`).
fn gog_id(entry: &Entry) -> Option<&str> {
    if entry.publisher != "GOG.com" {
        return None;
    }
    let id = entry.key.strip_suffix("_is1")?;
    (!id.is_empty() && id.bytes().all(|b| b.is_ascii_digit())).then_some(id)
}

/// The value after `flag` in a lower-case command line, up to the next space
/// or quote.
fn argument<'a>(command: &'a str, flag: &str) -> Option<&'a str> {
    let rest = &command[command.find(flag)? + flag.len()..];
    let value = rest.split([' ', '"']).next().unwrap_or("");
    (!value.is_empty()).then_some(value)
}

/// Every game in Windows' list of installed programs, the machine's and
/// this user's, 64-bit and 32-bit, as Playnite reads it.
#[cfg(target_os = "windows")]
pub(super) fn installs() -> Vec<Install> {
    use winreg::enums::{HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, KEY_READ, KEY_WOW64_32KEY, KEY_WOW64_64KEY};
    use winreg::RegKey;

    const LIST: &str = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall";
    let ubisoft = ubisoft_dirs();
    let mut installs: Vec<Install> = Vec::new();
    for hive in [HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER] {
        for view in [KEY_WOW64_64KEY, KEY_WOW64_32KEY] {
            let Ok(list) = RegKey::predef(hive).open_subkey_with_flags(LIST, KEY_READ | view) else {
                continue;
            };
            for name in list.enum_keys().flatten() {
                let Ok(program) = list.open_subkey_with_flags(&name, KEY_READ | view) else {
                    continue;
                };
                let text = |value: &str| program.get_value::<String, _>(value).unwrap_or_default();
                let entry = Entry {
                    display_name: text("DisplayName"),
                    publisher: text("Publisher"),
                    uninstall: text("UninstallString"),
                    install_location: text("InstallLocation"),
                    key: name,
                };
                let found = install(&entry, |id| {
                    ubisoft.iter().find(|(own, _)| own == id).map(|(_, dir)| dir.clone())
                });
                if let Some(found) = found {
                    if !installs.iter().any(|known| known.key == found.key) {
                        installs.push(found);
                    }
                }
            }
        }
    }
    installs
}

/// The folder Ubisoft Connect records for each of its games, by id.
#[cfg(target_os = "windows")]
fn ubisoft_dirs() -> Vec<(String, String)> {
    use winreg::enums::{HKEY_LOCAL_MACHINE, KEY_READ, KEY_WOW64_32KEY, KEY_WOW64_64KEY};
    use winreg::RegKey;

    const INSTALLS: &str = r"SOFTWARE\Ubisoft\Launcher\Installs";
    let mut dirs = Vec::new();
    for view in [KEY_WOW64_32KEY, KEY_WOW64_64KEY] {
        let Ok(list) = RegKey::predef(HKEY_LOCAL_MACHINE).open_subkey_with_flags(INSTALLS, KEY_READ | view)
        else {
            continue;
        };
        for id in list.enum_keys().flatten() {
            let dir = list
                .open_subkey_with_flags(&id, KEY_READ | view)
                .and_then(|game| game.get_value::<String, _>("InstallDir"));
            if let Ok(dir) = dir {
                dirs.push((id, dir));
            }
        }
    }
    dirs
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(key: &str, name: &str, publisher: &str, uninstall: &str, folder: &str) -> Entry {
        Entry {
            key: key.into(),
            display_name: name.into(),
            publisher: publisher.into(),
            uninstall: uninstall.into(),
            install_location: folder.into(),
        }
    }

    fn found(entry: &Entry) -> Option<(String, String)> {
        install(entry, |_| None).map(|install| (install.key, install.name))
    }

    #[test]
    fn a_gog_game() {
        let witcher = entry(
            "1207664663_is1",
            "The Witcher 3: Wild Hunt",
            "GOG.com",
            r#""C:\GOG Games\The Witcher 3 Wild Hunt\unins000.exe""#,
            r"C:\GOG Games\The Witcher 3 Wild Hunt\",
        );
        assert_eq!(
            found(&witcher),
            Some(("gog:1207664663".into(), "The Witcher 3: Wild Hunt".into()))
        );
        let pack = entry("GOGPACK1_is1", "A Pack", "GOG.com", "", r"C:\GOG Games\Pack");
        assert_eq!(found(&pack), None);
    }

    #[test]
    fn a_battle_net_game_but_not_the_launcher_or_a_test_realm() {
        let overwatch = entry(
            "Overwatch",
            "Overwatch",
            "Blizzard Entertainment",
            r#""C:\ProgramData\Battle.net\Agent\Blizzard Uninstaller.exe" --lang=enUS --uid=prometheus --displayname="Overwatch""#,
            r"C:\Program Files (x86)\Overwatch",
        );
        assert_eq!(found(&overwatch), Some(("battlenet:prometheus".into(), "Overwatch".into())));
        let test = entry("x", "Overwatch Test", "", r"Battle.net --uid=prometheus_test ", r"C:\Games\OW Test");
        assert_eq!(found(&test), None);
    }

    #[test]
    fn a_ubisoft_game_from_its_entry_or_its_launcher() {
        let siege = entry("Uplay Install 635", "Tom Clancy's Rainbow Six® Siege", "Ubisoft", "", "");
        let dir = |id: &str| (id == "635").then(|| r"C:\Ubisoft Games\Siege".to_string());
        let siege = install(&siege, dir).unwrap();
        assert_eq!(siege.key, "ubisoft:635");
        assert_eq!(siege.name, "Tom Clancy's Rainbow Six Siege");
        assert_eq!(siege.folder, "c:/ubisoft games/siege");
    }

    #[test]
    fn a_rockstar_game() {
        let gta = entry(
            "Rockstar Games Grand Theft Auto V",
            "Grand Theft Auto V",
            "Rockstar Games",
            r#""C:\Program Files\Rockstar Games\Launcher\Launcher.exe" -enableFullMode -uninstall=gta5"#,
            r"C:\Program Files\Rockstar Games\Grand Theft Auto V",
        );
        assert_eq!(found(&gta), Some(("rockstar:gta5".into(), "Grand Theft Auto V".into())));
    }

    #[test]
    fn a_riot_game() {
        let valorant = entry(
            "Riot Game valorant.live",
            "VALORANT",
            "Riot Games, Inc",
            r#""C:\Riot Games\Riot Client\RiotClientServices.exe" --uninstall-product=valorant --uninstall-patchline=live"#,
            r"C:\Riot Games\VALORANT\live",
        );
        assert_eq!(found(&valorant), Some(("riot:valorant".into(), "VALORANT".into())));
    }

    #[test]
    fn the_riot_client_is_not_a_game() {
        let client = entry(
            "Riot Game Riot_Client.",
            "Riot Client",
            "Riot Games, Inc",
            r#""C:\Riot Games\Riot Client\RiotClientServices.exe" --uninstall-product=Riot_Client"#,
            r"C:\Riot Games\Riot Client",
        );
        assert_eq!(found(&client), None);
    }

    #[test]
    fn an_ea_game_but_not_the_ea_app() {
        let apex = entry(
            "{1C9F0E1A-0000}",
            "Apex Legends",
            "Electronic Arts",
            r#""C:\Program Files\Common Files\EAInstaller\Apex\Cleanup.exe" uninstall_game -autologging"#,
            r"C:\Program Files\EA Games\Apex",
        );
        assert_eq!(found(&apex), Some(("ea:{1c9f0e1a-0000}".into(), "Apex Legends".into())));
        let app = entry(
            "Electronic Arts EA Desktop",
            "EA app",
            "Electronic Arts",
            r#""C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EAUninstall.exe""#,
            r"C:\Program Files\Electronic Arts\EA Desktop",
        );
        assert_eq!(found(&app), None);
    }

    #[test]
    fn an_amazon_game() {
        let game = entry(
            "AmazonGames/Lost Ark",
            "Lost Ark",
            "Amazon Games",
            r#""C:\Users\u\AppData\Local\Amazon Games\App\Amazon Game Remover.exe" -m Game -p 8ce1b9e2-1d7a-4d84"#,
            r"C:\Amazon Games\Library\Lost Ark",
        );
        assert_eq!(found(&game), Some(("amazon:8ce1b9e2-1d7a-4d84".into(), "Lost Ark".into())));
    }

    #[test]
    fn an_ordinary_program_is_no_game() {
        let chrome = entry(
            "Google Chrome",
            "Google Chrome",
            "Google LLC",
            r#""C:\Program Files\Google\Chrome\Application\setup.exe" --uninstall"#,
            r"C:\Program Files\Google\Chrome\Application",
        );
        assert_eq!(found(&chrome), None);
    }
}
