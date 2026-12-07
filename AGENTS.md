# QUANTUMBLOXHUB — Architecture & Development Rules

## Arsitektur Multi-Map Modular

```text
QUANTUMBLOXHUB/
├── main.lua                        # Central router & entry point (auto-detect PlaceId / GameId)
├── core/
│   ├── lifecycle.lua               # Reload-safe STATE, event cleanup, __namecall hook, anti-duplicate
│   ├── ui.lua                      # WindUI loader, QuantumBlue theme, topbar logo, common Settings tab
│   ├── hud.lua                     # Minimalist 4-Metric In-Game Telemetry HUD (Username, FPS, Ping, Stats)
│   ├── registry.lua                # Mapping PlaceId / GameId -> isolated game module
│   ├── license.lua                 # Mandatory license verification & in-game Get/Input License Gate UI
│   └── telemetry.lua               # Shared adaptive telemetry sender + piggybacked Web Remote Config sync
├── games/
│   ├── own-a-world.lua             # Isolated module: Own A World (v1.6.8)
│   ├── toilet-tower-defense.lua    # Isolated module: Toilet Tower Defense (v2.5.0)
│   └── my-anime-mine.lua           # Isolated module: My Anime Mine (v2.0.0 — Web-Controlled + Minimal HUD)
├── assets/
│   └── logo.png
├── AGENTS.md                       # Architecture, isolation & verification rules
└── README.md                       # Loader URLs, supported games & usage guide
```

## Prinsip Isolasi & Keamanan

1. **Zero Cross-Contamination:**
   - Dilarang menaruh kode spesifik game (remote name, path HUD, modul `ReplicatedStorage` khusus game, loop farm/trade) di `main.lua` atau `core/*`.
   - Setiap game wajib berada di file terpisah di `games/<slug>.lua` dengan fungsi `M.init(ctx)` dan standalone fallback guard (`if not genv.__QBX_ROUTER_LOADING then M.init() end`).
   - Saat mengerjakan satu modul game, **jangan menyentuh** modul game lain (misalnya `own-a-world.lua`, `toilet-tower-defense.lua`, atau `my-anime-mine.lua` yang tidak sedang dikerjakan) maupun file `core/*` kecuali benar-benar diperlukan dengan alasan teknis yang jelas.

2. **Lifecycle, Thread Safety & Cleanup Wajib:**
   - Semua event connection harus didaftarkan lewat `STATE.connect(signal, fn)`.
   - Semua loop harus memeriksa `while STATE.alive() do` dan menggunakan *run-token* / *cancellation token* untuk fitur yang dapat di-toggle agar tidak ada zombie thread.
   - Semua resource tambahan (GUI custom, listener game, reset state, timer) wajib didaftarkan lewat `STATE.onCleanup(fn)`.
   - **Anti-Cheat & Thread Identity:**
     - Pada map dengan Adonis anti-cheat (seperti **My Anime Mine**), dilarang memasang `hookmetamethod` / `__namecall` hook; gunakan modul/event resmi game (`GameState.SendEvent` / `ListenToEvent`).
     - Memanggil fungsi `ModuleScript` game dapat menurunkan Luau thread identity ke `2` (`LocalScript`), sehingga panggilan WindUI `:SetDesc()` pada thread yang sama gagal (`lacking capability Plugin`). Gunakan pola **Pure-Executor UI Bridge** (`queueUI` + flush di thread executor murni) untuk memisahkan pembacaan data game dari pembaruan UI.

3. **Konvensi UI & Bahasa:**
   - Seluruh elemen UI user-facing (judul tab, label, deskripsi, dropdown, toggle, status live, notifikasi, log history, dan changelogs) menggunakan **Bahasa Inggris (`English`)** yang konsisten, ringkas, dan profesional.
   - Gunakan `UI.createWindow` (tema `QuantumBlue`) dan `UI.attachCommonSettings` dari `core/ui.lua` agar tampilan konsisten di seluruh map.

4. **Menambah Map Baru (Tanpa Menyentuh Map Existing):**
   1. Buat `games/<slug>.lua` dengan pola `local M = {}; function M.init(ctx) ... end; return M`.
   2. Daftarkan `id`, `name`, `version`, `placeIds`, `gameIds`, dan `path` (atau `url` eksternal) di `core/registry.lua`.
   3. Uji langsung di client game target; modul map lain tidak perlu diubah sama sekali.

5. **Alur Verifikasi & Commit:**
   - Setiap perubahan wajib diverifikasi live di client Roblox target (`0` error & `0` warning di Developer Console, seluruh UI/telemetry ter-update real-time, cleanup bersih saat reload).
   - Pastikan `AGENTS.md`, `README.md`, dan versi di `core/registry.lua` selalu sinkron dengan perubahan terbaru.
   - Gunakan `git -c http.sslBackend=openssl push origin HEAD` saat push dari Windows jika default `schannel` mengalami `SEC_E_UNTRUSTED_ROOT`.
