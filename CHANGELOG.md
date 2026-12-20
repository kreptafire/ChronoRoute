# Changelog

All notable changes to **ChronoRoute** are documented here. Release tags correspond to standalone builds published by GitHub Actions on `main`.

## `v-20261220-4411e62` — 2026-12-20
### Fixed
- **Dungeon Entry UI Action Blocked (`ADDON_ACTION_FORBIDDEN`):** Added `EventBus:IsCombatLogRestricted()` and skipped `COMBAT_LOG_EVENT_UNFILTERED` registration on WoW 12.x clients (Retail Midnight `>= 120000`, WoW Forever `16001`, or when `issecretvalue` / `C_Secrets` is present). In-dungeon boss tracking continues cleanly via `ENCOUNTER_END`, `BOSS_KILL`, and saved instance lockouts (`UPDATE_INSTANCE_INFO`).
- **Combat Lockdown Anchor Propagation (`ADDON_ACTION_BLOCKED`):** Decoupled `XPBuffBar` (`SecureActionButtonTemplate` rows) to anchor directly to `UIParent` via screen coordinates instead of `TrackerDock`/`POIAlertBar`. Lower alert bars (`DungeonRecommendBar`, `VendorAlertBar`, `ClassTrainerAlertBar`) now anchor below `TrackerDock`/`POIAlertBar` with dynamic `yOffset` clearance.
- **Combat Height & Visibility Deferral:** Deferred protected `SetHeight` / `Show` / `Hide` calls on `TrackerDock` and alert bars during `InCombatLockdown()`, flushing cleanly on `PLAYER_REGEN_ENABLED` while preserving live in-dungeon boss checkmark updates.
- **12.x Secret-Value & Encounter Journal Hardening:** Guarded `DungeonProgress.NormalizeBossName`, `ParseCreatureNpcID`, and EJ encounter reads against secret values, cached EJ boss lists per instance, and skipped `EJ_SelectInstance` while in combat.

### Tests
- Updated Test 180c to explicitly simulate legacy Classic Era (`11507`) for CLEU registration checks and added `[Test 217]` covering CLEU lockdown gating, secret-value guards, `XPBuffBar` anchor decoupling, dynamic `yOffset`, and combat height deferral.

---

## `v-20261220-4e9249e` — 2026-12-20
### Added
- **Precomputed CSR POI + Travel-Point Geodesic Table:** Added `Data/ChronoNav/PoiDistanceTable.lua` (`3,403` nodes, `161,372` pairs × 3 path-safety styles = `484,116` distances, `~826 KB` zlib) for fast lazy `O(log deg)` geodesic lookups in `ChronoNav`.
- **Dynamic Geodesic Hearthstone Guard:** Upgraded Hearthstone deferral across rollout, `PolishOrderWithSOP`, and multi-location GTSP checks (`oLocBefore`/`oLocAfter`), widening the deferral window to achieve `badHS=0` across multi-scale meso simulation.
- **Auto Path Safety Slider:** Added tunable `Auto` / `0–100` slider (`Direct` ↔ `Roads / Avoid Mobs`) that adapts dynamically to player level vs. zone danger.
- **Blue-Dotted In-Progress Objective Overlays:** Promoted in-progress quest objectives onto the map with blue-dotted borders alongside golden active-step borders.
- **3D Indoor & Cave Path Validation:** Added automated indoor/cave validators covering building doorways, tight spiral staircases, open-plan Night Elf buildings, Echo Ridge Mine multi-layer caves, and building wall clearance.
- **Async Time-Sliced `PartialRecalc`:** Prevents frame stutters during partial route recalculations.

### Changed
- **Neural Solver Retrain & Weight Promotion:** Upgraded `tools/ml/train_neural_solver.mjs` with preserved supervised Macro priors, monotonic/orthogonal parameter projection, Bellman 2-hop + Dinkelbach objectives, and a 4-way Lua gate. Promoted **`NewMicro + PrevMacro`** into `Data/ModelWeights.lua` (`-18.7%` travel time, `+31.9%` XP/hr).
- **Deep Production Refactor:** Isolated clean-room `ChronoNav` loading (zero global leaks), added dense-hub NPC visit compaction (Goldshire ping-pong fix), SOP memoization, starter-zone class trainers (`maxLevel=6`), cold-start `discover_fp` pre-filtering, quest-giver names on Crazy Arrow pickups, and excluded unaccepted/locked future chain quests from Area Objectives.

### Fixed
- Fixed cliff-rim 2D portal mis-snapping in `ChronoNav` with Z-coherent `avgPortalZ` + `connectMacroPortalsNearZ` retry (e.g., Un'Goro crater-floor leg fixed from `15,848.6 yd` → `824.7 yd`).
- Fixed multi-scale simulator `badIntraZoneHearthCount` false positives and building/Night Elf wall-cutting regressions.
- Added Tests 195–216 covering quest completion robustness, indoor/cave routing, hub compaction, clean-room isolation, and POI geodesic table parity.

---

## `v-20261219-d2706f0` — 2026-12-19
### Added
- **Unified CNH1 Macro Metric:** Pre-baked `MacroHubTable` and exact walled-city/lift portal vectors; unified `TravelOracle` and `RouteSolver` onto `ChronoNav` CNH1 `G_portal`.
- **Route Breakdown Dropdown & 2nd-Best Toggle:** Clicking `TrackerDock` opens detailed step-by-step route legs with expected ETAs and a button to inspect the 2nd-best route.
- **Retail Nav Bridge & `On`/`Off` Auto Toggle:** Combined Blizzard's Retail routing guidance with ChronoRoute's transport graph and added an `On`/`Off` button next to `Routes` for smart-click-only routing.

### Changed
- **Promoted `ChronoNav` to Default Engine:** Enabled lifts, Top-8 ALT heuristics, post-lift graph, and updated `ModelWeights.lua` achieving 8/8 L60 archetypes in clean 3-way 1–60 simulation.
- Isolated per-character `autoPreset` and wired `Routes` XP/hr and Gold/hr switching.

### Fixed
- Fixed stuck `97%` spinner, `40/40` quest-log deadlock, premature quest-completion detection, nil `invScale` crash in `MapLines:UpdateMapSurface`, and quest-completion `DispatchPlan` / cold-tile decode frame hitches.

---

## `v-20261219-f15a4ce` — 2026-12-19
### Added
- **GitHub Actions Release Workflow:** Automated standalone `ChronoRoute.zip` releases on push to `main`.
- **Max-Level Gold/hr Optimization:** Automatically removes XP references at max level and defaults to Gold/hr, prereq completion, and reputation.
- **In-Dungeon Progress Panel:** Displays `<Dungeon Name>`, `Quests completed: X/Y`, live boss checklist with dead checkmarks, and click-to-open quest breakdown.
- **Auction House Quest-Item Buying:** Optional AH route/buy list showing latest Auctionator gold prices.
- **Passive Bag-Only Repeatables & Filters:** Tracks Scourgestones and bulk drop turn-ins passively, gates cloth donation quests on full bag items in Auto mode, and adds PvP quest filter (default OFF).
- **Quality-of-Life Features:** Crazy Arrow travel icons (flight, boat, hearthstone, teleport), skipped-step manager popup, Skyborne Ley Line routing, clickable map POI & `!` pickup pins (Shift+Click for Leatrix Maps POIs), BtWQuests chain routing, always-on Vendor & Bank bar, Blackmaw Hold rep-gating, and timed-quest deadline routing.

### Fixed
- Fixed taxi layover splicing (e.g., Southshore → Ironforge direct), Deadmines chain prerequisite routing, Stormwind Keep exact coords & anti-replan, live boat/taxi spline recording, zzOLD Riverglades FP purging, Timbermaw/Moonglade loop, and gold circle z-ordering under default `!` pins.

---

## `v0.1.0` — 2026-12-15 to 2026-12-18
- Initial multi-TOC scaffold (`ChronoRoute.toc`, `ChronoRoute_Camelot.toc`, `ChronoRoute_Mainline.toc`, `ChronoRoute_Mists.toc`, `ChronoRoute_Vanilla.toc`).
- Pluggable quest providers (`PrebuiltGraph`, `QuestieDB`, `BtWQuests`, `NativeAPI`), live Quest DAG, and two-level Auto / Target / Dungeon Prep solver.
- Offline prebuilt Forever (`QuestieDB`) and Retail (`BtWQuests`) quest graphs.
- Native Blizzard-styled `TrackerDock` (Edit Mode aware), `XPBuffBar`, `VendorAlertBar`, `ModePanel`, and `RoutePickerPanel`.
- Real-time `WorldMap` / `BattlefieldMap` / `Minimap` route lines, Marching Squares objective contours, co-located multi-kill objective merging, Forward/Back step skip navigation, and route-ordered Objective Tracker & Quest Log sorting.
