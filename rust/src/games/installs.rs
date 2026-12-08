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
    /// Only a program Steam started counts: a game added to Steam by hand
    /// may be any program (a browser, a music player), and its folder may
    /// hold others besides.
    pub from_steam_only: bool,
}

impl Install {
    /// An install, unless its folder could hold more than one game (a drive,
    /// or a folder a launcher puts all its games in, recorded by mistake as
    /// one game's), or nothing names it.
    pub(super) fn new(folder: &str, key: String, name: &str) -> Option<Self> {
        let folder = plain(folder);
        let name = clean_name(name);
        (can_be_one_game(&folder) && !name.is_empty()).then_some(Self {
            folder,
            key,
            name,
            from_steam_only: false,
        })
    }

    /// The same install, counted only for programs Steam started.
    pub(super) fn only_from_steam(self) -> Self {
        Self {
            from_steam_only: true,
            ..self
        }
    }
}

/// Every game found, from every launcher.
#[derive(Default)]
pub(super) struct Installs(pub Vec<Install>);

impl Installs {
    /// The game whose folder holds `path`, the deepest folder if two do.
    /// `from_steam`: whether Steam started the program.
    pub(super) fn game(&self, path: &str, from_steam: bool) -> Option<&Install> {
        let path = plain(path);
        self.0
            .iter()
            .filter(|install| from_steam || !install.from_steam_only)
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

/// Whether a folder can be one game's, not a place that holds many: a
/// launcher's record of `C:\` or `C:\Program Files`, or a shortcut's of
/// someone's home or Desktop, would claim every program there. A game may sit
/// straight on a Windows drive (`D:\Call of Duty`); elsewhere it is two
/// folders down at least.
fn can_be_one_game(folder: &str) -> bool {
    /// Folders that hold many games or programs, never one.
    const SHARED: [&str; 16] = [
        "program files",
        "program files (x86)",
        "programdata",
        "windows",
        "users",
        "games",
        "steamlibrary",
        "gog games",
        "epic games",
        "riot games",
        "xboxgames",
        "desktop",
        "downloads",
        "documents",
        "applications",
        "opt",
    ];
    let on_drive = folder.split('/').next().is_some_and(|first| first.ends_with(':'));
    let parts: Vec<&str> = folder
        .split('/')
        .filter(|part| !part.is_empty() && !part.ends_with(':'))
        .collect();
    let Some(last) = parts.last() else {
        return false;
    };
    let home = matches!(
        parts.as_slice(),
        ["home" | "users" | "media" | "mnt", _] | ["run", "media", _] | ["root"]
    );
    let deep = parts.len() >= if on_drive { 1 } else { 2 };
    deep && !home && !SHARED.contains(last)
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
            .game(r"C:\Program Files (x86)\Overwatch\_retail_\Overwatch.exe", false)
            .cloned()
            .unwrap();
        assert_eq!(install.key, "battlenet:pro");
        assert_eq!(install.name, "Overwatch");
    }

    #[test]
    fn the_deepest_folder_wins() {
        assert_eq!(installs().game(r"d:/games/outer/inner/x.exe", false).unwrap().key, "gog:2");
        assert_eq!(installs().game(r"D:\Games\Outer\y.exe", false).unwrap().key, "gog:1");
    }

    #[test]
    fn a_folder_that_only_begins_the_same_is_not() {
        assert!(installs().game(r"C:\Program Files (x86)\Overwatch2\x.exe", false).is_none());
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
    fn a_game_straight_on_a_drive_is_one() {
        assert!(Install::new(r"D:\Call of Duty", "battlenet:cod".into(), "Call of Duty").is_some());
        assert!(Install::new(r"D:\Games", "x:1".into(), "X").is_none());
        assert!(Install::new(r"D:\Program Files", "x:1".into(), "X").is_none());
        assert!(Install::new(r"E:\SteamLibrary", "x:1".into(), "X").is_none());
    }

    #[test]
    fn a_home_or_its_everyday_folders_are_no_games_folder() {
        assert!(Install::new("/home/u", "x:1".into(), "X").is_none());
        assert!(Install::new("/home/u/Desktop", "x:1".into(), "X").is_none());
        assert!(Install::new("/home/u/Downloads", "x:1".into(), "X").is_none());
        assert!(Install::new("/home/u/Games", "x:1".into(), "X").is_none());
        assert!(Install::new(r"C:\Users\u", "x:1".into(), "X").is_none());
        assert!(Install::new(r"C:\Users\u\Desktop", "x:1".into(), "X").is_none());
        assert!(Install::new("/mnt/games", "x:1".into(), "X").is_none());
        assert!(Install::new("/run/media/u", "x:1".into(), "X").is_none());
    }

    #[test]
    fn a_steam_only_game_needs_steam_to_have_started_it() {
        let installs = Installs(
            Install::new(r"C:\Tools\Thing", "steamshortcut:1".into(), "Thing")
                .map(Install::only_from_steam)
                .into_iter()
                .collect(),
        );
        assert!(installs.game(r"C:\Tools\Thing\thing.exe", false).is_none());
        assert_eq!(installs.game(r"C:\Tools\Thing\thing.exe", true).unwrap().key, "steamshortcut:1");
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
