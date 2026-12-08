//! Which games are running on this computer, and what each is called (#23).
//!
//! Only the running programs are read: their executable paths, and a
//! Wine program's command line. Nothing here sends anything anywhere; each
//! feature that uses the answer says what it shares, and with whom.
//!
//! A Steam game runs from a library's `steamapps/common/<folder>`, and the
//! library's app manifest names it ([steam]); an Epic game runs from the
//! folder its launcher's manifest gives ([epic], Windows). Other stores'
//! games are matched by file name from a short list ([listed]). The processes
//! come from `sysinfo`, which opens each one once.
//!
//! Discord's list of detectable games was looked at and left out: it is
//! Discord's data, behind terms that forbid taking it.

#[cfg(target_os = "windows")]
mod epic;
mod listed;
mod steam;
mod wine;
#[cfg(target_os = "windows")]
mod windows;

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use sysinfo::{ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

/// A game that is running, and the processes running it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Game {
    /// `steam:<appid>`, `steamdir:<folder>` for a Steam game no manifest
    /// names, `epic:<app>`, or `list:<key>`.
    pub key: String,
    pub name: String,
    pub pids: Vec<u32>,
}

/// What a program was found to be.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Found {
    key: String,
    name: String,
    /// Where its icon can be read from: the executable, and Steam's app id.
    exe: String,
    appid: Option<u32>,
}

struct Seen {
    system: System,
    /// What each process was found to be, by pid, with the executable it had
    /// then: a pid used again by another program is looked at again.
    processes: HashMap<u32, (String, Option<Found>)>,
    /// The last game found under each key, for its icon.
    games: HashMap<String, Found>,
    /// Icons already read, by key; `None` when the game has none.
    icons: HashMap<String, Option<Vec<u8>>>,
    roots: Vec<PathBuf>,
    #[cfg(target_os = "windows")]
    epic: epic::Installed,
}

/// How long the list of Steam installs and Epic's games is trusted before it
/// is read again for a new process, so a game installed while Rift runs is
/// found without reading them for every program started.
const STALE: Duration = Duration::from_secs(60);

static SEEN: Mutex<Option<(Seen, Instant)>> = Mutex::new(None);

/// The games running now, the most recently started first (by its newest
/// process). Each new process is looked at once; after that a scan reads only
/// the list of processes.
pub(crate) fn running() -> Vec<Game> {
    let mut guard = SEEN.lock().unwrap_or_else(|e| e.into_inner());
    let Some((seen, read_at)) = seen(&mut guard) else {
        return Vec::new();
    };
    if read_at.elapsed() > STALE {
        seen.roots = steam::roots();
        #[cfg(target_os = "windows")]
        {
            seen.epic = epic::Installed::read();
        }
        *read_at = Instant::now();
    }

    let mut kind = ProcessRefreshKind::nothing().with_exe(UpdateKind::OnlyIfNotSet);
    if cfg!(not(target_os = "windows")) {
        kind = kind.with_cmd(UpdateKind::OnlyIfNotSet);
    }
    seen.system
        .refresh_processes_specifics(ProcessesToUpdate::All, true, kind);

    let mut alive = HashSet::new();
    let mut fresh = Vec::new();
    for (pid, process) in seen.system.processes() {
        let pid = pid.as_u32();
        alive.insert(pid);
        let exe = match process.exe() {
            Some(exe) => exe.to_string_lossy().into_owned(),
            // A process with more rights than Rift's will not say where it
            // runs from; its name still finds a listed game.
            None => process.name().to_string_lossy().into_owned(),
        };
        let known = seen
            .processes
            .get(&pid)
            .is_some_and(|(before, _)| *before == exe);
        if !known {
            let mut paths = vec![exe.clone()];
            if wine::is_wine(&exe) {
                let program = process.cmd().first().map(|arg| arg.to_string_lossy());
                paths.extend(program.and_then(|program| wine::windows_program(&program)));
            }
            fresh.push((pid, exe, paths));
        }
    }
    seen.processes.retain(|pid, _| alive.contains(pid));
    for (pid, exe, paths) in fresh {
        let found = paths.iter().find_map(|path| identify(path, seen));
        seen.processes.insert(pid, (exe, found));
    }
    gather(seen)
}

/// The games among the processes, each with all of its processes.
fn gather(seen: &mut Seen) -> Vec<Game> {
    let mut found: Vec<(u32, &Found)> = seen
        .processes
        .iter()
        .filter_map(|(pid, (_, found))| found.as_ref().map(|found| (*pid, found)))
        .collect();
    found.sort_by_key(|(pid, _)| *pid);
    let mut games: Vec<Game> = Vec::new();
    let mut newest: HashMap<String, u32> = HashMap::new();
    for (pid, found) in found {
        newest.insert(found.key.clone(), pid);
        match games.iter_mut().find(|game| game.key == found.key) {
            Some(game) => game.pids.push(pid),
            None => {
                games.push(Game {
                    key: found.key.clone(),
                    name: found.name.clone(),
                    pids: vec![pid],
                });
                seen.games.insert(found.key.clone(), found.clone());
            }
        }
    }
    // A pid says little about when a process started on Windows, but a game
    // started after another one is newer than all of its processes almost
    // always, and two games at once are rare.
    games.sort_by_key(|game| std::cmp::Reverse(newest.get(&game.key).copied()));
    games
}

/// The icon of the game last found under `key`, JPEG or PNG, read once.
pub(crate) fn icon(key: &str) -> Option<Vec<u8>> {
    let mut guard = SEEN.lock().unwrap_or_else(|e| e.into_inner());
    let (seen, _) = seen(&mut guard)?;
    if let Some(icon) = seen.icons.get(key) {
        return icon.clone();
    }
    let found = seen.games.get(key)?.clone();
    let icon = read_icon(&found, &seen.roots);
    seen.icons.insert(key.to_string(), icon.clone());
    icon
}

fn seen(guard: &mut Option<(Seen, Instant)>) -> Option<&mut (Seen, Instant)> {
    if guard.is_none() {
        let system = System::new().ok()?;
        *guard = Some((
            Seen {
                system,
                processes: HashMap::new(),
                games: HashMap::new(),
                icons: HashMap::new(),
                roots: steam::roots(),
                #[cfg(target_os = "windows")]
                epic: epic::Installed::read(),
            },
            Instant::now(),
        ));
    }
    guard.as_mut()
}

/// On Windows the program's own icon, sharper than Steam's small copy; else
/// Steam's.
fn read_icon(found: &Found, roots: &[PathBuf]) -> Option<Vec<u8>> {
    #[cfg(target_os = "windows")]
    if let Some(png) = windows::exe_icon(&found.exe) {
        return Some(png);
    }
    let _ = &found.exe;
    found.appid.and_then(|appid| steam::icon(appid, roots))
}

/// Which game, if any, the program at `path` is.
fn identify(path: &str, seen: &Seen) -> Option<Found> {
    #[cfg(target_os = "windows")]
    if let Some((app, name)) = seen.epic.game(path) {
        return Some(Found {
            key: format!("epic:{app}"),
            name,
            exe: path.to_string(),
            appid: None,
        });
    }
    identify_in(path, &seen.roots)
}

/// [identify] for Steam and the list alone.
fn identify_in(path: &str, roots: &[PathBuf]) -> Option<Found> {
    if let Some((library, folder)) = steam::in_library(path) {
        if steam::is_tool_folder(&folder) {
            return None;
        }
        let game = steam::game(&library, &folder, roots);
        if game.appid.is_some_and(steam::is_not_a_game) {
            return None;
        }
        let key = match game.appid {
            Some(appid) => format!("steam:{appid}"),
            None => format!("steamdir:{}", folder.to_lowercase()),
        };
        return Some(Found {
            key,
            name: game.name,
            exe: path.to_string(),
            appid: game.appid,
        });
    }
    listed::game(path).map(|(key, name)| Found {
        key: format!("list:{key}"),
        name: name.to_string(),
        exe: path.to_string(),
        appid: None,
    })
}

#[cfg(test)]
mod live_test;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn proton_is_not_the_game_it_runs() {
        assert_eq!(
            identify_in(
                "/home/u/.local/share/Steam/steamapps/common/Proton 9.0/files/bin/wine64-preloader",
                &[]
            ),
            None
        );
    }

    #[test]
    fn a_steam_game_with_no_manifest_is_named_by_its_folder() {
        let found = identify_in("/nowhere/steamapps/common/Some Game/bin/game", &[]).unwrap();
        assert_eq!(found.key, "steamdir:some game");
        assert_eq!(found.name, "Some Game");
    }

    #[test]
    fn a_listed_game_is_found_by_file_name() {
        let found = identify_in(r"C:\Games\Roblox\RobloxPlayerBeta.exe", &[]).unwrap();
        assert_eq!(found.key, "list:roblox");
        assert_eq!(found.name, "Roblox");
    }

    #[test]
    fn a_browser_is_no_game() {
        assert_eq!(identify_in("/usr/lib/chromium/chromium", &[]), None);
    }
}
