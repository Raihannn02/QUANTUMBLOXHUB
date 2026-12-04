-- QUANTUMBLOXHUB: Map Database & Client-Side UI Inspector (v2)
-- Database per-map: profil mekanik, keyword UI, geometri, dan fitur. Modul fitur membaca dari sini.
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")

local MapDatabase = {}

-- ============================================================================
-- PROFIL MAP
-- Tambah map/fitur baru cukup dengan MapDatabase.Register(...) di bawah.
-- Semua teks keyword ditulis lowercase (dibandingkan setelah dibersihkan dari tag & spasi).
-- ============================================================================
MapDatabase.Profiles = {
	OwnAWorld = {
		MapName = "Own A World",
		PlaceIds = {},          -- isi PlaceId asli map bila ingin mengunci; kosong = dipakai sebagai default
		Features = {
			Fishing = {
				Enabled = true,
				-- Alur (dari rekaman gameplay): Set Spot -> Click&Hold di air (power bar vertikal di samping karakter,
				-- lepas saat zona hijau menyala = "PERFECT CAST!") -> banner "Reel In..." -> minigame
				-- "Click & Hold Anywhere!" (bar mengikuti garis "|") -> "GOT IT!" -> popup "CATCH LANDED".
				DefaultHoldMs = 1050,
				ChargeMaxMs = 3600,
				TargetFill = 0.88,
				RodHotbarSlot = 2,          -- QuickBar: 1=Fist, 2=Fishing (terpilih = Brackets kuning)
				CastAimsAtCursor = true,   -- lemparan jatuh di posisi kursor (harus di area air)
				-- Nama elemen asli hasil inspeksi (PlayerGui). Dipakai AutoFishing untuk deteksi akurat.
				Names = {
					QuickBar = "QuickBar",         -- SproutHud.WorldHud.QuickBar (slot ImageButton + Brackets)
					CastMeter = "CastMeter",       -- SproutHud.Dialogs.CastMeter (6x104; fill putih dari bawah; zona hijau 14px di atas)
					FishingInput = "FishingInput", -- ScreenGui layer klik fullscreen
					CatchInput = "CatchInput",     -- FishingInput.CatchInput (TextButton fullscreen)
					ReelPanel = "ReelPanel",       -- SproutHud.Dialogs.ReelPanel
					ReelZone = "ReelZone",         -- bar penangkap (hijau saat jarum di dalam)
					FishNeedle = "FishNeedle"      -- garis "|" (8x60, menjulur di atas/bawah track)
				},
				SpotFallback = { SideOffsetX = 0.06, OffsetY = 0.09 }, -- relatif viewport dari karakter
				UIKeywords = {
					CastButton = "cast",
					ReelBanner = "reel in",
					PerfectText = "perfect cast",
					MinigamePrompt = { "click & hold", "hold anywhere" },
					MinigameSuccess = "got it",
					CatchModal = { "catch landed", "you caught", "got it" }
				},
				PowerMeter = {
					Vertical = true,
					MinWidth = 3, MaxWidth = 65,
					MinHeight = 24, MaxHeight = 280,
					ZoneAtTop = true        -- zona perfect = 14px teratas dari 104px (>= ~86% fill)
				},
				Minigame = {
					TrackMinWidthScale = 0.18,   -- lebar track minimal terhadap lebar viewport
					TrackMinHeight = 12, TrackMaxHeight = 90,
					TrackYRange = { 0.58, 0.95 },
					LineMaxWidth = 14,           -- garis "|" tipis; menjulur di atas/bawah track
					LineMaxHeightScale = 2.2,
					HoldMovesBarRight = true,    -- dikalibrasi otomatis oleh modul bila terbalik
					LookAheadSec = 0.085
				},
				PostCatchDelayMs = 850,
				CatchModalMaxWaitSec = 8
			}
			-- Fitur lain (contoh): AutoCollect = { Enabled = false, ... }, AutoSell = { ... }
		}
	}
}

-- Daftar semua profil yang bisa dicocokkan dengan PlaceId
MapDatabase.Registry = { MapDatabase.Profiles.OwnAWorld }

local function deepMerge(base, extra)
	local out = {}
	for k, v in pairs(base) do
		out[k] = (type(v) == "table") and deepMerge(v, {}) or v
	end
	for k, v in pairs(extra or {}) do
		if type(v) == "table" and type(out[k]) == "table" then
			out[k] = deepMerge(out[k], v)
		else
			out[k] = v
		end
	end
	return out
end

-- Daftarkan map baru atau override profil: MapDatabase.Register({ MapName=..., PlaceIds={123}, Features={...} })
function MapDatabase.Register(profile)
	if type(profile) ~= "table" or type(profile.MapName) ~= "string" then
		return false
	end
	table.insert(MapDatabase.Registry, profile)
	return true
end

function MapDatabase.ResolveProfile(placeId)
	for i = #MapDatabase.Registry, 1, -1 do
		local p = MapDatabase.Registry[i]
		if type(p.PlaceIds) == "table" then
			for _, id in ipairs(p.PlaceIds) do
				if id == placeId then return p end
			end
		end
	end
	return MapDatabase.Profiles.OwnAWorld -- default
end

-- Ambil konfigurasi fitur (mis. "Fishing") untuk map saat ini
function MapDatabase.GetFeature(featureName, placeId)
	local p = MapDatabase.ResolveProfile(placeId or game.PlaceId)
	local f = p and p.Features and p.Features[featureName]
	if f and f.Enabled ~= false then
		return deepMerge(f, {})
	end
	return nil
end

-- ============================================================================
-- PETA CLIENT (kompatibel dengan pemanggilan lama BuildClientMap)
-- ============================================================================
function MapDatabase.BuildClientMap(customPlaceId)
	local placeId = customPlaceId or game.PlaceId
	local profile = MapDatabase.ResolveProfile(placeId)
	local resolvedName = profile.MapName

	pcall(function()
		local info = MarketplaceService:GetProductInfo(placeId)
		if info and info.Name and #info.Name > 0 then
			resolvedName = info.Name
		end
	end)

	local mapped = {
		PlaceId = placeId,
		GameId = game.GameId,
		Name = resolvedName,
		Profile = profile,
		Fishing = MapDatabase.GetFeature("Fishing", placeId),
		ScreenGuis = {},
		CharacterBillboards = {}
	}

	pcall(function()
		local pg = Players.LocalPlayer and Players.LocalPlayer:FindFirstChild("PlayerGui")
		if pg then
			for _, gui in ipairs(pg:GetChildren()) do
				if gui:IsA("LayerCollector") and gui.Name ~= "QUANTUMBLOXHUB" then
					table.insert(mapped.ScreenGuis, gui.Name)
				end
			end
		end
	end)

	pcall(function()
		local char = Players.LocalPlayer and Players.LocalPlayer.Character
		if char then
			for _, obj in ipairs(char:GetDescendants()) do
				if obj:IsA("BillboardGui") or obj:IsA("SurfaceGui") then
					table.insert(mapped.CharacterBillboards, obj.Name)
				end
			end
		end
	end)

	return mapped
end

-- ============================================================================
-- INSPECTOR: dump struktur UI yang sedang tampil (untuk kalibrasi akurat)
-- Pakai saat: (a) power bar muncul, (b) banner Reel In, (c) minigame aktif, (d) popup Catch Landed.
--   local DB = loadstring(game:HttpGet(URL))()
--   print(DB.DumpUI({ "reel in" }))      -- hanya elemen berkaitan teks tsb
--   print(DB.DumpUI())                   -- semua elemen visible (panjang)
-- Hasil juga disalin ke clipboard bila executor mendukung setclipboard.
-- ============================================================================
local function cleanText(s)
	s = tostring(s or "")
	s = string.gsub(s, "<[^>]+>", "")
	return string.lower((string.gsub(s, "^%s*(.-)%s*$", "%1")))
end

local function visibleTree(obj)
	local cur = obj
	while cur and cur ~= game do
		if cur:IsA("GuiObject") and not cur.Visible then return false end
		if cur:IsA("LayerCollector") and not cur.Enabled then return false end
		cur = cur.Parent
	end
	return true
end

local function col(c)
	if typeof(c) ~= "Color3" then return "-" end
	return string.format("%.2f,%.2f,%.2f", c.R, c.G, c.B)
end

function MapDatabase.DumpUI(keywords, maxLines)
	maxLines = maxLines or 400
	local lines = {}
	local lp = Players.LocalPlayer
	local roots = {}
	if lp then
		if lp:FindFirstChild("PlayerGui") then table.insert(roots, lp.PlayerGui) end
		if lp.Character then table.insert(roots, lp.Character) end
	end

	local kws = {}
	for _, k in ipairs(keywords or {}) do table.insert(kws, string.lower(k)) end

	-- Tentukan "anchor": elemen dengan teks cocok; bila ada keyword, dump hanya keluarga ScreenGui/Billboard-nya
	local scopes = {}
	for _, root in ipairs(roots) do
		pcall(function()
			for _, d in ipairs(root:GetDescendants()) do
				if d:IsA("GuiObject") and visibleTree(d) then
					local match = (#kws == 0)
					if not match and (d:IsA("TextLabel") or d:IsA("TextButton")) then
						local t = cleanText(d.Text)
						for _, k in ipairs(kws) do
							if string.find(t, k, 1, true) then match = true break end
						end
					end
					if match then
						local scope = d:FindFirstAncestorWhichIsA("LayerCollector") or root
						scopes[scope] = true
					end
				end
			end
		end)
	end

	for scope in pairs(scopes) do
		if scope.Name ~= "QUANTUMBLOXHUB" and scope.Name ~= "SproutWorld" and scope.Name ~= "SproutBackdrop" then
			table.insert(lines, "== " .. scope:GetFullName())
			pcall(function()
				for _, d in ipairs(scope:GetDescendants()) do
					if #lines >= maxLines then break end
					if d:IsA("GuiObject") and visibleTree(d) then
						local txt = (d:IsA("TextLabel") or d:IsA("TextButton")) and cleanText(d.Text) or ""
						if d:FindFirstAncestor("Chat") then continue end
						table.insert(lines, string.format(
							"%s/%s [%s] pos=%d,%d size=%dx%d bg=%s%s%s",
							d.Parent and d.Parent.Name or "?", d.Name, d.ClassName,
							d.AbsolutePosition.X, d.AbsolutePosition.Y,
							d.AbsoluteSize.X, d.AbsoluteSize.Y,
							col(d.BackgroundColor3),
							d:IsA("ImageLabel") and (" img=" .. col(d.ImageColor3)) or "",
							txt ~= "" and (' text="' .. txt .. '"') or ""
						))
					end
				end
			end)
		end
	end

	local out = table.concat(lines, "\n")
	if type(setclipboard) == "function" then
		pcall(setclipboard, out)
	end
	return out
end

return MapDatabase
