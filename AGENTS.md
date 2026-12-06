# QUANTUMBLOXHUB — Architecture & Development Rules

## Arsitektur Multi-Map Modular

```text
QUANTUMBLOXHUB/
├── main.lua              # Central router & entry point (deteksi PlaceId/GameId)
├── core/
│   ├── lifecycle.lua     # State, event cleanup, __namecall hook, anti-duplicate reload
│   ├── ui.lua            # WindUI loader, tema QuantumBlue, logo, common Settings tab
│   └── registry.lua      # Mapping PlaceId / GameId -> modul game
├── games/
│   └── own-a-world.lua   # Modul terisolasi khusus Own A World
└── assets/
    └── logo.png
```

## Prinsip Isolasi & Keamanan

1. **Zero Cross-Contamination:**
   - Dilarang menaruh kode spesifik game (remote name, path HUD, modul `ReplicatedStorage` khusus game, loop farm) di `main.lua` atau `core/*`.
   - Setiap game wajib berada di file terpisah di `games/<slug>.lua` dengan fungsi `M.init(ctx)`.
2. **Lifecycle & Cleanup Wajib:**
   - Semua event connection harus didaftarkan lewat `STATE.connect(signal, fn)`.
   - Semua loop harus memeriksa `while STATE.alive() do`.
   - Semua resource tambahan (GUI custom, reset state game, timer) wajib didaftarkan lewat `STATE.onCleanup(fn)`.
3. **Menambah Map Baru (Tanpa Menyentuh Own A World):**
   1. Buat `games/<slug>.lua` dengan pola `local M = {}; function M.init(ctx) ... end; return M`.
   2. Daftarkan `placeIds` / `gameIds` dan `path` (atau `url` eksternal) di `core/registry.lua`.
   3. Uji di game target; `games/own-a-world.lua` tidak perlu diubah sama sekali.
