-- ProcText Forever: /ptf slash command.
local _, ns = ...

local TOGGLES = {
	procs = "Procs (spells the game cast for you)",
	trinkets = "Trinkets and on-use items",
	buffs = "Buff procs on you",
	debuffs = "Debuff procs on your target",
	enchants = "Damage enchants (Fiery Weapon, Lifestealing, ...)",
	icons = "Icons in the text",
}

local OUTPUTS = { own = true, parrot = true, blizzard = true }

local function OnOff(value)
	return value and "|cff40ff40on|r" or "|cffff4040off|r"
end

local function Help()
	ns.Print("commands:")
	ns.Print("  /ptf on | off - turn the addon on or off")
	ns.Print("  /ptf test - show sample messages")
	ns.Print("  /ptf procs | trinkets | buffs | debuffs | enchants | icons - turn one kind on or off")
	ns.Print("  /ptf output own | parrot | blizzard - where the text goes (blizzard breaks Blizzard's own numbers on Forever)")
	ns.Print("  /ptf maxduration <seconds> - longest buff still counted as a proc")
	ns.Print("  /ptf ignore <name> | unignore <name> | ignored - hide a proc by name")
	ns.Print("  /ptf watch <name> | unwatch <name> | watched - always show this buff (Clearcasting is on the list)")
	ns.Print("  /ptf auras - list your buffs as the game hands them over")
	ns.Print("  /ptf status | debug")
end

local function Status()
	local db = ns.db
	ns.Print("addon " .. OnOff(db.enabled) .. ", output: " .. db.output .. ", max buff duration: " .. db.maxDuration .. "s")
	for key, label in pairs(TOGGLES) do
		ns.Print("  " .. key .. ": " .. OnOff(db[key]) .. " - " .. label)
	end
	local items, enchants, sent, extras = ns.Status()
	ns.Print("  equipped items with a Use spell: " .. items)
	ns.Print("  weapon damage enchants: " .. (#enchants > 0 and table.concat(enchants, ", ") or "none"))
	ns.Print("  extra attack items: " .. (#extras > 0 and table.concat(extras, ", ") or "none"))
	ns.Print(string.format("  weapon enchant IDs: main hand %s, off hand %s",
		tostring(ns.weaponEnchants[16] or "-"), tostring(ns.weaponEnchants[17] or "-")))
	if not sent then
		ns.Print("  no cast of yours seen yet; proc detection starts after your first cast")
	end
end

local function Test()
	ns.Show("proc", "Fiery Weapon", "Interface\\Icons\\Spell_Fire_FlameBolt")
	C_Timer.After(0.35, function()
		ns.Show("buff", "Holy Strength", "Interface\\Icons\\Spell_Holy_BlessingOfStrength")
	end)
	C_Timer.After(0.7, function()
		ns.Show("trinket", "Earthstrike", "Interface\\Icons\\Spell_Nature_AbolishMagic", "Earthstrike")
	end)
	C_Timer.After(1.05, function()
		ns.Show("debuff", "Icy Chill", "Interface\\Icons\\Spell_Frost_FrostArmor")
	end)
end

SLASH_PROCTEXTFOREVER1 = "/ptf"
SLASH_PROCTEXTFOREVER2 = "/proctext"
SlashCmdList.PROCTEXTFOREVER = function(input)
	local db = ns.db
	if not db then
		return
	end
	input = (input or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local command, rest = input:match("^(%S*)%s*(.-)$")
	command = (command or ""):lower()

	if command == "" or command == "help" then
		Help()
	elseif command == "on" or command == "off" then
		db.enabled = command == "on"
		ns.Print("addon " .. OnOff(db.enabled))
	elseif command == "test" then
		local was = db.enabled
		db.enabled = true
		Test()
		C_Timer.After(1.2, function()
			db.enabled = was
		end)
	elseif TOGGLES[command] then
		db[command] = not db[command]
		ns.Print(command .. ": " .. OnOff(db[command]))
	elseif command == "output" then
		local mode = rest:lower()
		if OUTPUTS[mode] then
			db.output = mode
			ns.Print("output: " .. mode)
		else
			ns.Print("output must be own, parrot or blizzard (now " .. db.output .. ")")
		end
	elseif command == "maxduration" then
		local seconds = tonumber(rest)
		if seconds and seconds > 0 then
			db.maxDuration = seconds
			ns.Print("max buff duration: " .. seconds .. "s")
		else
			ns.Print("max buff duration is " .. db.maxDuration .. "s")
		end
	elseif command == "ignore" and rest ~= "" then
		db.ignore[rest:lower()] = true
		ns.Print("ignoring " .. rest)
	elseif command == "unignore" and rest ~= "" then
		db.ignore[rest:lower()] = nil
		ns.Print("showing " .. rest .. " again")
	elseif command == "watch" and rest ~= "" then
		db.watch[rest:lower()] = true
		db.ignore[rest:lower()] = nil
		ns.Print("always showing " .. rest)
	elseif command == "unwatch" and rest ~= "" then
		db.watch[rest:lower()] = nil
		ns.Print("no longer always showing " .. rest)
	elseif command == "watched" then
		local names = {}
		for name in pairs(db.watch) do
			names[#names + 1] = name
		end
		table.sort(names)
		ns.Print("always shown: " .. (#names > 0 and table.concat(names, ", ") or "none"))
	elseif command == "ignored" then
		local names = {}
		for name in pairs(db.ignore) do
			names[#names + 1] = name
		end
		table.sort(names)
		ns.Print("ignored: " .. (#names > 0 and table.concat(names, ", ") or "none"))
	elseif command == "status" then
		ns.ScanEquipment()
		Status()
	elseif command == "auras" then
		ns.ListAuras()
	elseif command == "debug" then
		db.debug = not db.debug
		ns.Print("debug " .. OnOff(db.debug) .. " - prints each cast, new aura, target hit school and why it was or was not shown")
	else
		Help()
	end
end
