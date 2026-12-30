# QUANTUMBLOXHUB

Modular multi-map Roblox automation suite for **Windows and mobile executors**, controlled from the in-game HUD, with a website at [quantumbloxhub.my.id](https://quantumbloxhub.my.id).

---

## Tracks

| Track | Where it runs | Status |
| :--- | :--- | :--- |
| **Executor** (`main.lua`, `core/*`, `games/<slug>.lua`) | Windows (`Real`, `Wave`, `AWP`, etc.) and Android (`Arceus X`, `Delta`, `Codex`, etc.) | Available |
| **Universal Script** | Cloud farms such as ZeroFarm (`farm.zeropoint.to`) and WSRB (`wsrb.org`), with its own system in `universal/*` | Testing: My Anime Mine Kaitun (`v1.0.0`) |

The Cloud SDK (`wsrb-sdk/*`) was discontinued and removed on 2026-12-30.

---

## Track A — Windows & Android Executor Loader

Paste and run this one-line loader in your Windows or Android executor. No key is needed. It checks the `PlaceId` and stops safely in the wrong map:

```lua
loadstring(game:HttpGet("https://quantumbloxhub.my.id/api/loader/my-anime-mine"))()
```

### Dedicated Per-Map Executor Endpoints
- **My Anime Mine — Farm (`v2.9.0`):** `https://quantumbloxhub.my.id/api/loader/my-anime-mine`
- **My Anime Mine — Main Acc Trade (`v1.6.0`):** `https://quantumbloxhub.my.id/api/loader/my-anime-mine-main-trade` *(Dedicated In-Game Native HUD, Bots chosen by tap or username (private and public servers), Cross-Zone 8-Slot Index Packing, Simultaneous 2-Way Swap, Exact Harvest Counter, zero items sent from Main Acc)*
- **My Anime Mine — Bot Trade (PS) (`v1.1.0`):** `https://quantumbloxhub.my.id/api/loader/my-anime-mine-bot-trade` *(Runs on the bot account: Index Ping-Pong, Claim Index Rewards, Send Items, Auto Leave — configured in the In-Game HUD)*
- **Anime Pixel Legends (`v1.5.0`):** `https://quantumbloxhub.my.id/api/loader/anime-pixel-legends`

---

## Track B — Universal Script (Testing)

**My Anime Mine — Kaitun (`v1.0.0`)** plays a fresh account from the unfinished tutorial to the newest zone. Zones the game adds later are read from the game itself. It needs a platform that runs plain Roblox scripts; on WSRB that is a Universal folder, not an SDK folder.

```lua
_G.KaitunConfig = { MaxDamageLevel = 70 } -- optional, 0 = no limit
loadstring(game:HttpGet("https://quantumbloxhub.my.id/api/loader/my-anime-mine-kaitun"))()
```

---

## Key Capabilities

### 1. Minimalist In-Game Workspace HUD (`core/hud.lua` — Track A)
- **Responsive Multi-Tab & Mobile Ready:** Starts cleanly in compact/minimized mode on narrow viewports so multi-tab Android instances are never obstructed, and scales smoothly on desktop via `UIScale` + `ViewportSize`.
- **Pure-Executor HUD Bridge (Adonis-Safe):** Updates FPS, Ping, Session Runtime, and 6-Tile Player Stats without `hookmetamethod` / `__namecall`.

### 2. Web Dashboard (`quantumbloxhub.my.id` — `v3.2.0`)
- **Loaders:** Executor loader lines, visible only to the Owner and Admins (Discord sign-in).
- **Development:** The stage of the Universal Script, visible to the Owner and Admins.
- **Changelogs:** Every website and executor release.
- **Performance (Owner):** Response times, storage and sign-in.
- Scripts do not report to the website; settings live in the HUD.
- **Official Asset Registry:** 835 official *My Anime Mine* item & unit icons via `/api/roblox/asset-icon` with automatic variant normalization.

---

## Supported Games

| Game | Executor Version | PlaceId | GameId | Status |
| :--- | :--- | :--- | :--- | :--- |
| **My Anime Mine** | `v2.9.0` (Farm) · `v1.5.0` (Main Trade PS) | `79389059854988` | `10740316645` | Active Public |
| **Anime Pixel Legends** | `v1.5.0` | `127888232241302` | `10774764208` | Active Public |
| **Toilet Tower Defense** | `v2.5.0` | `13775256536` | `4778845442` | Disabled (`enabled: false`) |
| **Own A World** | `v1.6.8` | `118025312533758` | `10769657998` | Disabled (`enabled: false`) |

---

## Project Structure

```text
QUANTUMBLOXHUB/
├── main.lua                        # [Track A] Central router, PlaceId check, BOM-safe safeLoad
├── core/                           # [Track A] Executor runtime core (Windows & Android ONLY)
│   ├── lifecycle.lua               # Reload-safe STATE, connection & cleanup manager
│   ├── ui.lua                      # Shared WindUI loader, QuantumBlue theme & logo loader
│   ├── hud.lua                     # Shared HUD (v5.0.0) used by the farm and trade modules + small bar
│   ├── settings.lua                # In-game settings pages, saved per account
│   ├── registry.lua                # Game registry (placeIds, gameIds, version, module path)
│   ├── wrong_loader.lua            # Window shown when a loader runs in the wrong game
│   └── telemetry.lua               # Reads FPS and ping for the HUD (sends nothing)
├── games/                          # [Track A] Isolated Executor game modules
│   ├── own-a-world.lua             # Own A World (disabled)
│   ├── toilet-tower-defense.lua    # Toilet Tower Defense (disabled)
│   ├── my-anime-mine.lua           # My Anime Mine (v2.9.0 — Farm)
│   ├── my-anime-mine-main-trade.lua # My Anime Mine (v1.6.0 — Main Acc Trade, chosen bots only, Cross-Zone 8-Slot + 2-Way Swap)
│   ├── my-anime-mine-bot-trade.lua # My Anime Mine (v1.0.3 — Bot Trade PS, 4-Phase Harvest)
│   └── anime-pixel-legends.lua     # Anime Pixel Legends (v1.5.0)
├── assets/
│   └── logo.png                    # Official QB logo
├── AGENTS.md                       # Architecture, isolation & verification rules
└── README.md                       # Documentation & loader guide
```
