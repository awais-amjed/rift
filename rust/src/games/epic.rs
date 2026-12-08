//! Games the Epic Games launcher installed on Windows: it leaves one JSON
//! manifest per game (`.item`) in ProgramData, naming the game and its
//! folder. On Linux, Heroic and Legendary keep Epic's games instead
//! (`heroic`).

// What reads the records runs on Windows alone; the rest is tested everywhere.
#![cfg_attr(not(target_os = "windows"), allow(dead_code))]

use serde::Deserialize;

use super::installs::Install;

/// What a manifest says, as Epic spells it.
#[derive(Deserialize)]
#[serde(rename_all = "PascalCase")]
struct Item {
    display_name: String,
    install_location: String,
    app_name: String,
    #[serde(default)]
    app_categories: Vec<String>,
    #[serde(default, rename = "bIsIncompleteInstall")]
    incomplete: bool,
}

/// The manifests in Epic's folder of ProgramData, if Epic is installed.
#[cfg(target_os = "windows")]
pub(super) fn installs() -> Vec<Install> {
    let Some(data) = std::env::var_os("ProgramData") else {
        return Vec::new();
    };
    let folder = std::path::PathBuf::from(data).join(r"Epic\EpicGamesLauncher\Data\Manifests");
    let Ok(entries) = std::fs::read_dir(folder) else {
        return Vec::new();
    };
    let items = entries.flatten().filter_map(|entry| {
        let path = entry.path();
        if !path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("item")) {
            return None;
        }
        std::fs::read_to_string(path).ok()
    });
    from_items(items)
}

pub(super) fn from_items(items: impl Iterator<Item = String>) -> Vec<Install> {
    items
        .filter_map(|text| serde_json::from_str::<Item>(&text).ok())
        .filter(|item| !item.incomplete)
        // An engine or a tool from the same launcher says it is no game; a
        // manifest naming no category at all is taken as one.
        .filter(|item| {
            item.app_categories.is_empty()
                || item.app_categories.iter().any(|category| category == "games")
        })
        .filter_map(|item| {
            Install::new(
                &item.install_location,
                format!("epic:{}", item.app_name),
                &item.display_name,
            )
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::super::installs::Installs;
    use super::*;

    fn installed() -> Installs {
        Installs(from_items(
            [
                r#"{"DisplayName":"Rocket League®","InstallLocation":"C:\\Program Files\\Epic Games\\rocketleague","AppName":"Sugar","AppCategories":["public","games","applications"]}"#,
                r#"{"DisplayName":"Unreal Engine","InstallLocation":"C:\\Program Files\\Epic Games\\UE_5.4","AppName":"UE_5.4","AppCategories":["engines"]}"#,
                r#"{"DisplayName":"Half There","InstallLocation":"D:\\Epic\\Half","AppName":"Half","bIsIncompleteInstall":true}"#,
            ]
            .into_iter()
            .map(String::from),
        ))
    }

    #[test]
    fn a_program_inside_a_games_folder_is_that_game() {
        let found = installed()
            .game(r"C:\Program Files\Epic Games\rocketleague\Binaries\Win64\RocketLeague.exe", false)
            .cloned()
            .unwrap();
        assert_eq!(found.key, "epic:Sugar");
        assert_eq!(found.name, "Rocket League");
    }

    #[test]
    fn an_engine_or_a_half_installed_game_is_no_game() {
        assert!(installed().game(r"C:\Program Files\Epic Games\UE_5.4\Engine\x.exe", false).is_none());
        assert!(installed().game(r"D:\Epic\Half\x.exe", false).is_none());
    }
}
