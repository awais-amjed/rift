//! Where CS2 reads its config files, for the Game State Integration file
//! that reports your deaths to the call (#27).

use std::path::PathBuf;

/// CS2's app id on Steam.
const APP_ID: u32 = 730;

/// The `cfg` folder of CS2 in any library of any Steam install here, if CS2
/// is installed. Windows and Linux; CS2 has no Mac version.
pub(crate) fn config_folder() -> Option<PathBuf> {
    let libraries: Vec<PathBuf> = super::steam::roots()
        .iter()
        .filter_map(|root| steamlocate::SteamDir::from_dir(root).ok())
        .filter_map(|steam| steam.library_paths().ok())
        .flatten()
        .collect();
    config_folder_in(&libraries)
}

/// The first of `libraries` with CS2's manifest and its `game/csgo/cfg`
/// folder. A manifest left behind by an uninstall has no folder, and is
/// passed over.
fn config_folder_in(libraries: &[PathBuf]) -> Option<PathBuf> {
    libraries.iter().find_map(|path| {
        let library = steamlocate::Library::from_dir(path).ok()?;
        let app = library.app(APP_ID)?.ok()?;
        let cfg = library.resolve_app_dir(&app).join("game/csgo/cfg");
        cfg.is_dir().then_some(cfg)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn library(name: &str, with_cfg: bool) -> PathBuf {
        let library = std::env::temp_dir().join(format!("rift-cs2-{name}-{}", std::process::id()));
        let steamapps = library.join("steamapps");
        std::fs::create_dir_all(&steamapps).unwrap();
        std::fs::write(
            steamapps.join("appmanifest_730.acf"),
            "\"AppState\"\n{\n\t\"appid\"\t\t\"730\"\n\t\"name\"\t\t\"Counter-Strike 2\"\n\t\"installdir\"\t\t\"Counter-Strike Global Offensive\"\n}\n",
        )
        .unwrap();
        if with_cfg {
            std::fs::create_dir_all(
                steamapps.join("common/Counter-Strike Global Offensive/game/csgo/cfg"),
            )
            .unwrap();
        }
        library
    }

    #[test]
    fn cs2_folder_found_in_a_library() {
        let empty = std::env::temp_dir().join(format!("rift-cs2-none-{}", std::process::id()));
        let with = library("found", true);
        let found = config_folder_in(&[empty, with.clone()]);
        std::fs::remove_dir_all(&with).unwrap();
        assert_eq!(
            found,
            Some(with.join("steamapps/common/Counter-Strike Global Offensive/game/csgo/cfg"))
        );
    }

    #[test]
    fn cs2_folder_missing_cfg_is_none() {
        let without = library("missing", false);
        let found = config_folder_in(&[without.clone()]);
        std::fs::remove_dir_all(&without).unwrap();
        assert_eq!(found, None);
    }
}
