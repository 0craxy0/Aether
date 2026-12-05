local A = ...
local KB, keybinds = A.KB, A.keybinds
local UserInputService, RunService, onCleanup = A.UserInputService, A.RunService, A.onCleanup

-- extra overlay mappings (tail/keylist.lua reads KB.binds[module] -> bind name)
KB.binds["Noclip"] = "Toggle noclip"
KB.binds["Player ESP"] = "Toggle ESP"
KB.binds["Fullbright"] = "Toggle fullbright"
KB.binds["FreeCam"] = "Toggle freecam"
KB.binds["Custom crosshair"] = "Toggle crosshair"
KB.binds["Anti-void"] = "Toggle anti-void"
KB.binds["Anti-fling"] = "Toggle anti-fling"
KB.binds["Lock stats"] = "Toggle stat lock"
-- Tesla shelf only: without this the cold-gas row appeared in the overlay with
-- no key next to it, because the module had no entry pointing at its bind row
KB.binds["Infinite cold gas"] = "Toggle cold gas"

local pKeys = A.makePage("Keybinds", 7)
local sKeys = pKeys.section("Modules", 1)
A.keybind(sKeys, "Toggle fly", "F")
A.keybind(sKeys, "Toggle aimbot")
A.keybind(sKeys, "Toggle silent aim")
A.keybind(sKeys, "Toggle kill aura")
A.keybind(sKeys, "Toggle noclip", "N")
A.keybind(sKeys, "Toggle ESP")
A.keybind(sKeys, "Toggle fullbright")
A.keybind(sKeys, "Toggle freecam")
A.keybind(sKeys, "Toggle crosshair")
A.keybind(sKeys, "Toggle anti-void")
A.keybind(sKeys, "Toggle anti-fling")
A.keybind(sKeys, "Toggle stat lock")
-- vehicle shelf only: the rows do not exist on Arsenal, so neither do the binds
if A.Tesla then
	A.keybind(sKeys, "Toggle cold gas")
	A.keybind(sKeys, "Toggle auto-pilot")
end

local sKeys2 = pKeys.section("Interface", 2)
A.keybind(sKeys2, "Toggle UI", "RightShift")
A.keybind(sKeys2, "Teleport to cursor")
A.keybind(sKeys2, "Panic (reset + unload)", "End")

-- flips a toggle through A.setToggle (O(1) setter lookup, fires callback like a click) --
local function flip(widgetName)
	return function()
		if A.setToggle then
			A.setToggle(widgetName, not (KB.active[widgetName] or false))
		end
	end
end

local actions = {
	["Toggle fly"] = flip("Fly"),
	["Toggle aimbot"] = flip("Aimbot"),
	["Toggle silent aim"] = flip("Silent aim"),
	["Toggle kill aura"] = flip("Kill aura"),
	["Toggle noclip"] = flip("Noclip"),
	["Toggle ESP"] = flip("Player ESP"),
	["Toggle fullbright"] = flip("Fullbright"),
	["Toggle freecam"] = flip("FreeCam"),
	["Toggle crosshair"] = flip("Custom crosshair"),
	["Toggle anti-void"] = flip("Anti-void"),
	["Toggle anti-fling"] = flip("Anti-fling"),
	["Toggle stat lock"] = flip("Lock stats"),
	["Toggle UI"] = function() if A.toggleUI then A.toggleUI() end end,
	["Teleport to cursor"] = function() A.tpToCursor() end,
	["Panic (reset + unload)"] = function() if A.guard then A.guard.panic() end end,
	["Toggle cold gas"] = flip("Infinite cold gas"),
	["Toggle auto-pilot"] = function() if A.Tesla then A.Tesla.auto.toggle() end end,
}

-- Binds are read from the live map. The old version compared against a snapshot
-- rebuilt every Heartbeat, which meant a bind that existed but had not made it into
-- the snapshot yet simply did not fire - one of the ways this went quiet.
local CAPTURE_TTL = 8 -- a capture older than this is abandoned, never latched
local DEBUG = getgenv and getgenv().AetherDebug == true

local inputConn = UserInputService.InputBegan:Connect(function(i, gp)
	if gp or i.UserInputType ~= Enum.UserInputType.Keyboard then return end
	-- that keypress is being assigned to a row, not fired
	if KB.captureAt and os.clock() - KB.captureAt < CAPTURE_TTL then return end
	if UserInputService:GetFocusedTextBox() then return end

	local name = keybinds[i.KeyCode.Name]
	local fn = name and actions[name]
	if DEBUG then
		print(string.format("[Aether] key %s -> %s", i.KeyCode.Name, tostring(name or "unbound")))
	end
	if fn then
		local ok, err = pcall(fn)
		if not ok then A.notify(name, tostring(err), "bad") end
	end
end)
onCleanup(function() inputConn:Disconnect() end)

A.stage("8 keybinds done")
