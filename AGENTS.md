# QUANTUMBLOXHUB — Architecture & Development Rules

## Arsitektur Multi-Map Modular (Web-Controlled + Minimalist In-Game HUD)

```text
QUANTUMBLOXHUB/
├── main.lua                        # Central router, PlaceId/Wrong Loader check, License Gate, safeLoad (BOM-safe)
├── core/
│   ├── lifecycle.lua               # Reload-safe STATE, event cleanup, __namecall hook, anti-duplicate
│   ├── ui.lua                      # WindUI loader, QuantumBlue theme, assets/logo.png loader, common Settings
│   ├── hud.lua                     # Wide Responsive Workspace HUD (v4.2.0) + Mobile Multi-Tab Pill & Ghost Mode
│   ├── registry.lua                # Mapping PlaceId / GameId -> isolated game module
│   ├── license.lua                 # Mandatory License Gate UI (supports 1-line loader & optional _G.qbh_key + Redeem check)
│   └── telemetry.lua               # Adaptive heartbeat + piggybacked Web Remote Config sync + appliedRemoteRevision + serverPlayers
├── games/
│   ├── own-a-world.lua             # Isolated module: Own A World (v1.6.8, currently disabled on dashboard)
│   ├── toilet-tower-defense.lua    # Isolated module: Toilet Tower Defense (v2.5.0, currently disabled on dashboard)
│   ├── my-anime-mine.lua           # Isolated module: My Anime Mine (v2.8.5 — Web-Controlled + Minimalist HUD)
│   └── anime-pixel-legends.lua     # Isolated module: Anime Pixel Legends (v1.3.9 — Web-Controlled + Minimalist HUD)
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
     - **Check Availability First (Zero Spam):** Seluruh otomatisasi (`Auto Buy Selected Pickaxes` via `MineStock.GetRemaining` + `UnlockedZones` + `PickaxeObtainable`, `Auto Equip Best Miners`, `Auto Upgrade`, `Auto Roll Until Target`, `Auto Take Chest`, `Auto Claimed Rewards Index`, `Auto Sell`) wajib memverifikasi ketersediaan/stok/syarat terlebih dahulu sebelum mengirim event dan menerapkan cooldown/backoff bila gagal atau *sold out*.
     - Memanggil fungsi `ModuleScript` game menurunkan Luau thread identity ke `2` (`LocalScript`), sehingga pembaruan GUI pada thread yang sama gagal (`lacking capability Plugin`). Gunakan **Pure-Executor HUD Bridge** (simpan state di tabel/variabel Lua biasa dan flush hanya pada `RunService.RenderStepped` murni executor).

3. **Arsitektur Web-Controlled Automation & Minimalist HUD:**
   - **Kontrol Fitur via Website (`https://quantumbloxhub-dashboard.vercel.app`):**
     - Modul publik aktif saat ini pada website adalah **`My Anime Mine`** dan **`Anime Pixel Legends`** (`toilet-tower-defense` dan `own-a-world` masih diset `enabled: false` di `src/lib/games.ts` sehingga tersembunyi dari seluruh UI, navigasi, loader, dan API publik sampai proyeknya dilanjutkan kembali).
     - Modul **`Anime Pixel Legends`** (`PlaceId 127888232241302` / `GameId 10774764208`, `ownerOnly: false`) kini terbuka untuk seluruh user terautentikasi yang memiliki license key ter-redeem (navigasi, tracker, remote control 8 kategori *Starter & Codes, Farm, Economy, Event, Heroes, Guild, Auction, Trade*, loader publik `/api/loader/anime-pixel-legends`, dan API telemetry/remote terisolasi per `ownerId`).
     - Navigasi per map di `Active Accounts`: **`TRACKER`**, **`REMOTE CONTROL`**, **`HISTORY`** (Card Line dengan `Show All` / `Off All` & ikon resmi), dan **`CHANGELOGS`** (riwayat versi resmi per map dengan sinkronisasi versi otomatis ke UI in-game).
     - Panel **REMOTE CONTROL** (`My Anime Mine`):
       - **`TARGET ROBLOX ACCOUNT SCOPE`**: kontrol **`SHOW / UNSHOW`** (default **`UNSHOW`** dengan ringkasan header termasuk jumlah bot *Pushed*), default pemilihan **`NO SELECT ACCOUNTS`**, tata letak grid multi-bot dengan badge profil aktif per akun, **`Set Default Profile`** (badge `DEFAULT`), **`Auto Assign Profile to New Bots`** (otomatis menerapkan Default Profile ke bot baru saat heartbeat pertama), tombol **`Push to Roblox`** untuk menugaskan *Saved Configuration Profile* ke target akun/bot, serta kontrol **`Unpush`** (baik per kartu akun yang sudah ter-push maupun *bulk* scope di sebelah `PUSH TO ROBLOX`) yang menghapus assignment dan mengirim revisi standby all-OFF sehingga skrip Roblox menghentikan loop aktif dengan aman sebelum konfigurasi baru di-push.
       - **`CONFIGURATION SETTINGS`**: default seluruh toggle **`OFF`** dan seluruh multi-select **`NO SELECTS`** (`No Select Accounts`, `No Selected Rarities`, `No Selected Zones`, `0 Items`), subjudul pemisah di bawah `TARGET ROBLOX ACCOUNT SCOPE` dengan aksi terpisah **`Save`** / **`Save as New`** (Named Configuration Profiles seperti `CONFIG AUTO TRADE`), diikuti empat modul script terpadu dengan kontrol **`SHOW / UNSHOW`** (default **`UNSHOW`**):
         1. **`AUTO TRADE`** (sub-panel default **`COLLAPSE ALL`**: `Target Player & Trade Modes` dengan **`Trade Priority`** `AUTO TRADE ITEM First` vs `AUTO TRADE INDEX First`, `Filter Rarity Units`, `Auto Trade Index Zones` dengan sinkronisasi terpadu `Inventory` + `Slot Bar (1, 2, ...)` & default `No Selected Zones`, serta `Auto Trade Item` dengan *live scope sync*, *search/status filter*, dan `Expand All / Collapse All`).
         2. **`MINING FARM`** (default `UNSHOW`, seluruh toggle `OFF`: `Auto Tap Rocks (Any Distance)`, `Tap Target` (`Lowest HP` / `Highest HP`), `Auto Take Chest (Remote)`, slider `Take Chest Interval (s)`, `Auto Focus Crew on Special Rocks`, `Auto Tutorial (New Accounts)`, dan tombol aksi `Hold Pickstorm`).
         3. **`AUTO SELL`** (default `UNSHOW`, seluruh toggle sell `OFF`: `Auto Sell Ores (Hub Hop)`, slider `Sell Interval (s)`, `Stay at Sell Stand (Taps Still Land)`, `Also Sell Crate Junk`, `Also Sell Bag Characters`, searchable dropdown `Character Rarities To Sell` (`Search...` + `Common`..`Scaled`), serta guard `Keep Leveled / Mutated Characters`; sebelum `MineSellItems` karakter wajib berada di dalam jangkauan `SellPrompt` *item buyer* (`travelToSellStand` + verifikasi posisi stabil, verifikasi inventory berkurang, backoff `10s`→`60s` bila ditolak, mutex `sellTravelActive` dengan `Stay at Sell Stand`, pause di Trade Hub/sesi trade, lalu kembali ke posisi awal).
         4. **`CREW`** (default `UNSHOW`, sub-panel default **`COLLAPSE ALL`** — **Crew Management**: `Auto Equip Best Miners`, slider `Equip Best Interval (s)`, tombol aksi `Equip Best Now`, `Auto Buy Selected Pickaxes`, searchable dropdown `Pickaxes To Buy` (`Search...`, default `None Selected`), slider `Max Owned Per Pickaxe`, `Auto Equip Best Pickaxes`, `Smart Growth (Train One Miner)`, tombol aksi `Preview Better Miner (No Changes)`, `Auto Equip Best Aces + Ace Keys (Z13+)`; **Auto Upgrade (Cheapest First)**: `Upgrade Damage Level`, `Upgrade Walk Speed`, `Upgrade Mining Speed`, slider `Keep Money Reserve (%)`, `Max Damage Level`, `Max Walk Speed Level`, `Max Mining Speed Level`; serta **Auto Mutation Roll**: `Auto Roll Until Target`, searchable dropdown `Target Mutation (Or Better)` (`Bronze`..`Paradox`), dan searchable multi-select `Miner Slots To Roll` (`M1`–`M12`)).
         5. **`SUMMON`** (default `UNSHOW`, sub-panel default **`COLLAPSE ALL`** — **Summon & Enchant**: `Auto Summon (Uses Scrolls)`, `Auto Roll Enchant Until Target`, searchable dropdown `Target Enchant (Or Better)` (`Blazing`..`Cosmic`), `Auto Equip Best Enchants`, dan `Roll / Summon x10 (When Game Enables It)` dengan cek stok & fallback aman ke x1).
         6. **`PROGRESS`** (default `UNSHOW`, sub-panel default **`COLLAPSE ALL`** — **Research Tree**: `Auto Research (Cheapest Node First)`, `Auto Upgrade Tap Power`, `Auto Buy Miner Slots`; **Zones**: `Auto Unlock & Move To Best Zone`, `Auto Colossus (Max Level)`, dropdown `Travel Zone` (`Z1 The Underground`..`Z16 Glasslake`), tombol aksi `Go To Selected Zone` (`Travel`); **Plot & Gear**: `Auto Expand Plot (Annex)`, `Auto Equip Best Gear`, tombol aksi `Teleport To Plot` (`Go`), dan `Teleport To Hub` (`Go`)).
         7. **`REWARDS`** (default `UNSHOW`, sub-panel default **`COLLAPSE ALL`** — **Free Rewards**: `Auto Redeem Codes` (deduplikasi per sesi via `UseCode`), `Auto Daily Spin` (cek `mg.DailySpin.NextAt` vs `ServerClock.Now()` agar zero spam toast), `Auto Claim Index Rewards` (sinkron dengan `MineIndexClaim` tanpa duplikasi loop), `Auto Claim Mailbox` (`ClaimMailboxReward`), `Auto Claim Daily Quests` (`MineDailyQuestClaim`), `Auto Claim Group Buff (2x Damage)` (cek `IsInGroup` + session guard agar zero spam toast), `Auto Decline Gift Requests` (event-driven via `bindGameEvent`); **Codes**: input teks `Custom Code` (`Enter code`) & tombol aksi `Redeem Custom Code` (`Redeem`)).
         8. **`PERFORMANCE & SETTINGS`** (default `UNSHOW`, sub-panel default **`COLLAPSE ALL`**, seluruh toggle default `OFF` — **Performance & AFK**: `Anti AFK` via `LocalPlayer.Idled` + `VirtualUser`, `FPS Boost` reversible dengan *weak-key table* + `MineLagToggles`, `Low Graphics` reversible `SmoothPlastic` / `Level01`, serta `Auto Reconnect` via `GuiService.ErrorMessageChanged` + `TeleportService` untuk pemulihan Error 256/277/279).
     - **Centralized Item & Unit Asset Registry:** `src/lib/game-assets.ts` + `src/lib/my-anime-mine-assets.json` (835 aset resmi item, potion, elixir, charm, dan seluruh unit) dengan proxy edge-cached `/api/roblox/asset-icon`, normalisasi varian/tier otomatis (`(Shiny)`, `(Warped)`, `I/II/III`), serta fallback SVG tematik (tanpa placeholder titik kosong).
   - **Minimalist In-Game HUD (`core/hud.lua`):**
     - Sidebar tunggal **`Dashboard`**, font seragam `GothamSSm`, ikon vektor geometris murni (tanpa glyph Unicode kotak), badge **`CONNECTED`** bersih, sinkronisasi nomor versi otomatis (`hud.setVersion`), responsif Fullscreen & Windowed (`UIScale` + `ViewportSize`), serta mode **Minimize ke Top-Center Pill** dengan **Total Runtime** real-time & Quick-Peek Dropdown.
   - **Hemat Kuota Vercel & Stabilitas Telemetry:** Remote config dan `latestVersion` diboncengkan (*piggybacked*) pada respon `POST /api/telemetry/push` (0 polling tambahan), ditambah 1 *ack heartbeat* ringan (`appliedRemoteRevision`). Heartbeat berjalan pada coroutine terisolasi (thread identity `8`) dengan interval adaptif `15s` aktif / `25s` idle dan ambang batas offline server `75s`. Saldo **Cash / Money (`$`)** (`currencyFormatted`) dipisahkan secara ketat dari **Gems** (`specialCurrencies.gems`).

4. **Lisensi, Otorisasi & Keamanan:**
   - **Owner-Only Key Generation:** Hanya akun Owner (`Discord ID 1144616822969217184` / `QBH_OWNER_DISCORD_IDS` / `QBH_OWNER_USERNAMES`) yang dapat men-generate, melihat full key (AES-256-GCM), merevoke, atau menghapus lisensi.
   - **Mandatory User Redeem:** User wajib me-redeem key `QBH-XXXX-XXXX-XXXX` di dashboard sebelum loader dapat dieksekusi (`POST /api/licenses/verify` menolak key berstatus `UNREDEEMED`).
   - **Zero Secret Leakage:** Jangan pernah menyimpan atau mengekspor secret/API key/token di source code Lua publik maupun client bundle.

5. **Konvensi UI, Bahasa & Verifikasi:**
   - Seluruh UI user-facing (in-game & website) menggunakan **Bahasa Inggris (`English`)** yang konsisten, ringkas, dan profesional.
   - Setiap perubahan wajib diverifikasi live di client Roblox target (`0` error & `0` warning di Developer Console) serta `npm run verify:assets`, `npm run typecheck`, dan `npm run build` lulus tanpa error di proyek website.
   - Gunakan `git -c http.sslBackend=openssl push origin HEAD` saat push dari Windows jika default `schannel` mengalami `SEC_E_UNTRUSTED_ROOT`.
