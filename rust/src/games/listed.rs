//! Games no launcher record finds: a short list matched by the program's
//! file name. Most launchers' games are found by their folders
//! ([super::installs]); this catches the rest, and a game whose launcher's
//! record is missing or somewhere Rift does not read (Lutris, a copy moved by
//! hand). On Linux they run under Wine, which still names the Windows
//! program.

/// `(file name in lower case, key, name)`. The key is what the rest of Rift
/// knows the game by, `list:` before it. A name too common to be one game
/// (`javaw.exe`, `Client-Win64-Shipping.exe`) has no place here.
const GAMES: &[(&str, &str, &str)] = &[
    ("league of legends.exe", "league-of-legends", "League of Legends"),
    ("valorant-win64-shipping.exe", "valorant", "VALORANT"),
    ("fortniteclient-win64-shipping.exe", "fortnite", "Fortnite"),
    ("rocketleague.exe", "rocket-league", "Rocket League"),
    ("overwatch.exe", "overwatch", "Overwatch 2"),
    ("wow.exe", "world-of-warcraft", "World of Warcraft"),
    ("wowclassic.exe", "world-of-warcraft-classic", "World of Warcraft Classic"),
    ("diablo iv.exe", "diablo-iv", "Diablo IV"),
    ("hearthstone.exe", "hearthstone", "Hearthstone"),
    ("r5apex.exe", "apex-legends", "Apex Legends"),
    ("r5apex_dx12.exe", "apex-legends", "Apex Legends"),
    ("robloxplayerbeta.exe", "roblox", "Roblox"),
    ("minecraft.windows.exe", "minecraft", "Minecraft"),
    ("genshinimpact.exe", "genshin-impact", "Genshin Impact"),
    ("starrail.exe", "honkai-star-rail", "Honkai: Star Rail"),
    ("zenlesszonezero.exe", "zenless-zone-zero", "Zenless Zone Zero"),
    ("rainbowsix.exe", "rainbow-six-siege", "Rainbow Six Siege"),
    ("escapefromtarkov.exe", "escape-from-tarkov", "Escape from Tarkov"),
    ("pathofexile.exe", "path-of-exile", "Path of Exile"),
    ("pathofexile_x64.exe", "path-of-exile", "Path of Exile"),
    ("gta5.exe", "gta-v", "Grand Theft Auto V"),
    ("gta5_enhanced.exe", "gta-v", "Grand Theft Auto V"),
    ("rdr2.exe", "red-dead-redemption-2", "Red Dead Redemption 2"),
    ("warframe.x64.exe", "warframe", "Warframe"),
    ("osu!.exe", "osu", "osu!"),
];

/// The listed game a program with this path or file name is, as `(key, name)`.
pub(super) fn game(path: &str) -> Option<(&'static str, &'static str)> {
    let file = path.rsplit(['/', '\\']).next().unwrap_or(path).to_lowercase();
    GAMES
        .iter()
        .find(|(name, _, _)| *name == file)
        .map(|(_, key, name)| (*key, *name))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_listed_program_is_its_game_in_any_case() {
        assert_eq!(
            game(r"C:\Riot Games\VALORANT\live\ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe"),
            Some(("valorant", "VALORANT"))
        );
        assert_eq!(game("RobloxPlayerBeta.exe"), Some(("roblox", "Roblox")));
    }

    #[test]
    fn browsers_and_editors_are_no_game() {
        assert_eq!(game(r"C:\Program Files\Google\Chrome\Application\chrome.exe"), None);
        assert_eq!(game("/usr/bin/code"), None);
        assert_eq!(game("/usr/lib/firefox/firefox"), None);
    }

    #[test]
    fn every_key_is_written_once_with_one_name() {
        for (file, key, name) in GAMES {
            assert_eq!(*file, file.to_lowercase(), "{file} is not lower case");
            for (_, other_key, other_name) in GAMES {
                if key == other_key {
                    assert_eq!(name, other_name, "{key} has two names");
                }
            }
        }
    }
}
