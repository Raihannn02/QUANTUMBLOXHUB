# QUANTUMBLOXHUB

Modular multi-map Roblox automation suite with **two strictly separated runtime tracks** — **Track A: Executor Scripts (Windows & Android)** with Web Remote Control & Minimalist HUD, and **Track B: Cloud Headless Native SDK (`wsrb-sdk/*`)** for `wsrb.org`, `farm.zeropoint.to`, and compatible SDK platforms — powered by the Control Dashboard at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app).

---

## Dual-Track Architecture (Why Executor & Cloud SDK Are Separated)

QUANTUMBLOXHUB intentionally keeps **Windows / Android Executors** and **Cloud Headless Native SDK (`wsrb.org` / `farm.zeropoint.to`)** in completely separate codebases, loaders, and analytics channels so updates on one platform never disrupt the other:

| Track | Target Platform | Codebase | Control & Monitoring |
| :--- | :--- | :--- | :--- |
| **Track A — Executor** | Windows (`Real`, `Wave`, `AWP`, etc.) & Android (`Arceus X`, `Delta`, Redfinger, etc.) | `main.lua`, `core/*`, `games/<slug>.lua` | **Web Remote Control** (`quantumbloxhub-dashboard.vercel.app`) + **In-Game Minimalist HUD** + **Live Batch Monitor** (counted exclusively in `Global Executor Bots`) |
| **Track B — Cloud Native SDK** | `wsrb.org`, `farm.zeropoint.to`, & compatible headless SDK runners (`1 script running`, `~1.0–1.7 tabs`) | `wsrb-sdk/<slug>/{sdk.json, main.lua, state.lua, data.lua, features.lua}` | **Native Platform Settings** + **Platform Track Stats** (`$...Qitg` game suffixes; license verify only, zero double telemetry, counted exclusively in `Global SDK Users`) |

---

## Track A — Windows & Android Executor Loader

1. Obtain a license key (`QBH-XXXX-XXXX-XXXX`) from the **QUANTUMBLOXHUB Owner / Developer**.
2. Sign in at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app) → **License Keys** → **Redeem License** to bind the key to your account.
3. Paste and run the official 2-line loader in your Windows or Android executor (automatically validates `PlaceId` and safely stops if executed in the wrong map):

```lua
_G.qbh_key = "QBH-YOUR-LICENSE-KEY"
loadstring(game:HttpGet("https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine"))()
```

### Dedicated Per-Map Executor Endpoints
- **My Anime Mine (`v2.8.11`):** `https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine`
- **Anime Pixel Legends (`v1.3.10`):** `https://quantumbloxhub-dashboard.vercel.app/api/loader/anime-pixel-legends`

---

## Track B — Cloud Headless Native SDK (`wsrb.org` / `farm.zeropoint.to`)

Headless cloud SDK platforms (`wsrb.org`, `farm.zeropoint.to`, etc.) do **not** run Roblox `LocalScript`s and do **not** expose `loadstring`, `getgenv`, or `game`. You **must** use the dedicated native `api.*` multi-file SDK bundles:

1. Redeem your license key at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app) → **License Keys**.
2. Open **Loader Scripts → Cloud SDK (WSRB.ORG / ZeroPoint)** on the dashboard (or inspect `wsrb-sdk/<game>/`).
3. Upload all bundle files (`sdk.json`, `main.lua`, `state.lua`, `data.lua`, `features.lua`) into your SDK folder with exact filenames.
4. Enter your redeemed `QBH-XXXX-XXXX-XXXX` key inside **Settings → `LicenseKey`**, configure your automation toggles directly in your SDK platform **Settings**, attach a proxy, and start the folder.
5. Monitor live economy & progress directly in your platform's **Track stats** (My Anime Mine: `Total Cash`, `Active Zone`, `Gems`, `Enchanted Dice`, `Summon Scrolls`; Anime Pixel Legends: `Gems Stock`, `Soul King Total`, `Secret Fighters Total`, `Unopened Secret Items Total`, `Automation Progress`).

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
- **Owner-Only `Performance` Monitor:** Privacy-safe global fleet analytics with strict separation between **Global Executor Bots** (`clientType: "executor"`), **Global SDK Users** (`x-qbh-client: wsrb-sdk`), **Global Health Tiers** (FPS/Ping), **Storage & Failover Diagnostics**, and **Serverless Runtime**.
- **Official Asset Registry:** 835 official *My Anime Mine* item & unit icons via `/api/roblox/asset-icon` with automatic variant normalization.

---

## Supported Games

| Game | Executor Version | Cloud SDK Version | PlaceId | GameId | Status |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **My Anime Mine** | `v2.8.11` | `v35` (Native) | `79389059854988` | `10740316645` | Active Public |
| **Anime Pixel Legends** | `v1.3.10` | `v11` (Native) | `127888232241302` | `10774764208` | Active Public |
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
│   ├── hud.lua                     # Responsive Workspace HUD (v4.2.0) + Mobile Multi-Tab Pill
│   ├── registry.lua                # Game registry (placeIds, gameIds, version, module path)
│   ├── license.lua                 # Mandatory License Gate & _G.qbh_key verifier (clientType: "executor")
│   └── telemetry.lua               # Adaptive heartbeat (clientType: "executor") + Remote Config + serverPlayers
├── games/                          # [Track A] Isolated Executor game modules
│   ├── own-a-world.lua             # Own A World (disabled)
│   ├── toilet-tower-defense.lua    # Toilet Tower Defense (disabled)
│   ├── my-anime-mine.lua           # My Anime Mine (v2.8.11)
│   └── anime-pixel-legends.lua     # Anime Pixel Legends (v1.3.10)
├── wsrb-sdk/                       # [Track B] Isolated Cloud Native SDK bundles (wsrb.org / farm.zeropoint.to)
│   ├── my-anime-mine/              # Native SDK v35 (sdk.json, main.lua, state.lua, data.lua, features.lua)
│   └── anime-pixel-legends/        # Native SDK v11 (sdk.json, main.lua, state.lua, data.lua, features.lua)
├── assets/
│   └── logo.png                    # Official QB logo
├── AGENTS.md                       # Dual-track architecture, isolation & verification rules
└── README.md                       # Documentation & loader guide
```
