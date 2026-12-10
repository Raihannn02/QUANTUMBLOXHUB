# QUANTUMBLOXHUB

Modular multi-map Roblox automation suite with **two strictly separated runtime tracks** — **Track A: Executor Scripts (Windows & Mobile)** with Web Remote Control & Minimalist HUD, and **Track B: W Service Native SDK (`wsrb-sdk/*`)** for ultra-light headless cloud farming — powered by the Control Dashboard at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app).

---

## Dual-Track Architecture (Why Executor & W Service SDK Are Separated)

QUANTUMBLOXHUB intentionally keeps **Executor (Windows / Mobile)** and **W Service Native SDK (`wsrb.org`)** in completely separate codebases and execution flows so updates on one platform never break the other:

| Track | Target Platform | Codebase | Control & Monitoring |
| :--- | :--- | :--- | :--- |
| **Track A — Executor** | Windows (`Real`, Wave, AWP), Mobile (`Arceus X`, Redfinger), WSRB Universal | `main.lua`, `core/*`, `games/<slug>.lua` | **Web Remote Control** (`quantumbloxhub-dashboard.vercel.app`) + **In-Game Minimalist HUD** + **Live Batch Monitor** |
| **Track B — W Service SDK** | `wsrb.org` Native SDK (`1 script running`, ~1.0–1.7 tabs) | `wsrb-sdk/<slug>/{sdk.json, main.lua, state.lua, data.lua, features.lua}` | **W Service Settings** + **W Service Track Stats** (5-KPI layout & `$...Qitg` game suffixes; license verify only, zero double website telemetry) |

---

## Track A — Executor Quick Loader (Windows & Mobile)

1. Obtain a license key (`QBH-XXXX-XXXX-XXXX`) from the **QUANTUMBLOXHUB Owner / Developer**.
2. Sign in at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app) → **License Keys** → **Redeem License** to bind the key to your account.
3. Run one of the loader modes in Roblox (automatically validates `PlaceId` and displays a `Wrong Loader` modal if executed in the wrong map):

- **Option 1 — 1-Line Loader (Opens In-Game License Gate UI):**
```lua
loadstring(game:HttpGet("https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine"))()
```

- **Option 2 — Pre-Keyed Loader (`_G.qbh_key` Optional):**
```lua
_G.qbh_key = "QBH-YOUR-LICENSE-KEY"
loadstring(game:HttpGet("https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine"))()
```

- **Option 3 — Headless Universal Mode (`wsrb.org` Universal / Points):**
```lua
_G.QBH_HEADLESS = true
_G.qbh_key = "QBH-YOUR-LICENSE-KEY"
loadstring(game:HttpGet("https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine"))()
```

### Dedicated Per-Map Executor Endpoints
- **My Anime Mine (`v2.8.11`):** `https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine`
- **Anime Pixel Legends (`v1.3.10`):** `https://quantumbloxhub-dashboard.vercel.app/api/loader/anime-pixel-legends`

---

## Track B — W Service Native SDK (`wsrb.org`)

`wsrb.org` SDK folders do **not** run Roblox `LocalScript`s and do **not** expose `loadstring`, `getgenv`, or `game`. Instead, QUANTUMBLOXHUB provides dedicated native `api.*` multi-file bundles:

1. Redeem your license key at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app) → **License Keys**.
2. Open **Loader Scripts → WSRB.ORG → SDK** on the dashboard (or inspect `wsrb-sdk/<game>/`).
3. Upload/paste the bundle files (`sdk.json`, `main.lua`, `state.lua`, `data.lua`, `features.lua`) into your `wsrb.org` SDK folder.
4. Enter your redeemed `QBH-XXXX-XXXX-XXXX` key inside **Settings → `LicenseKey`**, configure your desired farm/sell/crew/summon/progress/reward toggles directly in **W Service Settings**, attach a proxy, and start the folder.
5. Monitor live economy & progress directly in **W Service → Track stats** (`Total Cash` with full `$...` game suffixes, `Active Zone`, `Gems`, `Enchanted Dice`, `Summon Scrolls`).

---

## Key Capabilities

### 1. Minimalist In-Game Workspace HUD (`core/hud.lua` — Track A)
- **Responsive Multi-Tab & Mobile Ready:** Starts cleanly in compact/minimized mode on narrow viewports so multi-tab Android/Redfinger instances are never obstructed, and scales smoothly on desktop via `UIScale` + `ViewportSize`.
- **Pure-Executor HUD Bridge (Adonis-Safe):** Updates FPS, Ping, Session Runtime, and 6-Tile Player Stats without `hookmetamethod` / `__namecall`.

### 2. Web Dashboard Remote Control (`quantumbloxhub-dashboard.vercel.app`)
- **Profile-Centric `REMOTE CONTROL`:**
  - **`ROBLOX ACCOUNTS`:** Compact avatar-free Grid view (default) or Card view; selecting accounts never overwrites the profile editor. Supports **`Assign`**, **`Unassign`**, **`Set Default Profile`**, and **`Auto-Assign Default Profile to New Accounts`**.
  - **`LIVE BATCH MONITOR`:** Real-time active trade batch progress for online accounts (`<= 90s` freshness, anti-stale cleanup).
  - **`CONFIG SETTINGS`:** All toggles default to **`OFF` (`0 / X ON`)**, saved profiles support click-to-unselect and auto-unselect after saving.
  - **`AUTO TRADE` (My Anime Mine):** Exclusive 3-mode trade target (**`Select a player in server`** with live search, **`Manual Input`**, **`Auto Detect Player (PS)`**), `Unit Send Quantity`, and `Trade Priority` (all default unselected & unselectable), `Filter Rarity Units`, `Auto Trade Index Zones` (Z1–Z16), and `Auto Trade Item` (clean 3-item default: `Gems`, `Enchanted Dice`, `Summon Scroll` + full search).
  - **Complete 8-Module Control:** `AUTO TRADE`, `MINING FARM`, `AUTO SELL`, `CREW`, `SUMMON`, `PROGRESS`, `REWARDS`, and `PERFORMANCE & SETTINGS`.
- **Owner-Only `Performance` Monitor:** Privacy-safe global fleet analytics combining **Global Executor Bots**, **Global SDK Users** (`wsrb-sdk`), **Global Health Tiers** (FPS/Ping), **Storage & Failover Diagnostics**, and **Serverless Runtime**.
- **Official Asset Registry:** 835 official *My Anime Mine* item & unit icons via `/api/roblox/asset-icon` with automatic variant normalization.

---

## Supported Games

| Game | Executor Version | WSRB SDK | PlaceId | GameId | Status |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **My Anime Mine** | `v2.8.11` | `v32` (Native) | `79389059854988` | `10740316645` | Active Public |
| **Anime Pixel Legends** | `v1.3.10` | Native | `127888232241302` | `10774764208` | Active Public |
| **Toilet Tower Defense** | `v2.5.0` | — | `13775256536` | `4778845442` | Disabled (`enabled: false`) |
| **Own A World** | `v1.6.8` | — | `118025312533758` | `10769657998` | Disabled (`enabled: false`) |

---

## Project Structure

```text
QUANTUMBLOXHUB/
├── main.lua                        # [Track A] Central router, PlaceId check, License Gate, BOM-safe safeLoad
├── core/                           # [Track A] Executor runtime core (Windows & Mobile ONLY)
│   ├── lifecycle.lua               # Reload-safe STATE, connection & cleanup manager
│   ├── ui.lua                      # Shared WindUI loader, QuantumBlue theme & logo loader
│   ├── hud.lua                     # Responsive Workspace HUD (v4.2.0) + Mobile Multi-Tab Pill
│   ├── registry.lua                # Game registry (placeIds, gameIds, version, module path)
│   ├── license.lua                 # Mandatory License Gate & Wrong Loader modal UI
│   └── telemetry.lua               # Adaptive heartbeat + piggybacked Remote Config + serverPlayers
├── games/                          # [Track A] Isolated Executor game modules
│   ├── own-a-world.lua             # Own A World (disabled)
│   ├── toilet-tower-defense.lua    # Toilet Tower Defense (disabled)
│   ├── my-anime-mine.lua           # My Anime Mine (v2.8.11)
│   └── anime-pixel-legends.lua     # Anime Pixel Legends (v1.3.10)
├── wsrb-sdk/                       # [Track B] Isolated W Service Native SDK bundles
│   ├── my-anime-mine/              # Native SDK v32 (sdk.json, main.lua, state.lua, data.lua, features.lua)
│   └── anime-pixel-legends/        # Native SDK (sdk.json, main.lua, state.lua, data.lua, features.lua)
├── assets/
│   └── logo.png                    # Official QB logo
├── AGENTS.md                       # Dual-track architecture, isolation & verification rules
└── README.md                       # Documentation & loader guide
```
