//! Running games found on this very computer. Not run by default:
//! `cargo test --release games_live -- --ignored --nocapture --test-threads=1`.

use super::*;

/// Prints whatever games run now, with the size of each icon: start one
/// first (CS2 from Steam, or a listed game).
#[test]
#[ignore]
fn games_live_print_what_runs() {
    let first = std::time::Instant::now();
    let games = running();
    let first = first.elapsed();
    let again = std::time::Instant::now();
    running();
    println!("first scan {first:?}, next {:?}", again.elapsed());
    for game in &games {
        let icon = icon(&game.key).map(|bytes| bytes.len());
        println!("{} \"{}\" pids {:?} icon {:?} bytes", game.key, game.name, game.pids, icon);
    }
    if games.is_empty() {
        println!("no game is running");
    }
}

/// A program started from a made-up Steam library is found under the name
/// its manifest gives, and is gone once it exits.
#[cfg(target_os = "linux")]
#[test]
#[ignore]
fn games_live_a_program_in_a_library_is_its_game() {
    let library = std::env::temp_dir().join(format!("rift-games-live-{}", std::process::id()));
    let folder = library.join("steamapps/common/Fake Game/bin");
    std::fs::create_dir_all(&folder).unwrap();
    std::fs::write(
        library.join("steamapps/appmanifest_4000001.acf"),
        "\"AppState\"\n{\n\t\"appid\"\t\t\"4000001\"\n\t\"name\"\t\t\"A Fake Game\"\n\t\"installdir\"\t\t\"Fake Game\"\n}\n",
    )
    .unwrap();
    let program = folder.join("fakegame");
    std::fs::copy("/usr/bin/sleep", &program).unwrap();
    let mut child = std::process::Command::new(&program).arg("30").spawn().unwrap();
    std::thread::sleep(std::time::Duration::from_millis(200));

    let while_running = running();
    child.kill().unwrap();
    child.wait().unwrap();
    let after = running();
    std::fs::remove_dir_all(&library).unwrap();

    let game = while_running
        .iter()
        .find(|game| game.key == "steam:4000001")
        .expect("the program was not found");
    assert_eq!(game.name, "A Fake Game");
    assert_eq!(game.pids, vec![child.id()]);
    assert!(after.iter().all(|game| game.key != "steam:4000001"));
}

/// A launch script that replaces itself with the game (`exec`) keeps its pid:
/// the program it became is found all the same.
#[cfg(target_os = "linux")]
#[test]
#[ignore]
fn games_live_a_script_that_becomes_the_game_is_found() {
    let library = std::env::temp_dir().join(format!("rift-games-exec-{}", std::process::id()));
    let folder = library.join("steamapps/common/Exec Game");
    std::fs::create_dir_all(&folder).unwrap();
    std::fs::write(
        library.join("steamapps/appmanifest_4000002.acf"),
        "\"AppState\"\n{\n\t\"appid\"\t\t\"4000002\"\n\t\"name\"\t\t\"An Exec Game\"\n\t\"installdir\"\t\t\"Exec Game\"\n}\n",
    )
    .unwrap();
    let program = folder.join("execgame");
    std::fs::copy("/usr/bin/sleep", &program).unwrap();
    let script = format!("sleep 0.6; exec '{}' 30", program.display());
    let mut child = std::process::Command::new("/bin/sh").arg("-c").arg(&script).spawn().unwrap();
    std::thread::sleep(std::time::Duration::from_millis(200));

    let before = running();
    std::thread::sleep(std::time::Duration::from_millis(900));
    let after = running();
    child.kill().unwrap();
    child.wait().unwrap();
    std::fs::remove_dir_all(&library).unwrap();

    assert!(before.iter().all(|game| game.key != "steam:4000002"));
    let game = after
        .iter()
        .find(|game| game.key == "steam:4000002")
        .expect("the script's new program was not found");
    assert_eq!(game.pids, vec![child.id()]);
}
