//! The game being played on this computer (#23): which one, and its icon.
//! Reading it only looks at the running programs; it sends nothing.

/// A game running now.
pub struct RunningGame {
    /// What Rift knows the game by, the same on every computer for a Steam
    /// game (`steam:730`), or a listed one (`list:valorant`).
    pub key: String,
    /// Its name as its store gives it ("Counter-Strike 2").
    pub name: String,
    /// The processes running it.
    pub pids: Vec<u32>,
}

/// The games running now, the most recently started first; usually one or
/// none. A first call reads every process, which takes a moment; after
/// that only new ones are looked at. Windows, Linux and the Mac; on a phone
/// none.
pub fn running_games() -> Vec<RunningGame> {
    #[cfg(desktop)]
    {
        crate::games::running()
            .into_iter()
            .map(|game| RunningGame {
                key: game.key,
                name: game.name,
                pids: game.pids,
            })
            .collect()
    }
    #[cfg(not(desktop))]
    {
        Vec::new()
    }
}

/// The icon of a game [running_games] found, as PNG or JPEG bytes; null if
/// it has none. Read once per game.
pub fn running_game_icon(key: String) -> Option<Vec<u8>> {
    #[cfg(desktop)]
    {
        crate::games::icon(&key)
    }
    #[cfg(not(desktop))]
    {
        drop(key);
        None
    }
}

/// Lets go of what the scans kept, once nothing looks any more. On Windows
/// that is a handle to every process that ran at the last scan, which kept
/// each one's record alive in Windows after it ended, until the next call.
/// The next [running_games] reads every process again.
pub fn forget_running_games() {
    #[cfg(desktop)]
    crate::games::forget();
}

/// CS2's `cfg` folder, where its Game State Integration files go, if CS2 is
/// installed through Steam here; null otherwise, and always on the Mac and
/// phones, which CS2 does not run on.
pub fn cs2_config_folder() -> Option<String> {
    #[cfg(all(desktop, not(target_os = "macos")))]
    {
        crate::games::cs2::config_folder().map(|path| path.to_string_lossy().into_owned())
    }
    #[cfg(not(all(desktop, not(target_os = "macos"))))]
    {
        None
    }
}
