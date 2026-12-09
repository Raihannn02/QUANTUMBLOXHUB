# QUANTUMBLOXHUB

Web-controlled modular multi-map Roblox automation suite featuring a **Minimalist Workspace In-Game HUD** (`Midnight Navy + Sky Cyan`, official `assets/logo.png`) and a full **Control Dashboard** at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app).

---

## Quick Loader (License & Redeem Required)

1. Obtain a license key (`QBH-XXXX-XXXX-XXXX`) from the **QUANTUMBLOXHUB Owner / Developer**.
2. Sign in at [quantumbloxhub-dashboard.vercel.app](https://quantumbloxhub-dashboard.vercel.app) → **License Keys** → **Redeem License** to bind the key to your account.
3. Execute one of the two loader modes in Roblox (both validate `PlaceId` automatically and show a `Wrong Loader` modal if run in the wrong map):

- **Option 1 — 1-Line Loader (Opens In-Game License Gate UI):**
```lua
loadstring(game:HttpGet("https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine"))()
```

- **Option 2 — Pre-Keyed Loader (`_G.qbh_key` Optional):**
```lua
_G.qbh_key = "QBH-YOUR-LICENSE-KEY"
loadstring(game:HttpGet("https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine"))()
```

### Dedicated Per-Map Endpoints
- **My Anime Mine:** `https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine`
- **Anime Pixel Legends:** `https://quantumbloxhub-dashboard.vercel.app/api/loader/anime-pixel-legends`

### WSRB.ORG (Cloud / Headless) Setup
1. **Universal Mode (Full 8-Module Hub, Points-based):**
   - Create a `Universal` folder on `wsrb.org` with the game's `PlaceId`, keep `BeforeLoad` OFF, attach a proxy, and run:
   ```lua
   _G.QBH_HEADLESS = true
   _G.qbh_key = "QBH-YOUR-LICENSE-KEY"
   loadstring(game:HttpGet("https://quantumbloxhub-dashboard.vercel.app/api/loader/my-anime-mine"))()
   ```
   - Setting `_G.QBH_HEADLESS = true` disables in-game GUI/HUD allocations (`0` ScreenGui overhead). Note that `~188 scripts running` shown on `wsrb.org` Universal are Roblox's built-in game client LocalScripts running alongside 1 QUANTUMBLOXHUB script.
2. **SDK Mode (Ultra-Light 1-Script Bundle, ~1.2 Tabs):**
   - `wsrb.org` SDK folders do **not** support `loadstring`, `getgenv`, or `game`. Copy/download `sdk.json` + `main.lua` from **Loader Scripts → WSRB.ORG → SDK** (or `GET /api/loader/<game>?platform=wsrb-sdk`), paste into your `wsrb.org` SDK folder, enter your redeemed `QBH-XXXX-XXXX-XXXX` key inside the generated `LicenseKey` secret field in **Settings**, ensure a proxy is attached, and start the folder.

---

## Key Capabilities

### 1. Minimalist In-Game Workspace HUD (`core/hud.lua`)
- **Wide Responsive Layout:** Auto-scales smoothly for both **Fullscreen** and **Windowed** Roblox clients via `UIScale` + `ViewportSize`.
- **Clean Focus:** Single `Dashboard` sidebar item, unified `GothamSSm` typography, pure geometric icons, real Roblox player avatar, official game icon, and a clean **`CONNECTED`** badge.
- **Core Metrics:** Displays live **Username**, **FPS**, **Latency (`ms`)**, **Session Runtime**, and a **6-Tile Player Statistics Grid** updated via a Pure-Executor HUD Bridge (Adonis-safe).
- **Top-Center Minimize Pill:** Minimizes cleanly to a centered top bar displaying `assets/logo.png` + real-time **Total Runtime** with a **Quick-Peek Telemetry Dropdown** and 1-click **Back to Dashboard** restore.

### 2. Web Dashboard Remote Control (`quantumbloxhub-dashboard.vercel.app`)
- **Home Hub Landing:** Default overview with role badge (`OWNER / DEV` vs `USER`), license status, live account totals, and supported games showcase.
- **Per-Map Navigation (`Active Accounts`):** Clean 4-tab structure per map: **`TRACKER`**, **`REMOTE CONTROL`**, **`HISTORY`**, and **`CHANGELOGS`**.
- **Named Configuration Profiles, `Set Default Profile` & `Auto Assign Profile to New Bots`:**
  - **`TARGET ROBLOX ACCOUNT SCOPE`:** Clean multi-bot grid displaying each account's assigned profile badge, **`Auto Assign Profile to New Bots`** toggle (automatically assigns the Default Profile on a new bot's first heartbeat), and a dedicated **`Push to Roblox`** selector to push any saved profile to a specific account or all accounts.
  - **`CONFIGURATION SETTINGS`:** Dedicated subheading below `TARGET ROBLOX ACCOUNT SCOPE` with separated **`Save`** / **`Save as New`** controls for custom named profiles (e.g., `CONFIG AUTO TRADE`, `CONFIG TRADE BACK`), **`Set Default`**, and profile deletion.
- **Collapsible `AUTO TRADE` Panel (My Anime Mine):**
  - Compact accordion/dropdown sections with live active summary pills and **`Expand All` / `Collapse All`**:
    - **Target Player & Trade Modes:** Auto-populated `Target Player` dropdown from live `serverPlayers` (with manual fallback), `Auto Accept Trade`, `Auto Ready & Confirm`, `Auto Trade Index`, `Auto Trade Back Index`, and `Anti-AFK Protection`.
    - **Filter Rarity Units:** Multi-select rarity filter (`Common` → `Secret`).
    - **Auto Trade Index Zones:** Multi-select across all 16 official named zones (`Zone 1 — The Underground` through `Zone 16 — Glasslake`).
    - **`AUTO TRADE ITEM`:** Real-time owned inventory stocks, live search filter, stock clamping, `MAX` shortcut, and official item/potion/elixir/charm icons.
- **Complete Official Item & Unit Icon Registry:** 835 official *My Anime Mine* item and unit assets resolved automatically via centralized registry + edge-cached Roblox thumbnails (`/api/roblox/asset-icon`) with automatic mutation/tier normalization and thematic SVG fallbacks.
- **Card Line `HISTORY` & Synchronized `CHANGELOGS`:** Chronological trade & activity cards with `SHOW ALL` / `OFF ALL`, plus per-map **`CHANGELOGS`** whose latest release version (`v2.0.0`, etc.) syncs automatically to the Roblox in-game HUD topbar.

---

## Supported Games

| Game | Version | PlaceId | GameId | Architecture |
| :--- | :--- | :--- | :--- | :--- |
| **My Anime Mine** | `v2.8.5` | `79389059854988` | `10740316645` | Web-Controlled 8-Module Automation (`AUTO TRADE`, `MINING FARM`, `AUTO SELL`, `CREW`, `SUMMON`, `PROGRESS`, `REWARDS`, `PERFORMANCE & SETTINGS`) & Mobile Multi-Tab HUD (Adonis-safe) |
| **Anime Pixel Legends** | `v1.3.9` | `127888232241302` | `10774764208` | Web-Controlled 8-Module Automation (`STARTER & CODES`, `FARM`, `ECONOMY`, `EVENT`, `HEROES`, `GUILD`, `AUCTION`, `TRADE`), Live Tracker & Mobile Multi-Tab HUD |
| **Toilet Tower Defense** | `v2.5.0` | `13775256536` | `4778845442` | Currently disabled on public dashboard (`enabled: false`) |
| **Own A World** | `v1.6.8` | `118025312533758` | `10769657998` | Currently disabled on public dashboard (`enabled: false`) |

---

## Project Structure

```text
QUANTUMBLOXHUB/
├── main.lua                        # Central router, PlaceId check, License Gate, BOM-safe safeLoad
├── core/
│   ├── lifecycle.lua               # Reload-safe STATE, connection & cleanup manager
│   ├── ui.lua                      # Shared WindUI loader, QuantumBlue theme & logo loader
│   ├── hud.lua                     # Wide Responsive Workspace HUD (v4.1.0) + Top-Center Runtime Pill
│   ├── registry.lua                # Game registry (placeIds, gameIds, version, module path)
│   ├── license.lua                 # Mandatory License Gate & Wrong Loader modal UI
│   └── telemetry.lua               # Adaptive heartbeat + piggybacked Remote Config + serverPlayers
├── games/
│   ├── own-a-world.lua             # Isolated module: Own A World
│   ├── toilet-tower-defense.lua    # Isolated module: Toilet Tower Defense
│   ├── my-anime-mine.lua           # Isolated module: My Anime Mine
│   └── anime-pixel-legends.lua     # Isolated module: Anime Pixel Legends
├── assets/
│   └── logo.png                    # Official QB logo
├── AGENTS.md                       # Architecture, isolation & verification rules
└── README.md                       # Documentation & loader guide
```
