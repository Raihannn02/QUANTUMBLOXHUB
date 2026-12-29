# QUANTUMBLOXHUB — Architecture & Development Rules

## Arsitektur Dual-Track Terpisah (Executor Windows/Android vs Cloud Native SDK)

QUANTUMBLOXHUB memisahkan secara ketat **2 jalur runtime independen** agar pembaruan pada salah satu platform **tidak pernah merusak atau mengganggu** platform lainnya:

- **Track A — Executor Scripts (Windows `Real` / `Wave` / `AWP` & Android `Arceus X` / `Delta` / `Codex`):**
  - Menggunakan `main.lua` + `core/*` + `games/<slug>.lua` (Lua executor penuh dengan `game`, `task`, `getgenv`, `loadstring`).
  - **Satu-satunya format loader resmi (2 baris):**
    ```lua
    _G.qbh_key = "QBH-YOUR-LICENSE-KEY"
    loadstring(game:HttpGet("https://quantumbloxhub.my.id/api/loader/<slug>"))()
    ```
  - Tidak ada lagi `1-Line Loader` dan tidak ada lagi `WSRB Universal`.
  - Dikontrol sepenuhnya dari **HUD di dalam game** (`core/hud.lua` + `core/settings.lua`; pengaturan disimpan per akun di `qbh_settings_<gameId>_<UserId>.json`, skrip tidak menerima `remoteConfig` dari server), dilengkapi, *Adaptive Heartbeat* (`core/telemetry.lua`), dan *Live Batch Monitor*.
  - Mengirim penanda eksplisit **`clientType: "executor"`** dan header **`x-qbh-client: executor`** pada `/api/licenses/verify` serta `/api/telemetry/push` sehingga tercatat eksklusif di **`Global Executor Bots`**.
- **Track B — Cloud Headless Native SDK (`wsrb-sdk/<slug>/*` — Wajib untuk `wsrb.org`, `farm.zeropoint.to`, & platform SDK serupa):**
  - Menggunakan **100% Native SDK API (`api.*`)** — tanpa `loadstring`, tanpa `getgenv`, tanpa `game`, tanpa `LocalScript` bawaan game (`1 script running`, target **`1.0 tab`**, live avg `~57 kbps`, `0` compute tabs).
  - Dikonfigurasi langsung di **Settings** platform SDK (`sdk.json`) dan dipantau melalui **Track Stats** bawaan platform (`$...Qitg` game suffixes, kolom `TradeStatus` `Unlocked`/`Locked`, + KPI layout).
  - **Pemisahan Analitik Ketat (Zero Double Telemetry):** Hanya menghubungi `POST /api/licenses/verify` dengan header **`x-qbh-client: wsrb-sdk`** & **`clientType: "wsrb-sdk"`** (verifikasi 1x asinkron + 7-day cached proof + *presence ping* ter-throttle maks 1x tiap `20m` lintas rejoin via `qbx_last_ping_ts`) sehingga tercatat eksklusif di **`Global SDK Users`**. Endpoint `/api/telemetry/push` menolak request ber-tag `wsrb-sdk`/`cloud-sdk` agar tidak pernah tercampur ke **`Global Executor Bots`**.

```text
QUANTUMBLOXHUB/
├── main.lua                        # [Track A] Central router, PlaceId/Wrong Loader check, License Gate, safeLoad (BOM-safe)
├── core/                           # [Track A] Executor runtime core (Windows & Mobile ONLY)
│   ├── lifecycle.lua               # Reload-safe STATE, event cleanup, anti-duplicate
│   ├── ui.lua                      # WindUI loader, QuantumBlue theme, assets/logo.png loader
│   ├── hud.lua                     # Wide Responsive Workspace HUD (v4.3.0, settings pages + toast) + Mobile Multi-Tab Pill & Ghost Mode
│   ├── settings.lua                # Schema-driven settings pages + per-account settings file (tanpa kode spesifik game)
│   ├── registry.lua                # Mapping PlaceId / GameId -> isolated game module
│   ├── license.lua                 # Mandatory License Gate & _G.qbh_key verification (clientType: "executor")
│   └── telemetry.lua               # Adaptive heartbeat (35s active / 75s idle, failover, clientType: "executor") + serverPlayers
├── games/                          # [Track A] Isolated Executor game modules (Windows & Android ONLY)
│   ├── own-a-world.lua             # Isolated module: Own A World (v1.6.8, disabled on dashboard: enabled: false)
│   ├── toilet-tower-defense.lua    # Isolated module: Toilet Tower Defense (v2.5.0, disabled on dashboard: enabled: false)
│   ├── my-anime-mine.lua           # Isolated module: My Anime Mine (v2.9.0 — In-Game HUD Settings)
│   ├── my-anime-mine-main-trade.lua # Isolated module: My Anime Mine Main Acc Trade (v1.4.1 — In-Game Native HUD, Cross-Zone 8-Slot + 2-Way Swap PS Auto Trade)
│   ├── my-anime-mine-bot-trade.lua # Isolated module: My Anime Mine Bot Trade (v1.0.1 — In-Game Native HUD, bot-side 4-phase harvest to Main Acc)
│   └── anime-pixel-legends.lua     # Isolated module: Anime Pixel Legends (v1.4.0 — In-Game HUD Settings)
├── wsrb-sdk/                       # [Track B] Isolated Cloud Native SDK bundles (wsrb.org / farm.zeropoint.to ONLY)
│   ├── my-anime-mine/              # My Anime Mine Farm SDK (v15 — 1.0 Tab / Power-Gate Anti-Stuck Z1-Z16, Equip-Before-Sell, Lv 50/200 Caps, M1-M13 Cash Mutation, 100% Rewards, TradeStatus — 0 Trade)
│   ├── my-anime-mine-kaitun/       # My Anime Mine Kaitun SDK (v2.1.1 — Activity log, sells & takes the chest every 40s, defaults in DATA.KAITUN, Auto Z1 to newest zone, new zones detected from MineConfig Zone{n}Active, purchase planner in planner.lua, settings: LicenseKey + MaxDamageLevel 70 — 0 Trade)
│   ├── my-anime-mine-trade/        # My Anime Mine Dedicated Trade SDK (v12 — UserId Target Match, 2-Way 8-Slot Swap, Crew Lock Guard, Smart Index Claim, 1-by-1 PS Queue, Auto Leave, 1.0 Tab)
│   ├── my-anime-mine-index/        # My Anime Mine Index SDK (v1.0.1 — Complete Index: main lends units to one bot at a time; queue.lua = shared files with one writer each, trade.lua = exact-plan trades settled by inventory change)
│   ├── anime-pixel-legends/        # Anime Pixel Legends Native SDK (v11 — sdk.json, main.lua, state.lua, data.lua, features.lua)
│   └── anime-pixel-legends-kaitun/ # Anime Pixel Legends Kaitun SDK (v2.4 — 3-Pillar Secret Hunter, Auto Open Guild + Tavern, Online Codes Cache, ScytheMaw Stat, 0-Gem Awakening & SellPetsUpTo, 1.0 Tab)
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

3. **Arsitektur Website Dashboard (`https://quantumbloxhub.my.id` — `v2.6.0`):**
   - **Modul Publik Aktif:** **`My Anime Mine`** (`v2.8.11` Farm & Remote + `v1.4.0` Main Acc Trade PS) dan **`Anime Pixel Legends`** (`v1.3.10`, `ownerOnly: false`). **`toilet-tower-defense`** dan **`own-a-world`** tetap diset `enabled: false` di `src/lib/games.ts` sehingga tersembunyi dari seluruh UI, navigasi, loader, dan API publik.
   - **Navigasi Sidebar Utama:** `Home Hub` → **`Changelogs`** (terpadu: Website Platform, Executor Windows & Mobile, dan Cloud Native SDK) → `Active Accounts` (per map: **`TRACKER`**, **`REMOTE CONTROL`**, dan **`HISTORY`**) → `License Keys` → `Loader Scripts` (`FARM & REMOTE` + `MAIN ACC TRADE (PS)` + `BOT TRADE (PS)` untuk Executor; `FARM SDK` + `KAITUN SDK` + `TRADE SDK` untuk Cloud SDK) → `Performance` (`DEV`, Owner-Only) → `Settings` (tanpa menu `Monitoring`; profil sidebar mendukung avatar Discord OAuth).
   - **Home Hub & Settings:** `Home Hub` menampilkan **`GLOBAL BOTS USER`** (`/api/global-stats`, total gabungan live Executor + Cloud SDK dengan pemisahan metrik Track A vs Track B) serta kartu **`SUPPORTED GAMES`** bersih tanpa badge currency. **`Settings`** menggunakan default optimal (`20s Balanced` / `180s` offline threshold) tanpa menampilkan detail backend internal.
   - **Panel `REMOTE CONTROL` (`My Anime Mine` — Profile-Centric):**
     - **`ROBLOX ACCOUNTS`:** Default tampilan **Compact Grid tanpa avatar** (dengan toggle ke `Card`), sepenuhnya terpisah dari editor profil (memilih/berpindah akun tidak pernah mengubah form `CONFIG SETTINGS`), dilengkapi tombol **`Assign`**, **`Unassign`**, **`Set Default Profile`**, dan **`Auto-Assign Default Profile to New Accounts`**.
     - **`LIVE BATCH MONITOR`:** Hanya menampilkan kartu `LIVE BATCH` untuk akun `online` dengan `liveBatch.active === true` dan `updatedAt <= 90s` (anti-stale / zero ghost card).
     - **`CONFIG SETTINGS`:** Default seluruh toggle **`OFF` (`0 / X ON`)**, profil tersimpan dapat di-**unselect** dengan mengklik kembali chip aktif, dan otomatis **unselect** (kembali ke default kosong) setelah `Save Config` / `Save as New`.
     - **8 Modul Terpadu (`SHOW / HIDE`, default `HIDE`):**
       1. **`AUTO TRADE`:** 3 mode target eksklusif (**`Select a player in server`** dengan live search, **`Manual Input`**, **`Auto Detect Player (PS)`** — default unselected & bisa di-unselect), **`Unit Send Quantity`** (`1` / `Custom` / `All` — default unselected & bisa di-unselect), **`Trade Priority`** (`INDEX First` / `ITEM First` — default unselected & bisa di-unselect), **`Filter Rarity Units`**, **`Auto Trade Index Zones`** (Z1–Z16), dan **`Auto Trade Item`** (default menampilkan 3 item inti `Gems`, `Enchanted Dice`, `Summon Scroll`; item lain muncul via search).
       2. **`MINING FARM`:** `Auto Tap Rocks`, `Tap Target`, `Auto Take Chest`, `Auto Focus Crew`, `Auto Tutorial`.
       3. **`AUTO SELL`:** `Auto Sell Ores (Hub Hop)`, `Stay at Sell Stand`, `Also Sell Crate Junk`, `Also Sell Bag Characters`, `Character Rarities To Sell`, `Keep Leveled / Mutated Characters`.
       4. **`CREW`:** `Auto Equip Best Miners`, `Auto Buy Selected Pickaxes`, `Auto Equip Best Pickaxes`, `Smart Growth`, `Auto Equip Best Aces`, `Auto Upgrade (Cheapest First)`, dan `Auto Mutation Roll`.
       5. **`SUMMON`:** `Auto Summon`, `Auto Roll Enchant Until Target`, `Auto Equip Best Enchants`, `Roll / Summon x10`.
       6. **`PROGRESS`:** `Auto Research`, `Auto Upgrade Tap Power`, `Auto Buy Miner Slots`, `Auto Unlock & Move To Best Zone`, `Auto Colossus`, `Auto Expand Plot`, `Auto Equip Best Gear`, `Teleport To Hub`.
       7. **`REWARDS`:** `Auto Redeem Codes`, `Auto Daily Spin`, `Auto Claim Index Rewards`, `Auto Claim Mailbox`, `Auto Claim Daily Quests`, `Auto Event Claim`, `Smart Infinity Trial (Daily 1x)`.
       8. **`PERFORMANCE & SETTINGS`:** `Anti AFK`, `FPS Boost`, `Low Graphics`, `Auto Reconnect`.
   - **Panel `Performance` (Owner / Dev Only — Di Atas `Settings`):**
     - Menampilkan metrik agregat privasi-aman (zero username pribadi, zero token/secret) dengan pemisahan mutlak 2 jalur: **`Global Executor Bots`** (eksklusif Track A `_G.qbh_key` loader lintas seluruh user, filter aktif 7 hari), **`Global SDK Users`** (eksklusif Track B `wsrb-sdk` / `cloud-sdk`: `Active (35m)`, `SDK Bots (24h)`, `Unique Users`, `Verifies (24h)`, breakdown per 4 bundle SDK: `My Anime Mine Farm SDK`, `My Anime Mine Kaitun SDK`, `My Anime Mine Trade SDK`, `Anime Pixel Legends SDK`), **`Global Health Tiers`** (dengan switcher mode Executor FPS/Ping & Cloud SDK Fleet Health + `Global Avg Health` KPI), **`Storage & Failover Diagnostics`**, dan **`Server Runtime`** (`Dedicated 24/7 (Node.js)`, `Build & Auto-Updater`).
   - **Storage, On-Demand SDK & Production Auto-Deploy:** Menggunakan multi-tier storage gratis (`github-private-storage` / Postgres / Redis failover) dengan circuit breaker, zero-crash fallback, on-demand SDK API (`/api/sdk/[bundleId]` ber-cache CDN + `ETag`), piggybacked Remote Config pada `POST /api/telemetry/push` (`35s` active / `75s` idle, offline threshold `180s`), serta alur rilis website terstruktur melalui **`git push origin main`** ke private repo `QUANTUMBLOXHUB-WEBSITE` (otomatis ter-pull, ter-build dengan rollback guard, dan ter-restart di production server `https://quantumbloxhub.my.id`).

4. **Lisensi, Otorisasi & Keamanan:**
   - **Owner-Only Key Generation & Performance Panel:** Hanya akun Owner (`Discord ID 1144616822969217184` / `QBH_OWNER_DISCORD_IDS` / `QBH_OWNER_USERNAMES`) yang dapat men-generate/revoke/melihat full license key serta mengakses `/api/admin/performance` (`401`/`403` untuk non-owner).
   - **Mandatory User Redeem:** User wajib me-redeem key `QBH-XXXX-XXXX-XXXX` di dashboard sebelum loader (Track A maupun Track B) dapat dieksekusi (`POST /api/licenses/verify` menolak key `UNREDEEMED`).
   - **Zero Secret Leakage:** Dilarang keras menyimpan, mencetak, atau men-commit API key (`WSRB_API_KEY`, `GITHUB_STORAGE_TOKEN`, license key, token, atau secret) di source code Lua, client bundle, log publik, maupun response.

5. **Konvensi UI, Bahasa & Verifikasi:**
   - Seluruh UI user-facing (in-game, website, & W Service SDK) menggunakan **Bahasa Inggris (`English`)** yang konsisten, ringkas, dan profesional.
   - Setiap perubahan Track A wajib diverifikasi tanpa error di client Roblox target; setiap perubahan Track B wajib lulus `check_script` W Service MCP (`compiled: true, ok: true`) serta sinkronisasi ke `src/lib/wsrb-sdk.ts`; setiap perubahan website wajib lulus `npm run verify:assets`, `npm run typecheck`, dan `npm run build` (exit code `0`).
   - Gunakan `git -c http.sslBackend=openssl push origin HEAD` saat push dari Windows jika default `schannel` mengalami `SEC_E_UNTRUSTED_ROOT`.
