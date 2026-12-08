//! A game Steam installed: its executable sits in a library's
//! `steamapps/common/<folder>`, and the library's app manifest says which game
//! that folder is and what it is called. Steam's installs, libraries and
//! manifests are read by `steamlocate`; the path rule is ours.

use super::installs::Install;
use std::path::{Path, PathBuf};

/// A game found in a Steam library.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct SteamGame {
    pub appid: Option<u32>,
    pub name: String,
}

/// The library and the game's folder name of a path inside a Steam library's
/// `steamapps/common`, either separator and any case
/// (`D:\SteamLibrary\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe`).
/// `None` unless something lies inside the game's folder: the folder alone is
/// no program.
pub(super) fn in_library(path: &str) -> Option<(PathBuf, String)> {
    const MARK: &str = "/steamapps/common/";
    // Lower case and one separator, at the same byte offsets as `path`:
    // ASCII lowering never changes a length.
    let plain = path.replace('\\', "/").to_ascii_lowercase();
    let at = plain.find(MARK)?;
    let rest = &path[at + MARK.len()..];
    let end = rest.find(['/', '\\'])?;
    let folder = &rest[..end];
    if folder.is_empty() || rest[end + 1..].is_empty() {
        return None;
    }
    Some((PathBuf::from(&path[..at]), folder.to_string()))
}

/// Steam's own programs that run from `steamapps/common` but are no game:
/// Proton and the runtimes a Linux game runs inside, by folder name.
pub(super) fn is_tool_folder(folder: &str) -> bool {
    const TOOLS: [&str; 4] = [
        "steamlinuxruntime",
        "steam linux runtime",
        "steamworks shared",
        "steamworks common redistributables",
    ];
    let folder = folder.to_lowercase();
    // Proton's folders are "Proton", "Proton 9.0", "Proton - Experimental";
    // a game called "Protonaut" is a game.
    let proton = folder == "proton" || folder.starts_with("proton ");
    proton || TOOLS.iter().any(|tool| folder.starts_with(tool))
}

/// Apps sold on Steam that run for hours beside everything else and are not
/// played: shown as "Playing", they would say so all day.
pub(super) fn is_not_a_game(appid: u32) -> bool {
    const APPS: [u32; 13] = [
        431960,  // Wallpaper Engine
        250820,  // SteamVR
        993090,  // Lossless Scaling
        629520,  // Soundpad
        1905180, // OBS Studio
        388080,  // Borderless Gaming
        367670,  // Controller Companion
        365670,  // Blender
        280680,  // Krita
        431730,  // Aseprite
        404790,  // Godot Engine
        1670460, // GameMaker
        1325860, // VTube Studio
    ];
    APPS.contains(&appid)
}

/// The game installed in `folder` of `library`, from its manifest there, or
/// from any library of any Steam install if this one has none (a library seen
/// at another path from inside a sandbox). Named after its folder if no
/// manifest names it.
pub(super) fn game(library: &Path, folder: &str, roots: &[PathBuf]) -> SteamGame {
    if let Some(game) = in_manifests(library, folder) {
        return game;
    }
    for root in roots {
        let Ok(steam) = steamlocate::SteamDir::from_dir(root) else {
            continue;
        };
        let Ok(libraries) = steam.library_paths() else {
            continue;
        };
        for other in libraries.iter().filter(|other| other.as_path() != library) {
            if let Some(game) = in_manifests(other, folder) {
                return game;
            }
        }
    }
    SteamGame {
        appid: None,
        name: folder.to_string(),
    }
}

/// The manifest in `library` whose install folder is `folder`.
fn in_manifests(library: &Path, folder: &str) -> Option<SteamGame> {
    let library = steamlocate::Library::from_dir(library).ok()?;
    library
        .apps()
        .flatten()
        .find(|app| app.install_dir.eq_ignore_ascii_case(folder))
        .map(|app| SteamGame {
            appid: Some(app.app_id),
            name: app
                .name
                .filter(|name| !name.trim().is_empty())
                .unwrap_or_else(|| folder.to_string()),
        })
}

/// Steam games whose folder in `steamapps/common` is a link to somewhere
/// else (moved to another disk by hand): a running program's path is where
/// the link points, which no library holds. Each is an install of that
/// folder, keyed as a game found in its library would be.
pub(super) fn linked_installs(roots: &[PathBuf]) -> Vec<Install> {
    let mut libraries = Vec::new();
    for root in roots {
        if let Ok(paths) = steamlocate::SteamDir::from_dir(root).and_then(|steam| steam.library_paths()) {
            libraries.extend(paths);
        }
    }
    libraries.sort();
    libraries.dedup();
    linked_installs_in(&libraries, roots)
}

/// [linked_installs] over `libraries`.
pub(super) fn linked_installs_in(libraries: &[PathBuf], roots: &[PathBuf]) -> Vec<Install> {
    let mut installs = Vec::new();
    for library in libraries {
        let Ok(entries) = std::fs::read_dir(library.join("steamapps/common")) else {
            continue;
        };
        for entry in entries.flatten() {
            let is_link = entry.file_type().is_ok_and(|kind| kind.is_symlink());
            let folder = entry.file_name().to_string_lossy().into_owned();
            if !is_link || is_tool_folder(&folder) {
                continue;
            }
            let Ok(target) = std::fs::canonicalize(entry.path()) else {
                continue;
            };
            let game = game(library, &folder, roots);
            if game.appid.is_some_and(is_not_a_game) {
                continue;
            }
            let key = match game.appid {
                Some(appid) => format!("steam:{appid}"),
                None => format!("steamdir:{}", folder.to_lowercase()),
            };
            installs.extend(Install::new(&target.to_string_lossy(), key, &game.name));
        }
    }
    installs
}

/// Every Steam install on this computer; more than one on Linux, where it
/// may come from the distribution, Flathub or Snap.
pub(super) fn roots() -> Vec<PathBuf> {
    steamlocate::locate_all()
        .map(|installs| installs.iter().map(|steam| steam.path().to_path_buf()).collect())
        .unwrap_or_default()
}

/// The game's icon as Steam keeps it, JPEG or PNG: on Linux the one a
/// desktop shortcut was made with, which is larger, else the library's own.
pub(super) fn icon(appid: u32, roots: &[PathBuf]) -> Option<Vec<u8>> {
    #[cfg(target_os = "linux")]
    if let Some(home) = std::env::var_os("HOME").map(PathBuf::from) {
        for size in ["256x256", "128x128", "96x96", "64x64", "48x48", "32x32"] {
            let path = home.join(format!(
                ".local/share/icons/hicolor/{size}/apps/steam_icon_{appid}.png"
            ));
            if let Ok(bytes) = std::fs::read(path) {
                return Some(bytes);
            }
        }
    }
    for root in roots {
        let cache = root.join("appcache/librarycache");
        if let Some(bytes) = cached_icon(&cache.join(appid.to_string())) {
            return Some(bytes);
        }
        // Steam before 2024 kept every game's pictures in one folder.
        if let Ok(bytes) = std::fs::read(cache.join(format!("{appid}_icon.jpg"))) {
            return Some(bytes);
        }
    }
    None
}

/// In a game's folder of Steam's library cache, the icon is the one picture
/// at the top named by its hash; the rest sit in folders of their own.
fn cached_icon(folder: &Path) -> Option<Vec<u8>> {
    let entries = std::fs::read_dir(folder).ok()?;
    for entry in entries.flatten() {
        let name = entry.file_name();
        if is_hash_picture(&name.to_string_lossy()) {
            if let Ok(bytes) = std::fs::read(entry.path()) {
                return Some(bytes);
            }
        }
    }
    None
}

fn is_hash_picture(name: &str) -> bool {
    let Some(stem) = name.strip_suffix(".jpg") else {
        return false;
    };
    stem.len() == 40 && stem.bytes().all(|b| b.is_ascii_hexdigit())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_windows_game_is_found_in_its_library() {
        let (library, folder) = in_library(
            r"D:\SteamLibrary\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe",
        )
        .unwrap();
        assert_eq!(library, PathBuf::from(r"D:\SteamLibrary"));
        assert_eq!(folder, "Counter-Strike Global Offensive");
    }

    #[test]
    fn a_linux_game_is_found_in_its_library() {
        let (library, folder) = in_library(
            "/home/u/.local/share/Steam/steamapps/common/dota 2 beta/game/bin/linuxsteamrt64/dota2",
        )
        .unwrap();
        assert_eq!(library, PathBuf::from("/home/u/.local/share/Steam"));
        assert_eq!(folder, "dota 2 beta");
    }

    #[test]
    fn an_old_library_in_other_case_is_found() {
        let (_, folder) = in_library(r"C:\Steam\SteamApps\Common\Portal\hl2.exe").unwrap();
        assert_eq!(folder, "Portal");
    }

    #[test]
    fn a_path_outside_a_library_is_not() {
        assert!(in_library("/usr/bin/firefox").is_none());
        assert!(in_library(r"C:\Program Files\Steam\steam.exe").is_none());
        assert!(in_library("/x/steamapps/common/Game").is_none());
    }

    #[test]
    fn proton_and_the_runtimes_are_tools() {
        assert!(is_tool_folder("Proton 9.0"));
        assert!(is_tool_folder("Proton - Experimental"));
        assert!(is_tool_folder("SteamLinuxRuntime_sniper"));
        assert!(!is_tool_folder("Counter-Strike Global Offensive"));
        // A game whose name begins like it is still a game.
        assert!(!is_tool_folder("Protonaut"));
        assert!(is_tool_folder("Proton"));
        assert!(is_tool_folder("Proton Hotfix"));
        assert!(is_tool_folder("Proton EasyAntiCheat Runtime"));
    }

    #[test]
    fn a_hash_named_picture_is_the_icon() {
        assert!(is_hash_picture("8dbc71957312bbd3baea65848b545be9eae2a355.jpg"));
        assert!(!is_hash_picture("header.jpg"));
        assert!(!is_hash_picture("library_600x900.jpg"));
    }

    #[test]
    fn the_manifest_names_the_game_in_a_folder() {
        let library = std::env::temp_dir().join(format!("rift-games-{}", std::process::id()));
        let steamapps = library.join("steamapps");
        std::fs::create_dir_all(&steamapps).unwrap();
        std::fs::write(
            steamapps.join("appmanifest_730.acf"),
            "\"AppState\"\n{\n\t\"appid\"\t\t\"730\"\n\t\"name\"\t\t\"Counter-Strike 2\"\n\t\"installdir\"\t\t\"Counter-Strike Global Offensive\"\n}\n",
        )
        .unwrap();
        let found = game(&library, "counter-strike global offensive", &[]);
        let unknown = game(&library, "Some Folder", &[]);
        std::fs::remove_dir_all(&library).unwrap();
        assert_eq!(
            found,
            SteamGame {
                appid: Some(730),
                name: "Counter-Strike 2".to_string()
            }
        );
        assert_eq!(
            unknown,
            SteamGame {
                appid: None,
                name: "Some Folder".to_string()
            }
        );
    }

    #[test]
    fn apps_for_making_things_are_no_games() {
        for appid in [365670, 280680, 431730, 404790, 1670460, 1325860] {
            assert!(is_not_a_game(appid), "{appid}");
        }
        assert!(!is_not_a_game(730));
    }

    #[cfg(unix)]
    #[test]
    fn a_game_folder_moved_out_through_a_link_is_still_its_game() {
        let root = std::env::temp_dir().join(format!("rift-steamlink-{}", std::process::id()));
        let library = root.join("lib");
        let moved = root.join("fast disk/Linked Game");
        std::fs::create_dir_all(library.join("steamapps/common")).unwrap();
        std::fs::create_dir_all(&moved).unwrap();
        std::fs::write(
            library.join("steamapps/appmanifest_4000003.acf"),
            "\"AppState\"\n{\n\t\"appid\"\t\t\"4000003\"\n\t\"name\"\t\t\"A Linked Game\"\n\t\"installdir\"\t\t\"Linked Game\"\n}\n",
        )
        .unwrap();
        std::os::unix::fs::symlink(&moved, library.join("steamapps/common/Linked Game")).unwrap();
        let installs = linked_installs_in(&[library.clone()], &[]);
        let target = std::fs::canonicalize(&moved).unwrap();
        std::fs::remove_dir_all(&root).unwrap();

        let found = super::super::installs::Installs(installs);
        let game = found
            .game(&target.join("bin/game").to_string_lossy(), false)
            .expect("the linked folder was not found");
        assert_eq!(game.key, "steam:4000003");
        assert_eq!(game.name, "A Linked Game");
    }
}
