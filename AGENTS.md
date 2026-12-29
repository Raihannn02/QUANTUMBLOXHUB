# QUANTUMBLOXHUB — Architecture & Development Rules

## Arsitektur Dual-Track Terpisah (Executor Windows/Android vs Cloud Native SDK)

QUANTUMBLOXHUB memisahkan secara ketat **2 jalur runtime independen** agar pembaruan pada salah satu platform **tidak pernah merusak atau mengganggu** platform lainnya:

- **Track A — Executor Scripts (Windows `Real` / `Wave` / `AWP` & Android `Arceus X` / `Delta` / `Codex`):**
  - Menggunakan `main.lua` + `core/*` + `games/<slug>.lua` (Lua executor penuh dengan `game`, `task`, `getgenv`, `loadstring`).
  - **Satu-satunya format loader resmi (1 baris, tanpa key):**
    ```lua
    loadstring(game:HttpGet("https://quantumbloxhub.my.id/api/loader/<slug>"))()
    ```
  - Loader lama yang masih berisi `_G.qbh_key` tetap jalan; key-nya diabaikan. Tidak ada lagi `WSRB Universal`.
  - Dikontrol sepenuhnya dari **HUD di dalam game** (`core/hud.lua` + `core/settings.lua`; pengaturan disimpan per akun di `qbh_settings_<gameId>_<UserId>.json`, skrip tidak menerima `remoteConfig` dari server).
  - **Tidak melapor ke website.** `core/telemetry.lua` hanya membaca FPS & ping untuk HUD; `registerProvider`, `onVersionSync`, `pushEvent`, dan `pushNow` adalah fungsi kosong yang tetap ada karena dipanggil modul game.
- **Track B — Cloud Headless Native SDK (`wsrb-sdk/<slug>/*` — Wajib untuk `wsrb.org`, `farm.zeropoint.to`, & platform SDK serupa):**
  - Menggunakan **100% Native SDK API (`api.*`)** — tanpa `loadstring`, tanpa `getgenv`, tanpa `game`, tanpa `LocalScript` bawaan game (`1 script running`, target **`1.0 tab`**, live avg `~57 kbps`, `0` compute tabs).
  - Dikonfigurasi langsung di **Settings** platform SDK (`sdk.json`) dan dipantau melalui **Track Stats** bawaan platform (`$...Qitg` game suffixes, kolom `TradeStatus` `Unlocked`/`Locked`, + KPI layout).
  - **Tidak melapor ke website.** Ping kehadiran (`/api/sdk/ping`) dihapus. Yang masih dipakai SDK: `/api/roblox/avatar`, `/api/sdk/ps-queue`, dan `/api/sdk/apl-codes` (wajib tetap publik).

```text
QUANTUMBLOXHUB/
├── main.lua                        # [Track A] Central router, PlaceId/Wrong Loader check, safeLoad (BOM-safe)
├── core/                           # [Track A] Executor runtime core (Windows & Mobile ONLY)
│   ├── lifecycle.lua               # Reload-safe STATE, event cleanup, anti-duplicate
│   ├── ui.lua                      # WindUI loader, QuantumBlue theme, assets/logo.png loader
│   ├── hud.lua                     # HUD bersama (v5.0.0, gaya Chop a Tree): HUD.create untuk modul farm, HUD.window untuk modul trade, bar kecil + Ghost Bar
│   ├── settings.lua                # Schema-driven settings pages + per-account settings file (tanpa kode spesifik game)
│   ├── registry.lua                # Mapping PlaceId / GameId -> isolated game module
│   ├── wrong_loader.lua            # Window shown when a loader runs in the wrong game
│   └── telemetry.lua               # FPS & ping lokal untuk HUD (tidak mengirim data)
├── games/                          # [Track A] Isolated Executor game modules (Windows & Android ONLY)
│   ├── own-a-world.lua             # Isolated module: Own A World (v1.6.8, disabled on dashboard: enabled: false)
│   ├── toilet-tower-defense.lua    # Isolated module: Toilet Tower Defense (v2.5.0, disabled on dashboard: enabled: false)
│   ├── my-anime-mine.lua           # Isolated module: My Anime Mine (v2.9.0 — In-Game HUD Settings)
│   ├── my-anime-mine-main-trade.lua # Isolated module: My Anime Mine Main Acc Trade (v1.6.0 — In-Game Native HUD, Cross-Zone 8-Slot + 2-Way Swap, trades only with chosen usernames so public servers are safe; "Everyone Here" is never saved)
│   ├── my-anime-mine-bot-trade.lua # Isolated module: My Anime Mine Bot Trade (v1.1.0 — In-Game Native HUD, bot-side 4-phase harvest to Main Acc)
│   └── anime-pixel-legends.lua     # Isolated module: Anime Pixel Legends (v1.5.0 — In-Game HUD Settings)
├── wsrb-sdk/                       # [Track B] Isolated Cloud Native SDK bundles (wsrb.org / farm.zeropoint.to ONLY)
│   ├── my-anime-mine/              # My Anime Mine Farm SDK (v15.2 — 1.0 Tab / Power-Gate Anti-Stuck Z1-Z16, Equip-Before-Sell, Lv 50/200 Caps, M1-M13 Cash Mutation, 100% Rewards, TradeStatus — 0 Trade)
│   ├── my-anime-mine-kaitun/       # My Anime Mine Kaitun SDK (v2.1.3 — Activity log, sells & takes the chest every 40s, defaults in DATA.KAITUN, Auto Z1 to newest zone, new zones detected from MineConfig Zone{n}Active, purchase planner in planner.lua, setting: MaxDamageLevel 70 — 0 Trade)
│   ├── my-anime-mine-trade/        # My Anime Mine Dedicated Trade SDK (v11.2 — UserId Target Match, 2-Way 8-Slot Swap, Crew Lock Guard, Smart Index Claim, 1-by-1 PS Queue, Auto Leave, 1.0 Tab)
│   ├── my-anime-mine-index/        # My Anime Mine Index SDK (v1.1.0 — Complete Index: main lends units to one bot at a time; queue.lua = shared files with one writer each, trade.lua = exact-plan trades settled by inventory change)
│   ├── anime-pixel-legends/        # Anime Pixel Legends Native SDK (v11.2 — sdk.json, main.lua, state.lua, data.lua, features.lua)
│   └── anime-pixel-legends-kaitun/ # Anime Pixel Legends Kaitun SDK (v2.4.2 — 3-Pillar Secret Hunter, Auto Open Guild + Tavern, Online Codes Cache, ScytheMaw Stat, 0-Gem Awakening & SellPetsUpTo, 1.0 Tab)
├── assets/
│   └── logo.png                    # Official QB brand logo (loaded via getcustomasset with safe fallback)
├── AGENTS.md                       # Architecture, dual-track isolation, security & verification rules
└── README.md                       # Dual-track loader guide, Web Dashboard & W Service SDK docs
```

## Prinsip Isolasi & Keamanan

1. **Zero Cross-Contamination (Antar-Game & Antar-Platform):**
   - **Isolasi Track A vs Track B:** Dilarang keras mencampur atau menghubungkan kode **Executor (`main.lua`, `core/*`, `games/*`)** dengan kode **W Service Native SDK (`wsrb-sdk/*`)**. Perubahan fitur, trade, atau UI pada Executor tidak boleh menyentuh `wsrb-sdk/*`, dan perubahan pada `wsrb-sdk/*` tidak boleh menyentuh `games/*` maupun `core/*` kecuali secara eksplisit diminta.
   - **Isolasi Antar-Game:** Dilarang menaruh kode spesifik game (remote name, path HUD, modul `ReplicatedStorage` khusus game, loop farm/trade) di `main.lua` atau `core/*`. Setiap game wajib berada di file terpisah di `games/<slug>.lua` dengan `M.init(ctx)` dan standalone guard (`if not genv.__QBX_ROUTER_LOADING then M.init() end`).
   - Saat mengerjakan satu modul game, **jangan menyentuh** modul game lain (`own-a-world.lua`, `toilet-tower-defense.lua`, `my-anime-mine.lua`, `anime-pixel-legends.lua`) maupun file `core/*` tanpa alasan teknis yang jelas.

2. **Lifecycle, Thread Safety & Cleanup Wajib:**
   - Semua event connection pada Track A harus didaftarkan lewat `STATE.connect(signal, fn)`.
   - Semua loop harus memeriksa `while STATE.alive() do` dan menggunakan *run-token* / *cancellation token* untuk fitur yang dapat di-toggle agar tidak ada zombie thread.
   - Semua resource tambahan (GUI custom, listener game, reset state, timer) wajib didaftarkan lewat `STATE.onCleanup(fn)`.
   - **Encoding & Safe Loader:** Semua file `.lua` (Track A & Track B) wajib UTF-8 **tanpa BOM** (zero `U+FEFF` / smart quotes). Gunakan `safeLoad` di `main.lua` dengan strip BOM dan fallback `loadstring` / `getgenv().loadstring` / `load`.
   - **Anti-Cheat & Thread Identity:**
     - Pada map dengan Adonis anti-cheat (seperti **My Anime Mine**), dilarang memasang `hookmetamethod` / `__namecall` hook; gunakan modul/event resmi game (`GameState.SendEvent` / `ListenToEvent`).
     - **Check Availability First (Zero Spam):** Seluruh otomatisasi (`Auto Buy Selected Pickaxes`, `Auto Equip Best Miners`, `Auto Upgrade`, `Auto Roll Until Target`, `Auto Take Chest`, `Auto Claim Index Rewards`, `Auto Sell`, `Smart Trial`) wajib memverifikasi ketersediaan/stok/syarat terlebih dahulu sebelum mengirim event dan menerapkan cooldown/backoff bila gagal atau *sold out*.
     - Memanggil fungsi `ModuleScript` game menurunkan Luau thread identity ke `2` (`LocalScript`), sehingga pembaruan GUI pada thread yang sama gagal (`lacking capability Plugin`). Gunakan **Pure-Executor HUD Bridge** (simpan state di tabel/variabel Lua biasa dan flush hanya pada `RunService.RenderStepped` murni executor).

3. **Website (`https://quantumbloxhub.my.id` — `v3.0.0`):**
   - Repo `QUANTUMBLOXHUB-WEBSITE`; aturan lengkapnya ada di `AGENTS.md` repo itu. Halaman: Home, Loaders (Owner & Admin), Changelogs, Performance (Owner), Settings.
   - Versi skrip yang tampil di website berasal dari `src/lib/changelogs.ts`. File SDK wajib disalin ke `src/lib/wsrb-sdk.ts` setiap rilis SDK.
   - Hitungan bot (executor maupun Cloud SDK), health tiers, dan remote control sudah dihapus. Jangan menambahkannya lagi tanpa permintaan Owner.

4. **Otorisasi & Keamanan:**
   - **Peran:** Owner/Dev (`Discord ID 1144616822969217184` / `QBH_OWNER_DISCORD_IDS`) membuka semuanya. Admin (`1220158172174618674`) membuka loader dan file SDK. Member hanya melihat changelog.
   - **Tanpa License Key (sejak 2026-12-29):** Skrip ini privat, jadi sistem lisensi dihapus dari executor, SDK, dan website. Jangan menambahkannya lagi tanpa permintaan Owner. `POST /api/licenses/verify` wajib tetap ada dan menjawab `REVOKED` dengan pesan pembaruan, supaya file SDK lama yang masih memakai lisensi berhenti. Data lisensi dan data bot lama di storage tidak boleh dihapus tanpa izin Owner.
   - **Zero Secret Leakage:** Dilarang keras menyimpan, mencetak, atau men-commit API key (`WSRB_API_KEY`, `GITHUB_STORAGE_TOKEN`, token, atau secret) di source code Lua, client bundle, log publik, maupun response.

5. **Konvensi UI, Bahasa & Verifikasi:**
   - Seluruh UI user-facing (in-game, website, & W Service SDK) menggunakan **Bahasa Inggris (`English`)** yang konsisten, ringkas, dan profesional.
   - Setiap perubahan Track A wajib diverifikasi tanpa error di client Roblox target; setiap perubahan Track B wajib lulus `check_script` W Service MCP (`compiled: true, ok: true`) serta sinkronisasi ke `src/lib/wsrb-sdk.ts`; setiap perubahan website wajib lulus `npm run verify:assets`, `npm run typecheck`, dan `npm run build` (exit code `0`).
   - Gunakan `git -c http.sslBackend=openssl push origin HEAD` saat push dari Windows jika default `schannel` mengalami `SEC_E_UNTRUSTED_ROOT`.
