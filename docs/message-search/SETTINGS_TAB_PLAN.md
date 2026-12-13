# Search settings tab — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (native). Steps use checkbox (`- [ ]`) syntax.

> **Since Dec 13 2026** nothing applies until Save (or Enter): a pick, a segment or a typed number only changes a draft. Where this plan says the box applies on blur or a pick fires at once, `SETTINGS_TAB.md` is current.

**Goal:** Search gets its own Settings tab, keeps any number of messages (50–100,000) or everything, and lists each server's search status.

**Architecture:** `SearchLevel` turns from an enum into a small value class with the same name, field and JSON key. The index gains a per-scope message count; a pure function turns servers, counts and support answers into rows. The tab is a new `SearchContent` built from the old section's parts.

**Tech Stack:** Flutter, flutter_bloc, the search index (sqlite3mc on its isolate).

**Spec:** `docs/message-search/SETTINGS_TAB.md`

## Global Constraints

- Count bounds: 50 minimum, 100,000 maximum; clamp, never refuse.
- Legacy JSON: `fifty`→50, `thousand`→1000, `twoThousand`→2000, `everything`→all; null/unknown→50.
- Saved as an int, or the string `everything`.
- Quick picks: 50, 500, 1,000, 5,000.
- The number box applies on submit or focus loss only.
- No Search tab on the web (`kIsWeb`).
- No size set at a call site (`AppText` tokens only); colours via `context.theme` / `CustomColors`.

## Review Focus

- Typing a number: no level change until Enter/blur (a trim per keystroke would delete history).
- A saved state from a development build (`"searchLevel":"thousand"`) must read as 1,000.
- A server answering for its server scope only: the status reads the server scope (as today).
- Phone width: the number row and quick picks wrap, nothing overflows.
- The servers list with no servers at all: the section says so rather than an empty box.

---

### Task 1: SearchLevel as a value

**Files:** Modify `lib/data/enums/search_level.dart` (move to `lib/data/classes/search_level.dart`), `lib/logic/cubits/app/app_state.dart`, `app_cubit.g.dart` (regenerate), `search_estimate.dart`, `search_level_row.dart` (removed in Task 4), `search_listener.dart`; Test: `test/search_level_test.dart`.

**Produces:** `class SearchLevel extends Equatable { final int? keep; const SearchLevel.everything(); factory SearchLevel.newest(int n) /* clamped */; static const fifty; static const min = 50, max = 100000; static SearchLevel fromJson(Object?); Object toJson(); String get label; }`

- [ ] Tests: legacy strings map; int round-trip through `AppState.toJson/fromJson`; `newest(10).keep == 50`, `newest(200000).keep == 100000`; unknown/null → 50; everything round-trips; estimate tests keep passing with `SearchLevel.newest(1000)`.
- [ ] Run, see them fail; implement; regenerate `.g.dart`; run green; commit.

### Task 2: Messages per scope

**Files:** `search_store.dart` (`Map<String, int> countsByScope()`), `search_index.dart` (`Future<Map<String, int>> countsByScope()`); Test: `test/search_level_test.dart`.

- [ ] Test: two scopes with 3 and 2 messages → `{'s1': 3, 's2': 2}`; empty index → `{}`.
- [ ] Fail, implement (`SELECT c.scope, count(*) FROM messages m JOIN conversations c ON m.conversation = c.id GROUP BY c.scope`), green, commit.

### Task 3: Server rows

**Files:** Create `lib/logic/services/search/search_overview.dart`; Test: `test/search_overview_test.dart`.

**Produces:** `enum SearchServerState { needsUpdate, notChecked, searchable }`; `class SearchServerRow { final Server? server; /* null = Direct messages */ final SearchServerState state; final int messages; }`; `SearchOverview.rows({required List<Server> servers, required Map<String,int> counts, required Map<String,bool?> answers, required bool? central}) → List<SearchServerRow>` (answers keyed by server scope; null = never asked); `SearchOverview.read(servers)` async, reading the index and `SearchSupport`.

- [ ] Tests: needs-update first, then not checked, then searchable, each in list order; a server's count sums its server and server-DM scopes; Direct messages row only when central answered, with central's count.
- [ ] Fail, implement, green, commit.

### Task 4: The Search tab

**Files:** `settings_tab.dart` (add `search` after `activity`, `available` excludes it on web, label 'Search', `Icons.search_rounded`), `settings_screen.dart` (switch), `mobile_settings_list.dart` (row: 'How much is kept, servers to update'), `general_content.dart` (drop `SearchSection`); create `search/search_content.dart`, `search/widgets/search_keep_control.dart`, `search/widgets/search_server_list.dart` (+ row file); delete `search_section.dart`, `search_level_row.dart`. Tests: `test/search_settings_test.dart`, `test/settings_sidebar_test.dart` if it counts tabs.

- [ ] Tests (widget, keep control alone and the list alone): typing "5000" fires nothing until submit, then `newest(5000)`; "10" + submit → 50; a quick pick fires at once; Everything fires `everything()`; the estimate follows the typed value; the list shows "Needs an update" row first and the chip "1 needs an update"; no servers → a line saying so; at 360 wide nothing overflows.
- [ ] Fail, implement, green, analyze, full suite, commit with docs (`DESIGN.md` *What gets indexed*, `ARCHITECTURE.md` level line).

### Task 5: Drive it

- [ ] Linux (Cara's debug client): the tab, a typed number, a quick pick, Everything, the servers list with Rift Test searchable. Phone: the tab at phone width.
- [ ] TESTING.md row 29 and MANUAL_TESTING.md; commit.
- [ ] Fable review of the branch range, then fixes.
