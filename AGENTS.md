# QUANTUMBLOXHUB — Architecture & Development Rules

## Arah Proyek (sejak 2026-12-30)

Cloud SDK (`wsrb-sdk/*`) sudah dihentikan dan dihapus dari repo ini dan dari website. Jangan menambahkannya lagi tanpa permintaan Owner. Fokus proyek ada dua, dengan sistem yang terpisah supaya pembaruan salah satunya tidak merusak yang lain:

- **Track A — Executor Scripts (Windows `Real` / `Wave` / `AWP` & Android `Arceus X` / `Delta` / `Codex`):**
  - Menggunakan `main.lua` + `core/*` + `games/<slug>.lua` (Lua executor penuh dengan `game`, `task`, `getgenv`, `loadstring`).
  - **Satu-satunya format loader resmi (1 baris, tanpa key):**
    ```lua
    loadstring(game:HttpGet("https://quantumbloxhub.my.id/api/loader/<slug>"))()
    ```
  - Loader lama yang masih berisi `_G.qbh_key` tetap jalan; key-nya diabaikan. Tidak ada lagi `WSRB Universal`.
  - Dikontrol sepenuhnya dari **HUD di dalam game** (`core/hud.lua` + `core/settings.lua`; pengaturan disimpan per akun di `qbh_settings_<gameId>_<UserId>.json`, skrip tidak menerima `remoteConfig` dari server).
  - **Tidak melapor ke website.** `core/telemetry.lua` hanya membaca FPS & ping untuk HUD; `registerProvider`, `onVersionSync`, `pushEvent`, dan `pushNow` adalah fungsi kosong yang tetap ada karena dipanggil modul game.
- **Track B — Universal Script:**
  - Untuk cloud farm seperti ZeroFarm (`farm.zeropoint.to`) dan WSRB (`wsrb.org`), dengan sistem berbeda dari Track A. Kodenya ada di `universal/*`, satu file mandiri per script (tanpa `core/*`, tanpa HUD).
  - `universal/my-anime-mine-kaitun.lua` (v1.1.0): akun fresh yang belum selesai tutorial sampai zona terbaru. Butuh lingkungan yang punya `game` (di WSRB pakai folder Universal, bukan SDK).
  - Harga, research, pickaxe, dan unit dibaca langsung dari `MineConfig`, `Items`, dan `AscenderOdds` saat berjalan, jadi zona baru tidak perlu update script. Tabel Z1-Z17 di dalam file hanya cadangan bila platform tidak bisa membuka modul game.
  - **Mode ringan (poin WSRB):** aktif otomatis bila ada tabel `WService` (atau `LightMode = true`): FPS diturunkan, script/menu/efek/plot lain milik game dibuang. `universal/my-anime-mine-kaitun-wsrb.lua` menambah blok `@wservice.boot` supaya semua itu tidak pernah dimuat; teksnya disalin ke `src/lib/kaitun-boot.ts` di website, ubah keduanya bersama. Bila cash diam, script game dinyalakan lagi (5 menit) atau akun masuk ulang tanpa boost (10 menit).
  - Loader: `https://quantumbloxhub.my.id/api/loader/my-anime-mine-kaitun`.
  - Loadernya tampil di halaman Loaders website (`src/lib/loaders.ts`), rilisnya di Changelogs dengan jenis `universal`.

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
├── universal/                      # [Track B] Script cloud farm, satu file mandiri per script
│   ├── my-anime-mine-kaitun.lua    # My Anime Mine Universal Kaitun (v1.1.0)
│   └── my-anime-mine-kaitun-wsrb.lua # Loader yang sama + blok boost WSRB
├── assets/
│   └── logo.png                    # Official QB brand logo (loaded via getcustomasset with safe fallback)
├── AGENTS.md                       # Architecture, track isolation, security & verification rules
└── README.md                       # Loader guide and website overview
```

## Prinsip Isolasi & Keamanan

1. **Zero Cross-Contamination (Antar-Game & Antar-Platform):**
   - **Isolasi Track A vs Track B:** Kode Executor (`main.lua`, `core/*`, `games/*`) dan kode Universal Script nanti tidak boleh saling bergantung. Mengerjakan salah satunya tidak boleh mengubah yang lain kecuali diminta secara eksplisit.
   - **Isolasi Antar-Game:** Dilarang menaruh kode spesifik game (remote name, path HUD, modul `ReplicatedStorage` khusus game, loop farm/trade) di `main.lua` atau `core/*`. Setiap game wajib berada di file terpisah di `games/<slug>.lua` dengan `M.init(ctx)` dan standalone guard (`if not genv.__QBX_ROUTER_LOADING then M.init() end`).
   - Saat mengerjakan satu modul game, **jangan menyentuh** modul game lain (`own-a-world.lua`, `toilet-tower-defense.lua`, `my-anime-mine.lua`, `anime-pixel-legends.lua`) maupun file `core/*` tanpa alasan teknis yang jelas.

2. **Lifecycle, Thread Safety & Cleanup Wajib:**
   - Semua event connection pada Track A harus didaftarkan lewat `STATE.connect(signal, fn)`.
   - Semua loop harus memeriksa `while STATE.alive() do` dan menggunakan *run-token* / *cancellation token* untuk fitur yang dapat di-toggle agar tidak ada zombie thread.
   - Semua resource tambahan (GUI custom, listener game, reset state, timer) wajib didaftarkan lewat `STATE.onCleanup(fn)`.
   - **Encoding & Safe Loader:** Semua file `.lua` wajib UTF-8 **tanpa BOM** (zero `U+FEFF` / smart quotes). Gunakan `safeLoad` di `main.lua` dengan strip BOM dan fallback `loadstring` / `getgenv().loadstring` / `load`.
   - **Anti-Cheat & Thread Identity:**
     - Pada map dengan Adonis anti-cheat (seperti **My Anime Mine**), dilarang memasang `hookmetamethod` / `__namecall` hook; gunakan modul/event resmi game (`GameState.SendEvent` / `ListenToEvent`).
     - **Check Availability First (Zero Spam):** Seluruh otomatisasi (`Auto Buy Selected Pickaxes`, `Auto Equip Best Miners`, `Auto Upgrade`, `Auto Roll Until Target`, `Auto Take Chest`, `Auto Claim Index Rewards`, `Auto Sell`, `Smart Trial`) wajib memverifikasi ketersediaan/stok/syarat terlebih dahulu sebelum mengirim event dan menerapkan cooldown/backoff bila gagal atau *sold out*.
     - Memanggil fungsi `ModuleScript` game menurunkan Luau thread identity ke `2` (`LocalScript`), sehingga pembaruan GUI pada thread yang sama gagal (`lacking capability Plugin`). Gunakan **Pure-Executor HUD Bridge** (simpan state di tabel/variabel Lua biasa dan flush hanya pada `RunService.RenderStepped` murni executor).

3. **Website (`https://quantumbloxhub.my.id` — `v3.3.0`):**
   - Repo `QUANTUMBLOXHUB-WEBSITE`; aturan lengkapnya ada di `AGENTS.md` repo itu. Halaman: Home, Loaders (Owner & Admin), Changelogs, Performance (Owner), Settings.
   - Versi skrip yang tampil di website berasal dari `src/lib/changelogs.ts`.
   - Hitungan bot, health tiers, dan remote control sudah dihapus. Jangan menambahkannya lagi tanpa permintaan Owner.

4. **Otorisasi & Keamanan:**
   - **Peran:** Owner/Dev (`Discord ID 1144616822969217184` / `QBH_OWNER_DISCORD_IDS`) membuka semuanya. Admin (`1220158172174618674`) membuka halaman Loaders. Member hanya melihat changelog.
   - **Tanpa License Key (sejak 2026-12-29):** Skrip ini privat, jadi sistem lisensi dihapus dari executor dan website. Jangan menambahkannya lagi tanpa permintaan Owner. `POST /api/licenses/verify` wajib tetap ada dan menjawab `REVOKED` dengan pesannya, supaya file SDK lama yang masih memakai lisensi berhenti. Data lisensi dan data bot lama di storage tidak boleh dihapus tanpa izin Owner.
   - **Zero Secret Leakage:** Dilarang keras menyimpan, mencetak, atau men-commit API key (`WSRB_API_KEY`, `GITHUB_STORAGE_TOKEN`, token, atau secret) di source code Lua, client bundle, log publik, maupun response.

5. **Konvensi UI, Bahasa & Verifikasi:**
   - Seluruh UI user-facing (in-game & website) menggunakan **Bahasa Inggris (`English`)** yang konsisten, ringkas, dan profesional.
   - Setiap perubahan Track A wajib diverifikasi tanpa error di client Roblox target; setiap perubahan website wajib lulus `npm run verify:assets`, `npm run typecheck`, dan `npm run build` (exit code `0`).
   - Gunakan `git -c http.sslBackend=openssl push origin HEAD` saat push dari Windows jika default `schannel` mengalami `SEC_E_UNTRUSTED_ROOT`.
