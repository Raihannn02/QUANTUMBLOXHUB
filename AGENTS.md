# QUANTUMBLOXHUB — Architecture & Development Rules

## Arsitektur Multi-Map Modular (Web-Controlled + Minimalist In-Game HUD)

```text
QUANTUMBLOXHUB/
├── main.lua                        # Central router, PlaceId/Wrong Loader check, License Gate, safeLoad (BOM-safe)
├── core/
│   ├── lifecycle.lua               # Reload-safe STATE, event cleanup, __namecall hook, anti-duplicate
│   ├── ui.lua                      # WindUI loader, QuantumBlue theme, assets/logo.png loader, common Settings
│   ├── hud.lua                     # Wide Responsive Workspace HUD (v4.1.0) + Top-Center Runtime Pill + CONNECTED badge
│   ├── registry.lua                # Mapping PlaceId / GameId -> isolated game module
│   ├── license.lua                 # Mandatory License Gate UI (supports 1-line loader & optional _G.qbh_key + Redeem check)
│   └── telemetry.lua               # Adaptive heartbeat + piggybacked Web Remote Config sync + appliedRemoteRevision + serverPlayers
├── games/
│   ├── own-a-world.lua             # Isolated module: Own A World (v1.6.8)
│   ├── toilet-tower-defense.lua    # Isolated module: Toilet Tower Defense (v2.5.0)
│   └── my-anime-mine.lua           # Isolated module: My Anime Mine (v2.0.0 — Web-Controlled AUTO TRADE + Workspace HUD)
├── assets/
│   └── logo.png                    # Official QB brand logo (loaded via getcustomasset with safe fallback)
├── AGENTS.md                       # Architecture, isolation, security & verification rules
└── README.md                       # Loader URLs, Web Dashboard workflow & supported games
```

## Prinsip Isolasi & Keamanan

1. **Zero Cross-Contamination:**
   - Dilarang menaruh kode spesifik game (remote name, path HUD, modul `ReplicatedStorage` khusus game, loop farm/trade) di `main.lua` atau `core/*`.
   - Setiap game wajib berada di file terpisah di `games/<slug>.lua` dengan fungsi `M.init(ctx)` dan standalone fallback guard (`if not genv.__QBX_ROUTER_LOADING then M.init() end`).
   - Saat mengerjakan satu modul game, **jangan menyentuh** modul game lain (`own-a-world.lua`, `toilet-tower-defense.lua`, `my-anime-mine.lua`) maupun file `core/*` kecuali benar-benar diperlukan dengan alasan teknis yang jelas.

2. **Lifecycle, Thread Safety & Cleanup Wajib:**
   - Semua event connection harus didaftarkan lewat `STATE.connect(signal, fn)`.
   - Semua loop harus memeriksa `while STATE.alive() do` dan menggunakan *run-token* / *cancellation token* untuk fitur yang dapat di-toggle agar tidak ada zombie thread.
   - Semua resource tambahan (GUI custom, listener game, reset state, timer) wajib didaftarkan lewat `STATE.onCleanup(fn)`.
   - **Encoding & Safe Loader:** Semua file `.lua` wajib UTF-8 **tanpa BOM** (zero `U+FEFF` / smart quotes). Gunakan `safeLoad` di `main.lua` dengan strip BOM dan fallback `loadstring` / `getgenv().loadstring` / `load`.
   - **Anti-Cheat & Thread Identity:**
     - Pada map dengan Adonis anti-cheat (seperti **My Anime Mine**), dilarang memasang `hookmetamethod` / `__namecall` hook; gunakan modul/event resmi game (`GameState.SendEvent` / `ListenToEvent`).
     - Memanggil fungsi `ModuleScript` game menurunkan Luau thread identity ke `2` (`LocalScript`), sehingga pembaruan GUI pada thread yang sama gagal (`lacking capability Plugin`). Gunakan **Pure-Executor HUD Bridge** (simpan state di tabel/variabel Lua biasa dan flush hanya pada `RunService.RenderStepped` murni executor).

3. **Arsitektur Web-Controlled Automation & Minimalist HUD:**
   - **Kontrol Fitur via Website (`https://quantumbloxhub-dashboard.vercel.app`):**
     - Navigasi per map di `Active Accounts`: **`TRACKER`**, **`REMOTE CONTROL`**, **`HISTORY`** (Card Line dengan `Show All` / `Off All` & ikon resmi).
     - Panel **REMOTE CONTROL** (`My Anime Mine`): section terpadu **`AUTO TRADE`** mencakup `Target Player` (dropdown otomatis dari `serverPlayers`), `Auto Accept Trade`, `Auto Ready & Confirm`, `Auto Trade Index`, `Auto Trade Back Index`, `Anti-AFK`, `Filter Rarity Units (Multi-Select)`, `Auto Trade Index Zones (Multi-Select)` dengan nama zone resmi (`Zone 1 — The Underground` s.d. `Zone 16 — Glasslake`), serta **`AUTO TRADE ITEM`** berbasis stok inventory asli (`real data`).
   - **Minimalist In-Game HUD (`core/hud.lua`):**
     - Sidebar tunggal **`Dashboard`**, font seragam `GothamSSm`, ikon vektor geometris murni (tanpa glyph Unicode kotak), badge **`CONNECTED`** bersih, responsif Fullscreen & Windowed (`UIScale` + `ViewportSize`), serta mode **Minimize ke Top-Center Pill** dengan **Total Runtime** real-time & Quick-Peek Dropdown.
   - **Hemat Kuota Vercel:** Remote config diboncengkan (*piggybacked*) pada respon `POST /api/telemetry/push` (0 polling tambahan), ditambah 1 *ack heartbeat* ringan (`appliedRemoteRevision`) agar status `Pending` → `Applied` akurat.

4. **Lisensi, Otorisasi & Keamanan:**
   - **Owner-Only Key Generation:** Hanya akun Owner (`Discord ID 1144616822969217184` / `QBH_OWNER_DISCORD_IDS` / `QBH_OWNER_USERNAMES`) yang dapat men-generate, melihat full key (AES-256-GCM), merevoke, atau menghapus lisensi.
   - **Mandatory User Redeem:** User wajib me-redeem key `QBH-XXXX-XXXX-XXXX` di dashboard sebelum loader dapat dieksekusi (`POST /api/licenses/verify` menolak key berstatus `UNREDEEMED`).
   - **Zero Secret Leakage:** Jangan pernah menyimpan atau mengekspor secret/API key/token di source code Lua publik maupun client bundle.

5. **Konvensi UI, Bahasa & Verifikasi:**
   - Seluruh UI user-facing (in-game & website) menggunakan **Bahasa Inggris (`English`)** yang konsisten, ringkas, dan profesional.
   - Setiap perubahan wajib diverifikasi live di client Roblox target (`0` error & `0` warning di Developer Console) serta `npm run verify:assets`, `npm run typecheck`, dan `npm run build` lulus tanpa error di proyek website.
   - Gunakan `git -c http.sslBackend=openssl push origin HEAD` saat push dari Windows jika default `schannel` mengalami `SEC_E_UNTRUSTED_ROOT`.
