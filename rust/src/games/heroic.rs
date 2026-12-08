//! Epic and GOG games on Linux, which run under Wine. Heroic (and
//! Legendary, which Heroic runs for Epic) records each installed Epic game's
//! name and folder; Heroic records each GOG game's folder. Inside a GOG
//! game's folder GOG's own `goggame-<id>.info` names it, however it was
//! installed (Heroic, Lutris, by hand), so a Wine program with one above it
//! is that game too ([gog_above]).

// What reads the records runs on Linux alone; the rest is tested everywhere.
#![cfg_attr(not(target_os = "linux"), allow(dead_code))]

use std::collections::HashMap;
use std::path::Path;

use serde::Deserialize;

use super::installs::Install;

/// Legendary's `installed.json`: each Epic game by its app name.
#[derive(Deserialize)]
struct LegendaryGame {
    title: String,
    install_path: String,
    #[serde(default)]
    is_dlc: bool,
}

/// Heroic's `gog_store/installed.json`. Each game is read on its own, so one
/// Heroic wrote badly leaves the rest.
#[derive(Deserialize)]
struct GogInstalled {
    #[serde(default)]
    installed: Vec<serde_json::Value>,
}

#[derive(Deserialize)]
struct GogGame {
    #[serde(rename = "appName")]
    app_name: String,
    install_path: String,
}

/// GOG's own file in a game's folder. A game's DLC each have one too, in
/// the same folder, naming the game as their root.
#[derive(Deserialize)]
struct GogInfo {
    #[serde(rename = "gameId")]
    game_id: String,
    #[serde(rename = "rootGameId")]
    root_game_id: Option<String>,
    name: String,
}

/// Every Epic and GOG game Heroic or Legendary installed, from wherever
/// they keep their lists (Heroic from the distribution or Flathub).
#[cfg(target_os = "linux")]
pub(super) fn installs() -> Vec<Install> {
    let Some(home) = std::env::var_os("HOME").map(std::path::PathBuf::from) else {
        return Vec::new();
    };
    let mut installs = Vec::new();
    for config in [
        home.join(".config"),
        home.join(".var/app/com.heroicgameslauncher.hgl/config"),
    ] {
        for legendary in [
            config.join("heroic/legendaryConfig/legendary/installed.json"),
            config.join("legendary/installed.json"),
        ] {
            if let Ok(text) = std::fs::read_to_string(legendary) {
                installs.extend(epic_games(&text));
            }
        }
        if let Ok(text) = std::fs::read_to_string(config.join("heroic/gog_store/installed.json")) {
            installs.extend(gog_games(&text));
        }
    }
    installs
}

fn epic_games(text: &str) -> Vec<Install> {
    // Each game on its own, so one Legendary wrote badly leaves the rest.
    let Ok(games) = serde_json::from_str::<HashMap<String, serde_json::Value>>(text) else {
        return Vec::new();
    };
    games
        .into_iter()
        .filter_map(|(app, game)| Some((app, serde_json::from_value::<LegendaryGame>(game).ok()?)))
        .filter(|(_, game)| !game.is_dlc)
        .filter_map(|(app, game)| Install::new(&game.install_path, format!("epic:{app}"), &game.title))
        .collect()
}

fn gog_games(text: &str) -> Vec<Install> {
    let Ok(list) = serde_json::from_str::<GogInstalled>(text) else {
        return Vec::new();
    };
    list.installed
        .into_iter()
        .filter_map(|game| serde_json::from_value::<GogGame>(game).ok())
        .filter_map(|game| {
            let folder = Path::new(&game.install_path);
            // Named by GOG's own file where there is one; a game for Linux
            // itself has none, and its folder is named for it.
            let name = gog_info(folder)
                .map(|(_, name)| name)
                .or_else(|| Some(folder.file_name()?.to_string_lossy().into_owned()))?;
            Install::new(&game.install_path, format!("gog:{}", game.app_name), &name)
        })
        .collect()
}

/// The GOG game whose folder holds `path`, found by the `goggame-<id>.info`
/// in one of the few folders above it, as `(key, name)`.
pub(super) fn gog_above(path: &str) -> Option<(String, String)> {
    const LEVELS: usize = 4;
    let mut folder = Path::new(path).parent();
    for _ in 0..LEVELS {
        let here = folder?;
        if let Some((id, name)) = gog_info(here) {
            return Some((format!("gog:{id}"), name));
        }
        folder = here.parent();
    }
    None
}

/// The `(id, name)` in a folder's `goggame-<id>.info`, if it has one: the
/// game's own, not one of its DLC's beside it.
fn gog_info(folder: &Path) -> Option<(String, String)> {
    let mut entries: Vec<_> = std::fs::read_dir(folder).ok()?.flatten().collect();
    entries.sort_by_key(|entry| entry.file_name());
    let mut any = None;
    for entry in entries {
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if !(name.starts_with("goggame-") && name.ends_with(".info")) {
            continue;
        }
        let Ok(text) = std::fs::read_to_string(entry.path()) else {
            continue;
        };
        if let Ok(info) = serde_json::from_str::<GogInfo>(&text) {
            let name = super::installs::clean_name(&info.name);
            if name.is_empty() {
                continue;
            }
            if info.root_game_id.as_ref().is_none_or(|root| *root == info.game_id) {
                return Some((info.game_id, name));
            }
            any.get_or_insert((info.game_id, name));
        }
    }
    any
}

#[cfg(test)]
mod tests {
    use super::super::installs::Installs;
    use super::*;

    #[test]
    fn epic_games_from_legendary_but_not_their_dlc() {
        let installs = Installs(epic_games(
            r#"{
                "Sugar": {"app_name": "Sugar", "title": "Rocket League®", "install_path": "/home/u/Games/Heroic/rocketleague", "is_dlc": false},
                "Extra": {"app_name": "Extra", "title": "A DLC", "install_path": "/home/u/Games/Heroic/extra", "is_dlc": true}
            }"#,
        ));
        let found = installs
            .game("/home/u/Games/Heroic/rocketleague/Binaries/Win64/RocketLeague.exe", false)
            .unwrap();
        assert_eq!(found.key, "epic:Sugar");
        assert_eq!(found.name, "Rocket League");
        assert!(installs.game("/home/u/Games/Heroic/extra/x.exe", false).is_none());
    }

    #[test]
    fn a_gog_game_is_named_by_its_info_file_or_its_folder() {
        let root = std::env::temp_dir().join(format!("rift-gog-{}", std::process::id()));
        let witcher = root.join("The Witcher 3 Wild Hunt");
        let native = root.join("Stardew Valley");
        std::fs::create_dir_all(witcher.join("bin/x64")).unwrap();
        std::fs::create_dir_all(&native).unwrap();
        std::fs::write(
            witcher.join("goggame-1207664663.info"),
            r#"{"gameId": "1207664663", "name": "The Witcher 3: Wild Hunt", "playTasks": []}"#,
        )
        .unwrap();
        let list = format!(
            r#"{{"installed": [{{"appName": "1207664663", "install_path": "{}"}}, {{"appName": "1453375253", "install_path": "{}"}}]}}"#,
            witcher.display(),
            native.display()
        );
        let installs = gog_games(&list);
        let above = gog_above(&witcher.join("bin/x64/witcher3.exe").to_string_lossy());
        let not_gog = gog_above(&native.join("game").to_string_lossy());
        std::fs::remove_dir_all(&root).unwrap();

        let names: Vec<(&str, &str)> = installs
            .iter()
            .map(|install| (install.key.as_str(), install.name.as_str()))
            .collect();
        assert_eq!(
            names,
            vec![
                ("gog:1207664663", "The Witcher 3: Wild Hunt"),
                ("gog:1453375253", "Stardew Valley")
            ]
        );
        assert_eq!(
            above,
            Some(("gog:1207664663".to_string(), "The Witcher 3: Wild Hunt".to_string()))
        );
        assert_eq!(not_gog, None);
    }

    #[test]
    fn a_gog_game_with_dlc_is_named_for_the_game() {
        let root = std::env::temp_dir().join(format!("rift-gogdlc-{}", std::process::id()));
        std::fs::create_dir_all(&root).unwrap();
        // DLC files sort before and after the game's own.
        for (id, name) in [("1000", "Game: Soundtrack"), ("2000", "The Game"), ("3000", "Game: Expansion")] {
            std::fs::write(
                root.join(format!("goggame-{id}.info")),
                format!(r#"{{"gameId": "{id}", "rootGameId": "2000", "name": "{name}"}}"#),
            )
            .unwrap();
        }
        let found = gog_info(&root);
        std::fs::remove_dir_all(&root).unwrap();
        assert_eq!(found, Some(("2000".to_string(), "The Game".to_string())));
    }

    #[test]
    fn one_broken_entry_leaves_the_others() {
        let epic = epic_games(
            r#"{
                "Sugar": {"title": "Rocket League", "install_path": "/g/rl"},
                "Broken": {"title": 7},
                "Fn": {"title": "Fortnite", "install_path": "/g/fn"}
            }"#,
        );
        let mut keys: Vec<&str> = epic.iter().map(|install| install.key.as_str()).collect();
        keys.sort_unstable();
        assert_eq!(keys, ["epic:Fn", "epic:Sugar"]);

        let gog = gog_games(
            r#"{"installed": [{"appName": "1"}, {"appName": "2", "install_path": "/g/two"}]}"#,
        );
        assert_eq!(gog.len(), 1);
        assert_eq!(gog[0].key, "gog:2");
    }
}
