--[[
	QUANTUMBLOXHUB - modules/AutoFishing.lua
	Struktur UI Modular Multi-Section untuk Tab Fishing
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualUser = game:GetService("VirtualUser")

local player = Players.LocalPlayer

local AutoFishing = {}

function AutoFishing.Mount(page, THEME, gui, Hub)
	local running = true
	local conns = {}

	-- State konfigurasi fitur
	local State = {
		Enabled = false,
		AutoCast = true,
		AutoReel = true,
		AutoMinigame = true,
		CastDelay = 0.6,
		ReelDelay = 0.35,
		CycleCooldown = 0.4,
		SelectedBait = "Worm Bait",
		AutoEquipRod = true,
		AutoRefillBait = true,
		AutoSell = false,
		KeepRareOnly = true,
		DropJunk = false,
		AntiAfk = true,
		StopWhenFull = true,
	}

	-- Statistik sesi
	local Stats = {
		Status = "Idle",
		Caught = 0,
		StartTime = 0,
	}

	------------------------------------------------------------------
	-- 1. SUB-JUDUL: FISHING TELEMETRY (STATUS REAL-TIME)
	------------------------------------------------------------------
	local telemetryBody = Hub.CreateCard(page, "Fishing Telemetry")
	local statGrid = Hub.AddStatusGrid(telemetryBody, {
		{ label = "STATUS", value = "Idle", color = THEME.Muted },
		{ label = "CAUGHT", value = "0 Fish", color = THEME.Accent },
		{ label = "SESSION", value = "00:00", color = THEME.Text },
	})

	local function setStatus(text, color)
		Stats.Status = text
		statGrid:Set(1, text, color or THEME.Text)
	end

	------------------------------------------------------------------
	-- 2. SUB-JUDUL: AUTO FISHING CONTROLS (UTAMA)
	------------------------------------------------------------------
	local mainBody = Hub.CreateCard(page, "Auto Fishing Controls")

	local masterToggle = Hub.AddToggle(
		mainBody,
		"Enable Auto Fishing",
		"Menjalankan siklus lempar kail, minigame, dan tarik ikan secara otomatis",
		State.Enabled,
		function(val)
			State.Enabled = val
			if val then
				Stats.StartTime = os.clock()
				setStatus("Running", THEME.Success)
			else
				setStatus("Idle", THEME.Muted)
			end
		end
	)

	Hub.AddToggle(mainBody, "Auto Cast Rod", "Melempar kail otomatis ke area air", State.AutoCast, function(v)
		State.AutoCast = v
	end)

	Hub.AddToggle(mainBody, "Auto Reel / Catch", "Menarik ikan langsung saat umpan disambar", State.AutoReel, function(v)
		State.AutoReel = v
	end)

	Hub.AddToggle(mainBody, "Auto Perfect Minigame", "Menyelesaikan bar tarikan secara otomatis", State.AutoMinigame, function(v)
		State.AutoMinigame = v
	end)

	------------------------------------------------------------------
	-- 3. SUB-JUDUL BERDAMPINGAN: TIMING & GEAR / BAIT SETUP
	------------------------------------------------------------------
	local midRow = Hub.AddRow(page)

	-- Kiri: Timing & Delay
	local timingBody = Hub.CreateCard(midRow, "Timing & Delay", UDim2.new(0.5, -6, 0, 0))
	Hub.AddSlider(timingBody, "Cast Delay", 0.1, 3.0, State.CastDelay, "s", function(v)
		State.CastDelay = v
	end)
	Hub.AddSlider(timingBody, "Reel Delay", 0.1, 2.5, State.ReelDelay, "s", function(v)
		State.ReelDelay = v
	end)
	Hub.AddSlider(timingBody, "Cycle Cooldown", 0.1, 3.0, State.CycleCooldown, "s", function(v)
		State.CycleCooldown = v
	end)

	-- Kanan: Bait & Equipment
	local gearBody = Hub.CreateCard(midRow, "Bait & Equipment", UDim2.new(0.5, -6, 0, 0))
	Hub.AddDropdown(
		gearBody,
		"Bait Type",
		{ "Worm Bait", "Shrimp Bait", "Glow Bait", "Abyssal Bait" },
		State.SelectedBait,
		function(v)
			State.SelectedBait = v
		end
	)
	Hub.AddToggle(gearBody, "Auto Equip Rod", nil, State.AutoEquipRod, function(v)
		State.AutoEquipRod = v
	end)
	Hub.AddToggle(gearBody, "Auto Refill Bait", nil, State.AutoRefillBait, function(v)
		State.AutoRefillBait = v
	end)

	------------------------------------------------------------------
	-- 4. SUB-JUDUL: INVENTORY & AUTO SELL
	------------------------------------------------------------------
	local invBody = Hub.CreateCard(page, "Inventory & Auto Sell")

	Hub.AddToggle(invBody, "Auto Sell Fish", "Menjual hasil tangkapan otomatis saat tas penuh", State.AutoSell, function(v)
		State.AutoSell = v
	end)

	Hub.AddToggle(invBody, "Keep Rare & Legendary", "Kunci ikan langka agar tidak ikut terjual", State.KeepRareOnly, function(v)
		State.KeepRareOnly = v
	end)

	Hub.AddToggle(invBody, "Auto Drop Trash / Junk", "Buang item sampah otomatis untuk menghemat slot", State.DropJunk, function(v)
		State.DropJunk = v
	end)

	------------------------------------------------------------------
	-- 5. SUB-JUDUL: SAFETY & SESSION UTILITY
	------------------------------------------------------------------
	local safetyBody = Hub.CreateCard(page, "Safety & Session Utility")

	Hub.AddToggle(safetyBody, "Anti-AFK Protection", "Mencegah disconnect otomatis saat AFK fishing", State.AntiAfk, function(v)
		State.AntiAfk = v
	end)

	Hub.AddToggle(safetyBody, "Stop When Bag Full", "Hentikan auto fishing jika kapasitas tas penuh", State.StopWhenFull, function(v)
		State.StopWhenFull = v
	end)

	Hub.AddButton(safetyBody, "Reset Session Counter", "primary", function()
		Stats.Caught = 0
		Stats.StartTime = State.Enabled and os.clock() or 0
		statGrid:Set(2, "0 Fish", THEME.Accent)
		statGrid:Set(3, "00:00", THEME.Text)
	end)

	------------------------------------------------------------------
	-- LOGIKA AKSI GAME (SESUAIKAN REMOTE GAME DI BAGIAN INI)
	------------------------------------------------------------------
	local function EquipRodAndBait()
		if State.AutoEquipRod then
			local char = player.Character
			local backpack = player:FindFirstChild("Backpack")
			if char and backpack then
				for _, tool in ipairs(backpack:GetChildren()) do
					if tool:IsA("Tool") and (string.find(string.lower(tool.Name), "rod") or string.find(string.lower(tool.Name), "fish")) then
						tool.Parent = char
						break
					end
				end
			end
		end
	end

	local function DoCast()
		setStatus("Casting...", THEME.Accent)
		EquipRodAndBait()
		-- Tambahkan FireServer / InvokeServer Cast dari script lama Anda di sini:
		-- contoh: ReplicatedStorage.Remotes.CastRod:FireServer(State.SelectedBait)
		task.wait(State.CastDelay)
	end

	local function DoReel()
		setStatus("Reeling...", THEME.Accent)
		-- Tambahkan FireServer / InvokeServer Reel dari script lama Anda di sini:
		-- contoh: ReplicatedStorage.Remotes.ReelFish:FireServer(State.AutoMinigame)
		task.wait(State.ReelDelay)
		Stats.Caught += 1
		statGrid:Set(2, tostring(Stats.Caught) .. " Fish", THEME.Accent)
	end

	local function DoInventoryMaintenance()
		if State.AutoSell then
			-- Tambahkan FireServer Sell di sini jika tas penuh
		end
	end

	-- Anti-AFK listener
	table.insert(conns, player.Idled:Connect(function()
		if running and State.AntiAfk then
			pcall(function()
				VirtualUser:CaptureController()
				VirtualUser:ClickButton2(Vector2.new())
			end)
		end
	end))

	-- Loop Timer Sesi
	task.spawn(function()
		while running do
			if State.Enabled and Stats.StartTime > 0 then
				local elapsed = math.floor(os.clock() - Stats.StartTime)
				local mins = math.floor(elapsed / 60)
				local secs = elapsed % 60
				statGrid:Set(3, string.format("%02d:%02d", mins, secs), THEME.Text)
			end
			task.wait(0.5)
		end
	end)

	-- Loop Utama Auto Fishing
	task.spawn(function()
		while running do
			if State.Enabled then
				if State.AutoCast then
					DoCast()
				end
				if not State.Enabled or not running then
					break
				end
				if State.AutoReel then
					DoReel()
				end
				DoInventoryMaintenance()
				setStatus("Cooldown", THEME.Muted)
				task.wait(State.CycleCooldown)
			else
				task.wait(0.2)
			end
		end
	end)

	-- Cleanup function saat Reload atau Hub ditutup
	return function()
		running = false
		State.Enabled = false
		for _, c in ipairs(conns) do
			pcall(function()
				c:Disconnect()
			end)
		end
	end
end

return AutoFishing
