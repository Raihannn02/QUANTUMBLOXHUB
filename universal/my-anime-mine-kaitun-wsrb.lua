--[==[@wservice.boot
-- Universal Kaitun for My Anime Mine, W Service version: paste this whole file as the script of a Universal folder.
-- W Service runs this block before the game loads, so the parts the farm does not use never cost points.
local B = type(WService) == "table" and WService.boost
if not (type(B) == "table" and type(B.world) == "table" and B.world.only and B.memo) then return end
-- The farm asks for normal joins for a while when it stands still with the boost.
local plainUntil = tonumber(string.match(B.memo() or "", "^plain (%d+)$"))
if plainUntil and plainUntil > os.time() then return end
B.scripts.gate({})
B.remotes.mute({ allow = { "*.Remotes.GamestateEvent", "*.Remotes.ClientStateSync", "*.Remotes.ClientStateSyncV2" } })
B.world.drop({ classes = {
    "ParticleEmitter", "Trail", "Beam", "Smoke", "Fire", "Sparkles", "Highlight", "Decal", "Texture", "Sound",
    "PointLight", "SpotLight", "SurfaceLight", "SurfaceGui", "BillboardGui", "SurfaceAppearance",
    "Accessory", "Shirt", "Pants", "ShirtGraphic", "Animation",
} })
B.world.only({
    "Players",
    "ReplicatedStorage.Modules",
    "ReplicatedStorage.Remotes",
    "Workspace.CanLoad",
    "Workspace.SellStand",
    "Workspace.MineWorld.Plots",
    -- the own character; its name is not known yet
    { path = "Workspace.*", class = "Model", shallow = true },
    "Workspace.*.Humanoid", "Workspace.*.HumanoidRootPart", "Workspace.*.Head",
    "Workspace.*.Torso", "Workspace.*.UpperTorso", "Workspace.*.LowerTorso",
})
getgenv().QBX_KAITUN_BOOST = true
]==]

loadstring(game:HttpGet("https://quantumbloxhub.my.id/api/loader/my-anime-mine-kaitun"))()
