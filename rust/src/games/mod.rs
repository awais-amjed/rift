//! Which games are running on this computer, and what each is called (#23).
//!
//! Only the running programs are read: their executable paths, and a
//! Wine program's command line. Nothing here sends anything anywhere; each
//! feature that uses the answer says what it shares, and with whom.
//!
//! A Steam game runs from a library's `steamapps/common/<folder>`, and the
//! library's app manifest names it ([steam]). Other launchers record each
//! game's folder and name too ([installs]): Epic's manifests ([epic]) and
//! Windows' list of installed programs for GOG, Battle.net, Ubisoft, EA,
//! Riot, Rockstar and Amazon ([uninstall]) on Windows, Heroic's lists on
//! Linux, a GOG game's own info file under Wine ([heroic]), and games added
//! to Steam by hand ([shortcuts]). The Xbox app's games are found by their
//! folder, as Steam's are ([xbox]). A few games no launcher
//! records are matched by file name from a short list ([listed]). The
//! processes come from `sysinfo`, which opens each one once.
//!
//! Discord's list of detectable games was looked at and left out: it is
//! Discord's data, behind terms that forbid taking it.

// CS2 has no Mac version.
#[cfg(not(target_os = "macos"))]
pub(crate) mod cs2;
mod epic;
mod heroic;
mod installs;
mod listed;
mod shortcuts;
mod steam;
mod uninstall;
mod wine;
mod xbox;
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
    /// names, `<launcher>:<id>` for another launcher's (`epic:Sugar`,
    /// `gog:1207664663`, `battlenet:prometheus`), or `list:<key>`.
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
    installs: installs::Installs,
}

/// How long the Steam installs and other launchers' games are trusted before
/// they are read again for a new process, so a game installed while Rift
/// runs is found without reading them for every program started.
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
    if !fresh.is_empty() && read_at.elapsed() > STALE {
        seen.roots = steam::roots();
        seen.installs = launcher_installs(&seen.roots);
        *read_at = Instant::now();
    }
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
        let roots = steam::roots();
        *guard = Some((
            Seen {
                system,
                processes: HashMap::new(),
                games: HashMap::new(),
                icons: HashMap::new(),
                installs: launcher_installs(&roots),
                roots,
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
    identify_in(path, &seen.roots, &seen.installs)
}

/// [identify], given the Steam installs and the other launchers' games. Steam
/// first: its folder rule is exact, and a Steam game is in no other list.
fn identify_in(path: &str, roots: &[PathBuf], installs: &installs::Installs) -> Option<Found> {
    let found = |key: String, name: String, appid: Option<u32>| Found {
        key,
        name,
        exe: path.to_string(),
        appid,
    };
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
        return Some(found(key, game.name, game.appid));
    }
    if let Some((key, name)) = xbox::game(path) {
        return Some(found(key, name, None));
    }
    if let Some(install) = installs.game(path) {
        return Some(found(install.key.clone(), install.name.clone(), None));
    }
    // A Windows program under Wine, from GOG however it was installed.
    if cfg!(not(target_os = "windows")) && path.to_ascii_lowercase().ends_with(".exe") {
        if let Some((key, name)) = heroic::gog_above(path) {
            return Some(found(key, name, None));
        }
    }
    listed::game(path).map(|(key, name)| found(format!("list:{key}"), name.to_string(), None))
}

/// Every game another launcher than Steam has installed here.
fn launcher_installs(roots: &[PathBuf]) -> installs::Installs {
    #[cfg_attr(not(any(target_os = "windows", target_os = "linux")), allow(unused_mut))]
    let mut all = shortcuts::installs(roots);
    #[cfg(target_os = "windows")]
    {
        all.extend(epic::installs());
        all.extend(uninstall::installs());
    }
    #[cfg(target_os = "linux")]
    all.extend(heroic::installs());
    installs::Installs(all)
}

#[cfg(test)]
mod live_test;

#[cfg(test)]
mod tests {
    use super::*;

    fn none() -> installs::Installs {
        installs::Installs::default()
    }

    #[test]
    fn a_launchers_game_is_found_by_its_folder() {
        let installs = installs::Installs(
            installs::Install::new(r"C:\Games\Witcher 3", "gog:1".into(), "The Witcher 3")
                .into_iter()
                .collect(),
        );
        let found = identify_in(r"C:\Games\Witcher 3\bin\witcher3.exe", &[], &installs).unwrap();
        assert_eq!((found.key.as_str(), found.name.as_str()), ("gog:1", "The Witcher 3"));
    }

    #[test]
    fn proton_is_not_the_game_it_runs() {
        assert_eq!(
            identify_in(
                "/home/u/.local/share/Steam/steamapps/common/Proton 9.0/files/bin/wine64-preloader",
                &[],
                &none()
            ),
            None
        );
    }

    #[test]
    fn a_steam_game_with_no_manifest_is_named_by_its_folder() {
        let found = identify_in("/nowhere/steamapps/common/Some Game/bin/game", &[], &none()).unwrap();
        assert_eq!(found.key, "steamdir:some game");
        assert_eq!(found.name, "Some Game");
    }

    #[test]
    fn a_listed_game_is_found_by_file_name() {
        let found = identify_in(r"C:\Games\Roblox\RobloxPlayerBeta.exe", &[], &none()).unwrap();
        assert_eq!(found.key, "list:roblox");
        assert_eq!(found.name, "Roblox");
    }

    #[test]
    fn a_browser_is_no_game() {
        assert_eq!(identify_in("/usr/lib/chromium/chromium", &[], &none()), None);
    }
}
