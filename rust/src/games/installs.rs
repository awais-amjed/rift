//! Games other launchers installed, each a folder with a name: a program
//! running from inside the folder is that game. Epic, GOG, Battle.net,
//! Ubisoft, EA, Riot and Rockstar each record their own (`epic`,
//! `uninstall`, `heroic`); this is what they have in common.

/// One installed game.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Install {
    /// The game's folder, [plain].
    pub folder: String,
    /// `<launcher>:<id>`, the launcher's own id for the game.
    pub key: String,
    pub name: String,
}

impl Install {
    /// An install, unless its folder could hold more than one game (a drive,
    /// or a folder a launcher puts all its games in, recorded by mistake as
    /// one game's), or nothing names it.
    pub(super) fn new(folder: &str, key: String, name: &str) -> Option<Self> {
        let folder = plain(folder);
        let name = clean_name(name);
        (deep_enough(&folder) && !name.is_empty()).then_some(Self { folder, key, name })
    }
}

/// Every game found, from every launcher.
#[derive(Default)]
pub(super) struct Installs(pub Vec<Install>);

impl Installs {
    /// The game whose folder holds `path`, the deepest folder if two do.
    pub(super) fn game(&self, path: &str) -> Option<&Install> {
        let path = plain(path);
        self.0
            .iter()
            .filter(|install| {
                path.strip_prefix(install.folder.as_str())
                    .is_some_and(|rest| rest.starts_with('/'))
            })
            .max_by_key(|install| install.folder.len())
    }
}

/// A path compared without case, with one separator and none at the end.
/// Windows ignores case; on Linux two games in folders named apart only by
/// case are not worth the trouble.
pub(super) fn plain(path: &str) -> String {
    path.trim()
        .trim_matches('"')
        .replace('\\', "/")
        .trim_end_matches('/')
        .to_lowercase()
}

/// At least two folders below the root (`c:/games/witcher 3`,
/// `/home/u/games`): a launcher's record of `C:\` or `C:\Program Files`
/// would claim every program on the computer.
fn deep_enough(folder: &str) -> bool {
    let parts = folder
        .split('/')
        .filter(|part| !part.is_empty() && !part.ends_with(':'))
        .count();
    parts >= 2
}

/// A launcher's name for a game without the marks it decorates them with
/// ("Assassin's Creed® Valhalla", "Overwatch™").
pub(super) fn clean_name(name: &str) -> String {
    let name: String = name.chars().filter(|c| !matches!(c, '™' | '®' | '©')).collect();
    name.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn installs() -> Installs {
        Installs(
            [
                Install::new(r"C:\Program Files (x86)\Overwatch", "battlenet:pro".into(), "Overwatch™"),
                Install::new(r"D:\Games\Outer", "gog:1".into(), "Outer"),
                Install::new(r"D:\Games\Outer\Inner", "gog:2".into(), "Inner"),
            ]
            .into_iter()
            .flatten()
            .collect(),
        )
    }

    #[test]
    fn a_program_in_a_games_folder_is_that_game() {
        let install = installs()
            .game(r"C:\Program Files (x86)\Overwatch\_retail_\Overwatch.exe")
            .cloned()
            .unwrap();
        assert_eq!(install.key, "battlenet:pro");
        assert_eq!(install.name, "Overwatch");
    }

    #[test]
    fn the_deepest_folder_wins() {
        assert_eq!(installs().game(r"d:/games/outer/inner/x.exe").unwrap().key, "gog:2");
        assert_eq!(installs().game(r"D:\Games\Outer\y.exe").unwrap().key, "gog:1");
    }

    #[test]
    fn a_folder_that_only_begins_the_same_is_not() {
        assert!(installs().game(r"C:\Program Files (x86)\Overwatch2\x.exe").is_none());
    }

    #[test]
    fn a_drive_or_a_shared_folder_is_no_games_folder() {
        assert!(Install::new(r"C:\", "x:1".into(), "X").is_none());
        assert!(Install::new(r"C:\Games\", "x:1".into(), "X").is_none());
        assert!(Install::new("/home", "x:1".into(), "X").is_none());
        assert!(Install::new(r"C:\Games\X", "x:1".into(), "X").is_some());
        assert!(Install::new("/home/u/Games/X", "x:1".into(), "X").is_some());
    }

    #[test]
    fn a_game_with_no_name_is_skipped() {
        assert!(Install::new(r"C:\Games\X", "x:1".into(), " ™ ").is_none());
    }

    #[test]
    fn trademarks_are_taken_out_of_names() {
        assert_eq!(clean_name("Assassin's Creed® Valhalla"), "Assassin's Creed Valhalla");
    }
}
