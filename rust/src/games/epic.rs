//! A game the Epic Games launcher installed: its launcher leaves one JSON
//! manifest per game (`.item`), naming the game and the folder it lives in,
//! so a program inside that folder is that game.

use std::path::PathBuf;

use serde::Deserialize;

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

/// Each installed game as `(folder in lower case with one separator, app,
/// name)`.
#[derive(Default)]
pub(super) struct Installed(Vec<(String, String, String)>);

impl Installed {
    /// The manifests in Epic's folder of ProgramData, if Epic is installed.
    pub(super) fn read() -> Self {
        let Some(data) = std::env::var_os("ProgramData") else {
            return Self::default();
        };
        let folder = PathBuf::from(data).join(r"Epic\EpicGamesLauncher\Data\Manifests");
        let Ok(entries) = std::fs::read_dir(folder) else {
            return Self::default();
        };
        let items = entries.flatten().filter_map(|entry| {
            let path = entry.path();
            if !path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("item")) {
                return None;
            }
            std::fs::read_to_string(path).ok()
        });
        Self::from_items(items)
    }

    fn from_items(items: impl Iterator<Item = String>) -> Self {
        let games = items
            .filter_map(|text| serde_json::from_str::<Item>(&text).ok())
            .filter(|item| !item.incomplete && !item.install_location.trim().is_empty())
            // An engine or a tool from the same launcher says it is no game;
            // a manifest naming no category at all is taken as one.
            .filter(|item| {
                item.app_categories.is_empty()
                    || item.app_categories.iter().any(|category| category == "games")
            })
            .map(|item| (plain(&item.install_location), item.app_name, item.display_name))
            .collect();
        Self(games)
    }

    /// The `(app, name)` of the installed game whose folder holds `path`.
    pub(super) fn game(&self, path: &str) -> Option<(String, String)> {
        let path = plain(path);
        self.0
            .iter()
            .find(|(folder, _, _)| {
                path.strip_prefix(folder.as_str())
                    .is_some_and(|rest| rest.starts_with('/'))
            })
            .map(|(_, app, name)| (app.clone(), name.clone()))
    }
}

/// A Windows path compared without case, with one separator and none at the
/// end.
fn plain(path: &str) -> String {
    path.replace('\\', "/").trim_end_matches('/').to_lowercase()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn installed() -> Installed {
        Installed::from_items(
            [
                r#"{"DisplayName":"Rocket League","InstallLocation":"C:\\Program Files\\Epic Games\\rocketleague","AppName":"Sugar","AppCategories":["public","games","applications"]}"#,
                r#"{"DisplayName":"Unreal Engine","InstallLocation":"C:\\Program Files\\Epic Games\\UE_5.4","AppName":"UE_5.4","AppCategories":["engines"]}"#,
                r#"{"DisplayName":"Half There","InstallLocation":"D:\\Epic\\Half","AppName":"Half","bIsIncompleteInstall":true}"#,
            ]
            .into_iter()
            .map(String::from),
        )
    }

    #[test]
    fn a_program_inside_a_games_folder_is_that_game() {
        assert_eq!(
            installed().game(r"C:\Program Files\Epic Games\rocketleague\Binaries\Win64\RocketLeague.exe"),
            Some(("Sugar".to_string(), "Rocket League".to_string()))
        );
    }

    #[test]
    fn a_folder_that_only_begins_the_same_is_not() {
        assert_eq!(installed().game(r"C:\Program Files\Epic Games\rocketleague2\x.exe"), None);
    }

    #[test]
    fn an_engine_or_a_half_installed_game_is_no_game() {
        assert_eq!(installed().game(r"C:\Program Files\Epic Games\UE_5.4\Engine\x.exe"), None);
        assert_eq!(installed().game(r"D:\Epic\Half\x.exe"), None);
    }
}
