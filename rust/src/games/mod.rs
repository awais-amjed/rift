//! Which games are running on this computer, and what each is called (#23).
//!
//! What is read: the running programs (their executable paths, and a Wine
//! program's command line), and what Steam and the other launchers record
//! about the games they installed. Nothing here sends anything anywhere; each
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
//! processes come from `sysinfo`; a new one is looked at once.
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
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use sysinfo::{Pid, ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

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
    /// then: a pid used again by another program is looked at again. And
    /// when it started, in seconds.
    processes: HashMap<u32, (String, u64, Option<Found>)>,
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

/// The games running now, the most recently started first (by when its
/// first process started). Each new process is looked at once; after that a
/// scan reads only the list of processes.
pub(crate) fn running() -> Vec<Game> {
    let mut guard = SEEN.lock().unwrap_or_else(|e| e.into_inner());
    let Some((seen, read_at)) = seen(&mut guard) else {
        return Vec::new();
    };
    // On Linux and the Mac a process can become another program and keep its
    // pid (`exec`, which launch scripts end with), so where it runs from is
    // read every scan there, one link per process (8.8 → 8.9 ms a scan for
    // 443 processes, Dec 8 2026). A Windows process never changes program,
    // and reading its path there means opening it, so once is enough.
    let kind = if cfg!(target_os = "windows") {
        ProcessRefreshKind::nothing().with_exe(UpdateKind::OnlyIfNotSet)
    } else {
        ProcessRefreshKind::nothing()
            .with_exe(UpdateKind::Always)
            .with_cmd(UpdateKind::OnlyIfNotSet)
    };
    seen.system
        .refresh_processes_specifics(ProcessesToUpdate::All, true, kind);
    // The command line is read once: every scan would cost another 2.6 ms.
    // A process that has just become Wine's loader names its program there,
    // so its own is read again.
    let became_wine: Vec<Pid> = seen
        .system
        .processes()
        .iter()
        .filter(|(pid, process)| {
            let exe = exe_path(process.exe()).unwrap_or_default();
            wine::is_wine(&exe)
                && seen
                    .processes
                    .get(&pid.as_u32())
                    .is_some_and(|(before, _, _)| *before != exe)
        })
        .map(|(pid, _)| *pid)
        .collect();
    if !became_wine.is_empty() {
        seen.system.refresh_processes_specifics(
            ProcessesToUpdate::Some(&became_wine),
            false,
            ProcessRefreshKind::nothing().with_cmd(UpdateKind::Always),
        );
    }

    let mut alive = HashSet::new();
    let mut fresh = Vec::new();
    for (pid, process) in seen.system.processes() {
        let pid = pid.as_u32();
        alive.insert(pid);
        let path = exe_path(process.exe());
        // A process with more rights than Rift's will not say where it runs
        // from; its name still finds a listed game.
        let exe = path
            .clone()
            .unwrap_or_else(|| process.name().to_string_lossy().into_owned());
        let known = seen
            .processes
            .get(&pid)
            .is_some_and(|(before, _, _)| *before == exe);
        if !known {
            let mut paths = Vec::new();
            #[cfg(target_os = "windows")]
            if path.is_none() {
                paths.extend(windows::image_path(pid));
            }
            paths.push(exe.clone());
            if wine::is_wine(&exe) {
                let cmd: Vec<String> =
                    process.cmd().iter().map(|arg| arg.to_string_lossy().into_owned()).collect();
                if let Some(program) = wine::program_arg(&cmd) {
                    // Off `Z:` the path is the prefix's: where Wine mapped it
                    // from finds the folder a launcher recorded.
                    #[cfg(target_os = "linux")]
                    paths.extend(wine::linux_path(pid, program));
                    paths.extend(wine::windows_program(program));
                }
            }
            let parents = std::iter::successors(process.parent(), |parent| {
                seen.system.process(*parent).and_then(|process| process.parent())
            })
            .take(32)
            .filter_map(|parent| seen.system.process(parent))
            .map(|parent| parent.name().to_string_lossy().into_owned())
            .collect::<Vec<_>>();
            let from_steam = started_by_steam(parents.iter().map(String::as_str));
            fresh.push((pid, exe, process.start_time(), paths, from_steam));
        }
    }
    seen.processes.retain(|pid, _| alive.contains(pid));
    if !fresh.is_empty() && read_at.elapsed() > STALE {
        seen.roots = steam::roots();
        seen.installs = launcher_installs(&seen.roots);
        *read_at = Instant::now();
    }
    for (pid, exe, start, paths, from_steam) in fresh {
        let found = paths.iter().find_map(|path| identify(path, from_steam, seen));
        seen.processes.insert(pid, (exe, start, found));
    }
    gather(seen)
}

/// Drops every process and game the scans kept ([running] reads them all
/// again next time).
pub(crate) fn forget() {
    *SEEN.lock().unwrap_or_else(|e| e.into_inner()) = None;
}

/// A process's executable path; none when it gave an empty one, as
/// `sysinfo` does on Windows for a process it may not read.
fn exe_path(exe: Option<&Path>) -> Option<String> {
    exe.map(|exe| exe.to_string_lossy().into_owned())
        .filter(|exe| !exe.is_empty())
}

/// Whether Steam started a process, from the names of its parents, nearest
/// first: Steam itself, or on Linux its `reaper`, which every game it starts
/// runs under.
fn started_by_steam<'a>(mut parents: impl Iterator<Item = &'a str>) -> bool {
    parents.any(|name| matches!(name.to_ascii_lowercase().as_str(), "steam" | "steam.exe" | "reaper"))
}

/// The games among the processes, each with all of its processes.
fn gather(seen: &mut Seen) -> Vec<Game> {
    let found: Vec<(u32, u64, &Found)> = seen
        .processes
        .iter()
        .filter_map(|(pid, (_, start, found))| found.as_ref().map(|found| (*pid, *start, found)))
        .collect();
    let games = order(&found);
    for (key, found) in first_processes(&found) {
        seen.games.insert(key.to_string(), found.clone());
    }
    games
}

/// Each game's first process, which its icon is read from: the program it
/// started as, not a helper it started after (a crash reporter, a launcher's
/// updater). Started in the same second, the lower pid, so the answer never
/// hangs on the order of a map.
fn first_processes<'a>(found: &[(u32, u64, &'a Found)]) -> HashMap<&'a str, &'a Found> {
    let mut first: HashMap<&str, (u64, u32, &Found)> = HashMap::new();
    for &(pid, start, found) in found {
        let entry = first.entry(found.key.as_str()).or_insert((start, pid, found));
        if (start, pid) < (entry.0, entry.1) {
            *entry = (start, pid, found);
        }
    }
    first.into_iter().map(|(key, (_, _, found))| (key, found)).collect()
}

/// The games among `(pid, started, found)`, the one started last first: by
/// when each game's first process started, since a game's helpers start
/// after it, and pids say nothing of order on Windows.
fn order(found: &[(u32, u64, &Found)]) -> Vec<Game> {
    let mut games: Vec<(u64, Game)> = Vec::new();
    for (pid, start, found) in found {
        match games.iter_mut().find(|(_, game)| game.key == found.key) {
            Some((first, game)) => {
                *first = (*first).min(*start);
                game.pids.push(*pid);
            }
            None => games.push((
                *start,
                Game {
                    key: found.key.clone(),
                    name: found.name.clone(),
                    pids: vec![*pid],
                },
            )),
        }
    }
    for (_, game) in &mut games {
        game.pids.sort_unstable();
    }
    games.sort_by(|(a, x), (b, y)| b.cmp(a).then_with(|| y.pids.last().cmp(&x.pids.last())));
    games.into_iter().map(|(_, game)| game).collect()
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

/// Which game, if any, the program at `path` is; `from_steam`, whether
/// Steam started it.
fn identify(path: &str, from_steam: bool, seen: &Seen) -> Option<Found> {
    identify_in(path, &seen.roots, &seen.installs, from_steam)
}

/// [identify], given the Steam installs and the other launchers' games. Steam
/// first: its folder rule is exact, and a Steam game is in no other list.
fn identify_in(
    path: &str,
    roots: &[PathBuf],
    installs: &installs::Installs,
    from_steam: bool,
) -> Option<Found> {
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
    if let Some(install) = installs.game(path, from_steam) {
        // A Steam game reached through a link keeps Steam's icon.
        let appid = install.key.strip_prefix("steam:").and_then(|id| id.parse().ok());
        return Some(found(install.key.clone(), install.name.clone(), appid));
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
    let mut all = shortcuts::installs(roots);
    all.extend(steam::linked_installs(roots));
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
        let found = identify_in(r"C:\Games\Witcher 3\bin\witcher3.exe", &[], &installs, false).unwrap();
        assert_eq!((found.key.as_str(), found.name.as_str()), ("gog:1", "The Witcher 3"));
    }

    #[test]
    fn proton_is_not_the_game_it_runs() {
        assert_eq!(
            identify_in(
                "/home/u/.local/share/Steam/steamapps/common/Proton 9.0/files/bin/wine64-preloader",
                &[],
                &none(),
                false
            ),
            None
        );
    }

    #[test]
    fn a_steam_game_with_no_manifest_is_named_by_its_folder() {
        let found = identify_in("/nowhere/steamapps/common/Some Game/bin/game", &[], &none(), false).unwrap();
        assert_eq!(found.key, "steamdir:some game");
        assert_eq!(found.name, "Some Game");
    }

    #[test]
    fn a_listed_game_is_found_by_file_name() {
        let found = identify_in(r"C:\Games\Roblox\RobloxPlayerBeta.exe", &[], &none(), false).unwrap();
        assert_eq!(found.key, "list:roblox");
        assert_eq!(found.name, "Roblox");
    }

    fn found(key: &str) -> Found {
        Found { key: key.into(), name: key.into(), exe: String::new(), appid: None }
    }

    #[test]
    fn the_game_started_last_comes_first_whatever_its_pids() {
        let (a, b) = (found("steam:730"), found("list:roblox"));
        // A started first, at 100, and a helper of its started later with a
        // low pid; B started in between with a pid between A's.
        let games = order(&[(900, 100, &a), (50, 300, &a), (500, 200, &b)]);
        let keys: Vec<&str> = games.iter().map(|game| game.key.as_str()).collect();
        assert_eq!(keys, ["list:roblox", "steam:730"]);
        assert_eq!(games[1].pids, [50, 900]);
    }

    #[test]
    fn a_games_icon_comes_from_its_first_process() {
        let main = Found { exe: "/g/game".into(), ..found("steam:730") };
        let helper = Found { exe: "/g/crashhandler".into(), ..found("steam:730") };
        // The helper has the lower pid but started after the game.
        let first = first_processes(&[(50, 300, &helper), (900, 100, &main)]);
        assert_eq!(first.get("steam:730").map(|f| f.exe.as_str()), Some("/g/game"));
        // Started in the same second: the lower pid, whatever the order given.
        let first = first_processes(&[(900, 100, &main), (50, 100, &helper)]);
        assert_eq!(first.get("steam:730").map(|f| f.exe.as_str()), Some("/g/crashhandler"));
    }

    #[test]
    fn an_empty_executable_path_is_none() {
        assert_eq!(exe_path(Some(std::path::Path::new(""))), None);
        assert_eq!(exe_path(None), None);
        assert_eq!(exe_path(Some(std::path::Path::new("/a/b"))).as_deref(), Some("/a/b"));
    }

    #[test]
    fn started_by_steam_is_read_from_the_parents() {
        assert!(started_by_steam(["wine64-preloader", "reaper", "steam"].into_iter()));
        assert!(started_by_steam(["Game.exe", "steam.exe", "explorer.exe"].into_iter()));
        assert!(!started_by_steam(["chrome", "gnome-shell", "systemd"].into_iter()));
    }

    #[test]
    fn a_game_added_to_steam_counts_only_when_steam_started_it() {
        let installs = installs::Installs(
            installs::Install::new(r"C:\Apps\Chrome", "steamshortcut:9".into(), "Chrome")
                .map(installs::Install::only_from_steam)
                .into_iter()
                .collect(),
        );
        assert_eq!(identify_in(r"C:\Apps\Chrome\chrome.exe", &[], &installs, false), None);
        assert!(identify_in(r"C:\Apps\Chrome\chrome.exe", &[], &installs, true).is_some());
    }

    #[test]
    fn a_browser_is_no_game() {
        assert_eq!(identify_in("/usr/lib/chromium/chromium", &[], &none(), false), None);
    }
}
