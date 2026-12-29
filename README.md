# QUANTUMBLOXHUB

Modular multi-map Roblox automation suite with **two strictly separated runtime tracks** — **Track A: Executor Scripts (Windows & Android)** controlled from the In-Game HUD, and **Track B: Cloud Headless Native SDK (`wsrb-sdk/*`)** for `wsrb.org`, `farm.zeropoint.to`, and compatible SDK platforms — powered by the Control Dashboard at [quantumbloxhub.my.id](https://quantumbloxhub.my.id).

---

## Dual-Track Architecture (Why Executor & Cloud SDK Are Separated)

QUANTUMBLOXHUB intentionally keeps **Windows / Android Executors** and **Cloud Headless Native SDK (`wsrb.org` / `farm.zeropoint.to`)** in completely separate codebases, loaders, and analytics channels so updates on one platform never disrupt the other:

| Track | Target Platform | Codebase | Control & Monitoring |
| :--- | :--- | :--- | :--- |
| **Track A — Executor** | Windows (`Real`, `Wave`, `AWP`, etc.) & Android (`Arceus X`, `Delta`, `Codex`, etc.) | `main.lua`, `core/*`, `games/<slug>.lua` | **In-Game HUD Settings** (saved per account) + **Live Batch Monitor** (counted exclusively in `Global Executor Bots`) |
| **Track B — Cloud Native SDK** | `wsrb.org`, `farm.zeropoint.to`, & compatible headless SDK runners (`1 script running`, `1.0 tab` / `~57 kbps`) | `wsrb-sdk/<bundle>/{sdk.json, main.lua, state.lua, data.lua, features.lua}` | **Native Platform Settings** + **Platform Track Stats** (`$...Qitg` game suffixes, `TradeStatus` Unlocked/Locked; 1x license verify + 20m throttled ping, zero double telemetry, counted exclusively in `Global SDK Users`) |

---

## Track A — Windows & Android Executor Loader

1. Obtain a license key (`QBH-XXXX-XXXX-XXXX`) from the **QUANTUMBLOXHUB Owner / Developer**.
2. Sign in at [quantumbloxhub.my.id](https://quantumbloxhub.my.id) → **License Keys** → **Redeem License** to bind the key to your account.
3. Paste and run the official 2-line loader in your Windows or Android executor (automatically validates `PlaceId` and safely stops if executed in the wrong map):

```lua
_G.qbh_key = "QBH-YOUR-LICENSE-KEY"
loadstring(game:HttpGet("https://quantumbloxhub.my.id/api/loader/my-anime-mine"))()
```

### Dedicated Per-Map Executor Endpoints
- **My Anime Mine — Farm (`v2.9.0`):** `https://quantumbloxhub.my.id/api/loader/my-anime-mine`
- **My Anime Mine — Main Acc Trade (PS) (`v1.4.0`):** `https://quantumbloxhub.my.id/api/loader/my-anime-mine-main-trade` *(Dedicated In-Game Native HUD, Auto Detect Player PS, Cross-Zone 8-Slot Index Packing, Simultaneous 2-Way Swap, Exact Harvest Counter, zero items sent from Main Acc)*
- **My Anime Mine — Bot Trade (PS) (`v1.0.2`):** `https://quantumbloxhub.my.id/api/loader/my-anime-mine-bot-trade` *(Runs on the bot account: Index Ping-Pong, Claim Index Rewards, Send Items, Auto Leave — configured in the In-Game HUD)*
- **Anime Pixel Legends (`v1.4.0`):** `https://quantumbloxhub.my.id/api/loader/anime-pixel-legends`

---

## Track B — Cloud Headless Native SDK (`wsrb.org` / `farm.zeropoint.to`)

Headless cloud SDK platforms (`wsrb.org`, `farm.zeropoint.to`, etc.) do **not** run Roblox `LocalScript`s and do **not** expose `loadstring`, `getgenv`, or `game`. You **must** use the dedicated native `api.*` multi-file SDK bundles:

1. Redeem your license key at [quantumbloxhub.my.id](https://quantumbloxhub.my.id) → **License Keys**.
2. Open **Loader Scripts → Cloud SDK (WSRB.ORG / ZeroPoint)** on the dashboard and choose the isolated bundle you need:
   - **My Anime Mine — `FARM SDK` (`v15`)** (`wsrb-sdk/my-anime-mine/*` — 6 files): Customizable 43-setting Farm SDK with anti-stuck `MinePower`-gate escalation (`Lv 200` Damage + Cash-only `M1–M13` Mutation up to `Unreal`), Equip-Before-Sell protection, aligned `Lv 50` Speed/Mining server caps, Income-First Research (`16` pips/pass on Z11–Z16), Top-Tier Pickaxe filter, Auto Expand Plot, 100% zero-leftover reward claiming, `TradeStatus` (`Unlocked`/`Locked`) column, `1.0 tab` bandwidth pacing, and 24h+ memory hygiene (0 Trade).
   - **My Anime Mine — `KAITUN SDK` (`v2.1.1`)** (`wsrb-sdk/my-anime-mine-kaitun/*` — 7 files, upload to a **separate** SDK folder): Plays from a fresh Z1 to the newest zone (Z17 today). Paste `LicenseKey` and start; the only other setting is `Max Damage Level` (default 70, 0 = no limit). `planner.lua` ranks research, pickaxes, levels, miner slots and mutations by how soon they open the next zone. Zones released later are detected from the game config and played on estimated prices until their exact data is added. Ores are sold and the chest is taken about every 40 seconds, Enchanted Dice are rolled until Surging, and Gems are never spent. The log shows what the bot is doing.
   - **My Anime Mine — `TRADE SDK` (`v11`)** (`wsrb-sdk/my-anime-mine-trade/*` — 5 files, upload to a **separate** SDK folder): Strict 4-phase priority (`Simultaneous 2-Way 8-Slot Index Ping-Pong → Smart Exact-Completion Index Rewards Claim → 8-Slot Trade Items → Auto Leave & OFF`), Crew/Hotbar Lock Guard, 1-by-1 Private Server Queue (`PS Queue`), Private Server auto-join (`api.join_private_server`), `20m` throttled license presence ping, **`1.0 tab`** efficiency, and safe `api.finish()` handoff to a configured Finished Pool.
   - **My Anime Mine — `INDEX SDK` (`v1.0.1`)** (`wsrb-sdk/my-anime-mine-index/*` — 7 files, upload to a **separate** SDK folder that holds the main account and all bots): The main account lends its units to one bot at a time, the bot returns them, claims every Index reward and sends Enchanted Dice, Summon Scrolls, Gems and other chosen items to the main account, then the next bot starts. Works on public servers. Queue and loan records are files in the shared folder storage, so a restart or an offline bot never loses track of lent units. Needs the newest zone unlocked on every account.
   - **Anime Pixel Legends — `FARM SDK` (`v11`)** (`wsrb-sdk/anime-pixel-legends/*` — 5 files): Automation Progress (`Basic Rotation`, `Gem Farm`, `Summon Focus Secret/Divine`), Story/Battle, Auction & Rewards with 1x cached license verification.
   - **Anime Pixel Legends — `KAITUN SDK` (`v1`)** (`wsrb-sdk/anime-pixel-legends-kaitun/*` — 6 files, upload to a **separate** SDK folder): Zero-config **Secret Hunter** (best 100-Gem 10x Limited summon method for Secret & Divine heroes, Story 45+ / Trade Lv 25+ / Auction Lv 50+ milestone push) + coordinated **Trade to Main** (sealed Private Server links, reserved Secret/Divine copies, Mythic+ Gear, confirmed Pet swap/unequip, Beast Eggs, 1–20 senders per receiver, priority queue, and structured Track Stats UI at **`1.0 tab`**).
3. Upload all files of your chosen bundle into its dedicated SDK folder with exact filenames.
4. Enter your redeemed `QBH-XXXX-XXXX-XXXX` key inside **Settings → `LicenseKey`**, configure your settings, attach a proxy, and start the folder.
5. Monitor live economy & progress directly in your platform's **Track stats**.

---

## Key Capabilities

### 1. Minimalist In-Game Workspace HUD (`core/hud.lua` — Track A)
- **Responsive Multi-Tab & Mobile Ready:** Starts cleanly in compact/minimized mode on narrow viewports so multi-tab Android instances are never obstructed, and scales smoothly on desktop via `UIScale` + `ViewportSize`.
- **Pure-Executor HUD Bridge (Adonis-Safe):** Updates FPS, Ping, Session Runtime, and 6-Tile Player Stats without `hookmetamethod` / `__namecall`.

### 2. Web Dashboard Remote Control (`quantumbloxhub.my.id` — `v2.6.0`)
- **Command Center `Home Hub` & Unified `Changelogs`:**
  - **`GLOBAL BOTS USER`:** Live privacy-safe fleet counter combining active Executor and Cloud SDK bots (strictly separated via `/api/global-stats`), paired with clean `SUPPORTED GAMES` cards and Discord OAuth sidebar profile avatars.
  - **Unified `Changelogs`:** Top-level release hub directly below `Home Hub` covering Website Platform, Windows & Mobile Executors, and Cloud Native SDK updates.
- **Profile-Centric `REMOTE CONTROL`:**
  - **`ROBLOX ACCOUNTS`:** Compact avatar-free Grid view (default) or Card view; selecting accounts never overwrites the profile editor. Supports **`Assign`**, **`Unassign`**, **`Set Default Profile`**, and **`Auto-Assign Default Profile to New Accounts`**.
  - **`LIVE BATCH MONITOR`:** Real-time active trade batch progress for online accounts (`<= 90s` freshness, anti-stale cleanup).
  - **`CONFIG SETTINGS`:** All toggles default to **`OFF` (`0 / X ON`)**, saved profiles support click-to-unselect and auto-unselect after saving.
  - **Complete 8-Module Control (My Anime Mine):** `AUTO TRADE`, `MINING FARM`, `AUTO SELL`, `CREW`, `SUMMON`, `PROGRESS`, `REWARDS`, and `PERFORMANCE & SETTINGS`.
- **Owner-Only `Performance` Monitor:** Privacy-safe global fleet analytics with strict separation between **Global Executor Bots** (`clientType: "executor"`), **Global SDK Users** (`x-qbh-client: wsrb-sdk` across Farm AM, Trade AM, and APL SDKs), **Global Health Tiers** (Executor FPS/Ping & Cloud SDK Fleet switcher), **Storage & Failover Diagnostics**, and **Server Runtime** (`Build & Auto-Updater`).
- **Official Asset Registry:** 835 official *My Anime Mine* item & unit icons via `/api/roblox/asset-icon` with automatic variant normalization.

---

## Supported Games

| Game | Executor Version | Cloud SDK Bundles | PlaceId | GameId | Status |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **My Anime Mine** | `v2.9.0` (Farm) · `v1.4.0` (Main Trade PS) | `FARM SDK` (`v15`) · `KAITUN SDK` (`v2.0`) · `TRADE SDK` (`v11`) | `79389059854988` | `10740316645` | Active Public |
| **Anime Pixel Legends** | `v1.4.0` | `FARM SDK` (`v11`) · `KAITUN SDK` (`v1`) | `127888232241302` | `10774764208` | Active Public |
| **Toilet Tower Defense** | `v2.5.0` | — | `13775256536` | `4778845442` | Disabled (`enabled: false`) |
| **Own A World** | `v1.6.8` | — | `118025312533758` | `10769657998` | Disabled (`enabled: false`) |

---

## Project Structure

```text
QUANTUMBLOXHUB/
├── main.lua                        # [Track A] Central router, PlaceId check, License Gate, BOM-safe safeLoad
├── core/                           # [Track A] Executor runtime core (Windows & Android ONLY)
│   ├── lifecycle.lua               # Reload-safe STATE, connection & cleanup manager
│   ├── ui.lua                      # Shared WindUI loader, QuantumBlue theme & logo loader
│   ├── hud.lua                     # Responsive Workspace HUD (v4.3.0) + Mobile Multi-Tab Pill
│   ├── settings.lua                # In-game settings pages, saved per account
│   ├── registry.lua                # Game registry (placeIds, gameIds, version, module path)
│   ├── license.lua                 # Mandatory License Gate & _G.qbh_key verifier (clientType: "executor")
│   └── telemetry.lua               # Adaptive heartbeat (35s/75s, failover) + serverPlayers
├── games/                          # [Track A] Isolated Executor game modules
│   ├── own-a-world.lua             # Own A World (disabled)
│   ├── toilet-tower-defense.lua    # Toilet Tower Defense (disabled)
│   ├── my-anime-mine.lua           # My Anime Mine (v2.9.0 — Farm)
│   ├── my-anime-mine-main-trade.lua # My Anime Mine (v1.4.0 — Main Acc Trade PS, Cross-Zone 8-Slot + 2-Way Swap)
│   ├── my-anime-mine-bot-trade.lua # My Anime Mine (v1.0.2 — Bot Trade PS, 4-Phase Harvest)
│   └── anime-pixel-legends.lua     # Anime Pixel Legends (v1.4.0)
├── wsrb-sdk/                       # [Track B] Isolated Cloud Native SDK bundles (wsrb.org / farm.zeropoint.to)
│   ├── my-anime-mine/              # Farm SDK v15 (1.0 tab, power-gate anti-stuck Z1-Z16, equip-before-sell, Lv 50/200 caps, M1-M13 mutation, 100% rewards, TradeStatus)
│   ├── my-anime-mine-kaitun/       # Kaitun SDK v2.1.1 (auto Z1 to newest zone, new-zone detection, purchase planner, activity log, sells every 40s)
│   ├── my-anime-mine-trade/        # Dedicated Trade SDK v11 (2-Way 8-Slot Swap, Crew Guard, Smart Index Claim, 1-by-1 PS Queue, Auto Leave)
│   ├── my-anime-mine-index/        # Index SDK v1.0.1 (main lends units to one bot at a time, returns, Index claims, items back)
│   ├── anime-pixel-legends/        # APL Farm SDK v11 (sdk.json, main.lua, state.lua, data.lua, features.lua)
│   └── anime-pixel-legends-kaitun/ # APL Kaitun SDK v1 (Secret Hunter + Trade to Main Coordinator, 1.0 tab)
├── assets/
│   └── logo.png                    # Official QB logo
├── AGENTS.md                       # Dual-track architecture, isolation & verification rules
└── README.md                       # Documentation & loader guide
```
