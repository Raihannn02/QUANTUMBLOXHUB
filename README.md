# QUANTUMBLOXHUB

Modular multi-map Roblox script hub built on **WindUI** (`QuantumBlue` theme, Toggle Key: `RightShift`).  
Each supported game runs inside its own isolated module under `games/` with reload-safe lifecycle cleanup and zero cross-map contamination.

## Main Loader (Auto-Detect Game)

Automatically detects the current `PlaceId` / `GameId` via `core/registry.lua` and loads the matching game module (hosted on GitHub Raw for zero Vercel CDN/compute overhead):

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/main.lua?t=" .. tostring(os.time())))()
```

### Optional: Connect to QUANTUMBLOXHUB Web Dashboard

Set `getgenv().QBH_CONFIG` with your personal `ApiKey` from `https://quantumbloxhub-dashboard.vercel.app/` before running the loader (never commit your `ApiKey` to a public repo). If `QBH_CONFIG` is omitted, telemetry stays in silent standby (`0` HTTP requests).

```lua
getgenv().QBH_CONFIG = {
    ApiKey = "qbh_live_YOUR_PERSONAL_KEY",
    Endpoint = "https://quantumbloxhub-dashboard.vercel.app/api/telemetry/push",
    HeartbeatInterval = 30, -- active push interval (min 20s)
    IdleInterval = 60,      -- keepalive interval when metrics are unchanged
}
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/main.lua?t=" .. tostring(os.time())))()
```

## Supported Games & Standalone Endpoints

| Game | Version | PlaceId | GameId | Key Features |
| :--- | :--- | :--- | :--- | :--- |
| **Own A World** | `v1.6.8` | `118025312533758` | `10769657998` | Isolated Own A World automation, live dashboard & common settings |
| **Toilet Tower Defense** | `v2.5.0` | `13775256536` | `4778845442` | Auto Play / Difficulty Vote, Auto Place Best Spot (tiered unit selection & wave-based Auto Sell), Auto Upgrade, Auto Skip Wave, Auto Next & Replay Match |
| **My Anime Mine** | `v1.4.0` | `79389059854988` | `10740316645` | Modern compact Dashboard, unified **Auto Trade** hub combining **Auto Trade Index** (official Zone Filter `Z1`–`Z16` & Multi-Batch `> 8` units) and **Auto Trade Item** (Multi-Select inventory items with custom per-item/bulk amounts for Gems, Enchanted Dice, Summon Scroll, Potions, Pickaxes, etc.), Auto Accept Trade, Auto Ready & structured Trade History + server `RecentTrades` sync |

### Per-Map Standalone Loaders

- **Own A World**:
```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/games/own-a-world.lua?t=" .. tostring(os.time())))()
```

- **Toilet Tower Defense**:
```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/games/toilet-tower-defense.lua?t=" .. tostring(os.time())))()
```

- **My Anime Mine**:
```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/games/my-anime-mine.lua?t=" .. tostring(os.time())))()
```

## Project Structure

```text
QUANTUMBLOXHUB/
├── main.lua                        # Central router (PlaceId / GameId detection + fallback)
├── core/
│   ├── lifecycle.lua               # Reload-safe STATE, connection & cleanup manager, __namecall hook
│   ├── ui.lua                      # Shared WindUI loader, QuantumBlue theme, logo & common Settings tab
│   ├── registry.lua                # Game registry (placeIds, gameIds, version, module path/URL)
│   └── telemetry.lua               # Adaptive dashboard telemetry sender (dedup, debounce, backoff)
├── games/
│   ├── own-a-world.lua             # Isolated module for Own A World
│   ├── toilet-tower-defense.lua    # Isolated module for Toilet Tower Defense
│   └── my-anime-mine.lua           # Isolated module for My Anime Mine
├── assets/
│   └── logo.png                    # Hub topbar logo
├── AGENTS.md                       # Architecture, isolation & development rules
└── README.md                       # Documentation & loader endpoints
```

## Adding a New Game Module

1. Create an isolated module at `games/<slug>.lua` exporting `M.init(ctx)` and a standalone guard (`if not genv.__QBX_ROUTER_LOADING then M.init() end`).
2. Register its `id`, `name`, `version`, `placeIds`, `gameIds`, and `path` in `core/registry.lua`.
3. Follow all isolation, cleanup, and English UI conventions documented in `AGENTS.md`.
