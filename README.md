# ChronoRoute

Live quest-graph & multi-modal route optimizer for World of Warcraft with clean-room 3D navmesh pathfinding (`ChronoNav`), ML-tuned XP/hr and Gold/hr routing, Dungeon Prep chain tracing, and multi-client support across **WoW Forever**, **Classic Era / Progression**, and **Retail (Midnight)**.

## Key Features

### Live Quest-Graph & Multi-Modal Solver
- **Dynamic Planning Modes:** Full Auto (**XP/hr** leveling while under max level, automatically switching to **Gold/hr** at max level), **Reputation Farming**, **Completionist**, **Turn In All Completed**, **Target Mode** (focus specific quests), **Dungeon Prep** (traces full prerequisite chains), and **On/Off Smart-Click Mode** (disable full Auto while still smart-routing clicked map pins and quests).
- **Neural-Tuned Cost Model:** Two-level macro/micro solver with hub DP compaction (eliminates NPC back-and-forth ping-pong in dense hubs like Goldshire), SOP memoization, and decoupled ML-tuned weights (`Data/ModelWeights.lua`).
- **Smart Quest Filtering:** Automatic gates for cloth donations and passive bag-only repeatable turn-ins (e.g., Scourgestones/bulk drops), optional PvP quest toggle (default OFF), gray non-prereq exclusion, and unaccepted/locked future chain filtering in Area Objectives.

### Clean-Room `ChronoNav` 3D Navmesh Engine
- **1024×1024 Tile Navmesh:** Built from the ground up with no external routing-library licensing restrictions; supports indoor/outdoor doorway routing, tight spiral staircases, multi-layer caves (e.g., Echo Ridge Mine), open-plan buildings (e.g., Night Elf architecture), lifts, and building wall clearance.
- **Unified CNH1 Macro Graph & Precomputed Geodesics:** Combines `G_portal` walled-city/lift vectors with a precomputed CSR POI + travel-point geodesic distance table (`Data/ChronoNav/PoiDistanceTable.lua`, 484,116 distances across 3 path-safety styles) for near-instant lookups and Z-coherent portal snapping.
- **Path Safety Slider (`Auto` or `0–100`):** Continuously adjusts routing from **Direct** (`0`) to **Roads / Avoid Mobs** (`100`). `Auto` adapts dynamically based on your level relative to the current zone.
- **Optional Legacy Fallback:** Retains embedded `LibAPRNavigation-1.0` (GPLv3) selectable via `/cr nav apr`.

### Multi-Modal Travel Network
- Integrates walking, **flight paths** (with live spline recording and gold Taxi Map highlights), **boats/zeppelins**, **lifts**, **portals**, **class teleports**, and a **dynamic geodesic Hearthstone guard** (prevents wasteful intra-zone hearths).
- **Retail Nav Bridge:** Combines Blizzard's native retail portal/routing guidance with ChronoRoute's transport network (e.g., Druid Dreamway, portal rooms).

### Maps, Overlays & Live UI
- **TrackerDock:** Blizzard-styled dock aligned to `ObjectiveTrackerFrame` (Edit Mode aware) with height budgeting, `On`/`Off` Auto toggle, `Routes` picker button, settings gear, and `<` / `>` step skip/unskip controls. Click the dock to open the **step-by-step route breakdown** with per-leg ETAs and a **2nd-best route** comparison toggle.
- **Real-Time Map Lines & Contours:** Polylines projected onto **World Map**, **Shift+M Battlefield Minimap**, and **Minimap**, with Marching Squares golden borders for active areas and blue-dotted borders for in-progress objectives.
- **Crazy Arrow:** Displays distance, ETA, representative travel-mode icons (flight, boat, hearthstone, teleport), and quest-giver names for pickups.
- **Clickable POIs & Quest Pins:** Click map pins or `!` pickup indicators (Shift+Click for Leatrix Maps POIs) to route immediately; includes automatic route-order sorting for Blizzard's Objective Tracker and Quest Log.
- **In-Dungeon Live Progress:** Inside any dungeon or raid, the banner switches to `<Dungeon Name>`, displays `Quests completed: X/Y`, and tracks a live boss checklist (via `ENCOUNTER_END`, `BOSS_KILL`, and saved instance lockouts — 12.x safe, zero `COMBAT_LOG_EVENT_UNFILTERED` taint). Click the panel to open detailed dungeon quest status.
- **Companion Alert Bars:**
  - **Vendor, Bank & Auction House:** Nearest repair/trash vendor, bank, AH sell recommendations, and **AH quest-item buy list** with latest Auctionator gold prices.
  - **Class Trainer:** Routes to the nearest appropriate trainer (including starter-zone trainers like Northshire Abbey / Valley of Trials).
  - **XP Bonuses & Ley Line Bar:** Quick-use bar for XP buffs and Skyborne Ley Lines (decoupled from the dock anchor graph for full combat safety).

## Supported WoW Versions

| TOC File | Client Flavor | Interface Versions |
| --- | --- | --- |
| `ChronoRoute.toc` | Multi-client default | `16001, 11505, 11506, 11507, 40402, 50500, 110207, 120000, 120001, 120005, 120007, 120100, 120105` |
| `ChronoRoute_Camelot.toc` | WoW Forever | `16001` |
| `ChronoRoute_Mainline.toc` | Retail / Midnight | `110207, 120000, 120001, 120005, 120007, 120100, 120105` |
| `ChronoRoute_Mists.toc` | Classic Progression | `40402, 50500` |
| `ChronoRoute_Vanilla.toc` | Classic Era | `11505, 11506, 11507` |

## Installation

1. Download the latest **`ChronoRoute.zip`** from the [Releases](https://github.com/kreptafire/ChronoRoute/releases) page.
2. Extract the **`ChronoRoute/`** folder directly into your client's AddOns directory:
   - **WoW Forever:** `World of Warcraft\_forever_\Interface\AddOns\`
   - **Retail:** `World of Warcraft\_retail_\Interface\AddOns\`
   - **Classic Era / Progression:** `World of Warcraft\_classic_era_\Interface\AddOns\` (or `_classic_`)
3. Restart WoW or run `/reload`.

### Optional Companion Addons
- **EnhanceBattlefieldMinimap** + **Scorpio** — Floating zone map (`Shift+M`) for live route lines.
- **Questie** + **QuestieDB** — Classic / Forever live objective spawn overlays and quest database enrichment.
- **BtWQuests** — Quest-chain browsing with direct **Route** buttons.
- **Auctionator** — Live AH vs. vendor bag appraisal and quest-item buy pricing.

## Usage Guide

### UI Controls
- **`On` / `Off` toggle:** Enable or pause Full Auto routing. In `Off` mode, ChronoRoute stays quiet until you click a quest or map pin to smart-route to it.
- **`Routes` button:** Opens the picker with tabs for **Zones**, **Dungeons**, **Reputation** (all in-game factions), **Rec** (Recommended), **XP/hr**, **Gold/hr**, and **Closest**, plus **Best Overall (Auto)** and **Turn In All**.
- **Settings gear:** Opens Mode & Options (Path Safety slider with `Auto` checkbox, PvP quest toggle, quest tips, alert bar toggles, and policy selection).
- **Step arrows (`<` / `>`):** Skip the current step or unskip previously skipped steps; click the `(N skipped)` badge to manage skipped quests selectively.
- **TrackerDock click:** Toggles the step-by-step route breakdown dropdown showing expected time per leg and a button to inspect the **2nd-best route**.
- **Map pins & `!` indicators:** Click Questie/Blizzard pickup pins (or `Shift+Click` Leatrix Maps POIs) to route directly; click again or press **Skip** to cancel.
- **In-Dungeon Banner:** Shows live `Quests completed: X/Y` and boss checklist; click to inspect the full dungeon quest breakdown.

### Slash Commands (`/cr` or `/chronoroute`)

| Command | Description |
| --- | --- |
| `/cr on` / `/cr off` | Enable or disable Full Auto mode |
| `/cr routes` | Toggle the Routes, Dungeons & Reputation picker |
| `/cr ui` | Toggle the Mode & Settings panel |
| `/cr mode <auto\|target\|dungeon_prep>` | Switch planner mode directly |
| `/cr preset <leveling\|gold\|dungeons\|completionist\|reputation\|turnins>` | Set Auto optimization preset (`leveling` auto-promotes to `gold` at max level) |
| `/cr turnins` | Shortcut to Turn In All Completed Quests |
| `/cr dungeon <name\|id>` / `/cr dungeons` | Start Dungeon Prep for a dungeon or list level-relevant dungeons |
| `/cr submode <focused\|recommended>` | Switch Target Mode sub-mode |
| `/cr target <questID>` / `/cr clear` | Add a target quest or clear all targets |
| `/cr skip` (`next`) / `/cr back` (`prev`, `unskip`) / `/cr skipped` | Skip current step, undo skip, or open the Skipped manager |
| `/cr nav chrononav\|apr` | Switch terrain pathing engine (default: `chrononav`) |
| `/cr nav unified on\|off` | Toggle unified CNH1 macro portal metric |
| `/cr nav chain on\|off` | Toggle chained geodesic path preview |
| `/cr nav safety auto\|<0-100>` | Set Path Safety (`0` = Direct, `50` = Balanced, `100` = Roads/Avoid Mobs) |
| `/cr nav status` | Print current navigation engine and safety status |
| `/cr leyline [add\|list\|auto\|off\|clear]` | Manage Skyborne Ley Line routing |
| `/cr train [done\|auto\|notify]` | Check, route to, or configure class trainer notifications |
| `/cr vendor` / `/cr ah [go]` | Show nearest vendor/AH info or route to the Auction House |
| `/cr prof` | Inspect profession planner status |
| `/cr policy [neural\|classic]` | Switch between ML-tuned neural weights and classic scoring |
| `/cr why` | Explain why the solver chose the current top step |
| `/cr unavailable [questID]` / `/cr ineligible` / `/cr reset_ineligible` | Suppress unavailable pickups or inspect/reset eligibility suppressions |
| `/cr solve` / `/cr cost` / `/cr debug` | Trigger an immediate solve or print solver diagnostics |
| `/cr perf [summary\|full\|caches\|mem\|spikes\|counters\|live\|reset\|on\|off]` | Built-in profiler and spike diagnostics |

## Architecture & Development

```text
ChronoRoute/
  Core/           EventBus, Config, Init (slash commands), Profiler
  Compat/         Client flavor detection, CharacterAPI, QuestAPI (12.x safe)
  Providers/      PrebuiltGraph, QuestieDB, BtWQuests, NativeAPI providers
  Graph/          Live quest DAG, spatial clustering, collapse helpers
  Libs/ChronoNav/ Clean-room 3D navmesh decoder & CNH1/CSR query engine
  Libs/           Embedded LibStub and optional LibAPRNavigation-1.0 (GPLv3)
  Navigation/     TerrainPathfinder, TravelNetwork, TravelOracle, MapLines, Arrow, RetailNavBridge
  Solver/         RouteSolver, CostModel, NeuralScorer, Scoring, DungeonPrep, Class/Prof planners
  Automation/     RouteQuestTracker, DungeonProgress, Vendor/Trainer/Hearth/Death/POI/LeyLine routing
  UI/             TrackerDock, RoutePickerPanel, ModePanel, InfoPopups, Alert bars
  Data/           Prebuilt quest graphs, flight paths, dungeon bosses, ModelWeights, ChronoNav tiles
  tools/          Offline graph/navmesh/POI bakers, ML trainer/gate, multi-scale sim, test suite
```

### Running Tests
Requires a Lua 5.1 interpreter (e.g., `_addon_manager/tools/lua/lua.exe`):
```powershell
lua.exe tools/test_chronoroute.lua
```
All 217 test suites validate multi-TOC integrity, clean-room `ChronoNav` loading (zero global leaks), solver correctness, indoor/cave pathfinding, 12.x combat/secret safety, and UI behavior.

## Licensing
- Core **ChronoRoute** and **`ChronoNav`** are original, clean-room implementations.
- Embedded **`LibAPRNavigation-1.0`** is licensed under GPLv3 (see `Libs/LibAPRNavigation-1.0/LICENSE-GPL3`).
- Embedded **`LibStub`** is in the public domain.
