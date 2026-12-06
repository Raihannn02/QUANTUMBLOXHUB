# QUANTUMBLOXHUB

Modular multi-map Roblox script hub (WindUI, Toggle: `RightShift`).

## Main Loader (Auto-Detect Game)

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/main.lua?t=" .. tostring(os.time())))()
```

## Per-Map Standalone Endpoints

- **Own A World**:
```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/games/own-a-world.lua?t=" .. tostring(os.time())))()
```

- **Toilet Tower Defense**:
```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/games/toilet-tower-defense.lua?t=" .. tostring(os.time())))()
```

## Structure

- `main.lua` — Central router (`PlaceId` / `GameId` detection + unsupported game fallback)
- `core/lifecycle.lua` — Reload-safe `STATE`, connection/cleanup manager, `__namecall` hook
- `core/ui.lua` — Shared WindUI loader, `QuantumBlue` theme, common Settings tab
- `core/registry.lua` — Game/map registry (`placeIds`, `gameIds`, module path/URL)
- `games/` — Isolated per-game modules (`own-a-world.lua`, etc.)
