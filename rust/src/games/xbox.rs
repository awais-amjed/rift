//! Games the Xbox app installed (PC Game Pass, the Microsoft Store's PC
//! games): each goes into a folder of its own under `XboxGames` on the drive
//! chosen for it, its program inside `Content`, much as Steam's go under
//! `steamapps/common`. The game's own `MicrosoftGame.config` there names it.
//! Playnite asks Microsoft's service which installed packages are games
//! instead; the folder says so without asking anyone.

use std::path::PathBuf;

/// `(key, name)` for a program inside an Xbox app game's folder
/// (`C:\XboxGames\Forza Horizon 5\Content\ForzaHorizon5.exe`).
pub(super) fn game(path: &str) -> Option<(String, String)> {
    const MARK: &str = "/xboxgames/";
    let plain = path.replace('\\', "/").to_ascii_lowercase();
    let at = plain.find(MARK)?;
    let rest = &path[at + MARK.len()..];
    let end = rest.find(['/', '\\'])?;
    let folder = &rest[..end];
    // The program is inside the game's Content folder, not beside it.
    if folder.is_empty() || !plain[at + MARK.len() + end..].starts_with("/content/") {
        return None;
    }
    let config = PathBuf::from(&path[..at + MARK.len() + end]).join("Content").join("MicrosoftGame.config");
    let name = std::fs::read_to_string(config)
        .ok()
        .and_then(|text| display_name(&text))
        .unwrap_or_else(|| folder.to_string());
    Some((format!("xbox:{}", folder.to_lowercase()), super::installs::clean_name(&name)))
}

/// The `DefaultDisplayName` of a `MicrosoftGame.config`'s `ShellVisuals`,
/// unless it only points at a translation (`ms-resource:…`), which the
/// folder's name stands in for.
fn display_name(config: &str) -> Option<String> {
    const ATTRIBUTE: &str = "DefaultDisplayName=\"";
    let visuals = config.find("<ShellVisuals")?;
    let from = visuals + config[visuals..].find(ATTRIBUTE)? + ATTRIBUTE.len();
    let value = &config[from..from + config[from..].find('"')?];
    if value.trim().is_empty() || value.starts_with("ms-resource:") {
        return None;
    }
    Some(
        value
            .replace("&amp;", "&")
            .replace("&apos;", "'")
            .replace("&quot;", "\"")
            .replace("&lt;", "<")
            .replace("&gt;", ">"),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_program_in_a_games_content_is_that_game() {
        let (key, name) = game(r"C:\XboxGames\Forza Horizon 5\Content\ForzaHorizon5.exe").unwrap();
        assert_eq!(key, "xbox:forza horizon 5");
        // No config to read here: named after its folder.
        assert_eq!(name, "Forza Horizon 5");
    }

    #[test]
    fn a_program_beside_content_is_not() {
        assert!(game(r"C:\XboxGames\GameSave\gamesave.exe").is_none());
        assert!(game(r"C:\Program Files\Something\x.exe").is_none());
    }

    #[test]
    fn the_config_names_the_game() {
        let config = r#"<?xml version="1.0" encoding="utf-8"?>
<Game configVersion="1">
  <Identity Name="Microsoft.SunriseBaseGame" Publisher="CN=x" Version="1.0.0.0"/>
  <ShellVisuals DefaultDisplayName="Forza Horizon 5 &amp; More" PublisherDisplayName="Xbox Game Studios" StoreLogo="StoreLogo.png"/>
</Game>"#;
        assert_eq!(display_name(config).as_deref(), Some("Forza Horizon 5 & More"));
        let translated = r#"<ShellVisuals DefaultDisplayName="ms-resource:DisplayName"/>"#;
        assert_eq!(display_name(translated), None);
    }
}
