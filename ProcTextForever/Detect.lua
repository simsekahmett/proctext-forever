-- ProcText Forever: finds procs without the combat log.
-- Forever does not let addons register COMBAT_LOG_EVENT_UNFILTERED, so each kind of
-- proc is found from an event that is still open:
--   procs    UNIT_SPELLCAST_SUCCEEDED for a spell you did not start (no UNIT_SPELLCAST_SENT)
--   trinkets UNIT_SPELLCAST_SUCCEEDED for the "Use:" spell of an equipped item
--   buffs    a new short buff on you that no cast of yours explains (UNIT_AURA)
--   debuffs  a new debuff of yours on the target that no cast of yours explains
--   enchants a hit of the enchant's school on your target right after your swing (UNIT_COMBAT)
local _, ns = ...

local CAST_WINDOW = 3.0      -- a buff/debuff this soon after casting the same spell is that cast's
local SENT_KEEP = 10.0
local SWING_WINDOW = 0.25    -- an enchant hit lands together with the swing that caused it

-- Spells that repeat on their own and are not procs.
local REPEATING = {
	[6603] = true, -- Auto Attack
	[75] = true,   -- Auto Shot
	[5019] = true, -- Shoot (wand)
}

-- Permanent weapon enchants that deal damage with no buff and no debuff.
-- enchantID = { shown name, school mask, names its proc spell may have }
local DAMAGE_ENCHANTS = {
	[803] = { "Fiery Weapon", 4, { "fiery weapon" } },
	[1898] = { "Lifestealing", 32, { "lifestealing", "life steal" } },
	[1899] = { "Unholy Weapon", 32, { "unholy weapon", "unholy curse" } },
}

-- Items whose "Equip:" effect gives extra attacks. An extra attack has no buff, no
-- debuff and no school of its own, so it is found as two of your swings at once.
local EXTRA_ATTACK_ITEMS = {
	[11815] = true, -- Hand of Justice
	[11684] = true, -- Ironfoe
	[17705] = true, -- Thrash Blade
	[871] = true,   -- Flurry Axe
}
local EXTRA_WINDOW = 0.1     -- an extra attack lands within 0.05s of the swing that caused it
local JUDGE_DELAY = 0.3      -- wait this long for the casts that belong to a group of hits
local SWING_SHARE = 0.75     -- a weapon is due again after this share of its speed
local MELEE_MISSES = { MISS = true, DODGE = true, PARRY = true, BLOCK = true }

-- Spell IDs of always-shown buffs. In combat the client can hide every field of a
-- buff, but "do you have this spell's buff" still has a plain answer.
local WATCH_IDS = {
	[12536] = "Clearcasting", -- Mage, Arcane Concentration
	[16246] = "Clearcasting", -- Shaman, Elemental Focus
	[16870] = "Clearcasting", -- Druid, Omen of Clarity
}
local watchPresent = {}
local watchReady = false

-- Bleeds tick as physical hits: spell name -> seconds between ticks.
local BLEEDS = { rake = 3, rip = 2, rend = 3, garrote = 3, rupture = 2, pounce = 3, ["pounce bleed"] = 3 }
local BLEED_LENGTH = 25
local bleedCasts = {}   -- spell name -> time of your last cast

local sentByGUID = {}   -- castGUID -> time
local sentBySpell = {}  -- spellID -> time
local castNames = {}    -- lower-case spell name -> time of your last cast
local everSent = false
local useSpells = {}    -- spellID -> { name, icon, slot }
local useNames = {}     -- lower-case spell name -> same entry
local enchants = {}     -- list of { name, school, slot }
local extraItems = {}   -- list of { name, icon } for EXTRA_ATTACK_ITEMS you wear
local lastSwingOf = {}  -- "main"/"off" -> time that weapon last hit
local hitGroup          -- melee hits on your target within EXTRA_WINDOW of each other
local castTimes = {}    -- times of your own casts that went off
local auraState = { player = {}, target = {} }
local auraReady = { player = false, target = false }
local meleeOn = false
local lastSwing = 0
local targetGUID

local function Prune(now)
	for guid, at in pairs(sentByGUID) do
		if now - at > SENT_KEEP then
			sentByGUID[guid] = nil
		end
	end
	for spellID, at in pairs(sentBySpell) do
		if now - at > SENT_KEEP then
			sentBySpell[spellID] = nil
		end
	end
	for name, at in pairs(castNames) do
		if now - at > SENT_KEEP then
			castNames[name] = nil
		end
	end
end

local function CastExplains(spellID, name, now)
	if spellID and sentBySpell[spellID] and now - sentBySpell[spellID] <= CAST_WINDOW then
		return true
	end
	local key = name and name:lower()
	if key and castNames[key] and now - castNames[key] <= CAST_WINDOW then
		return true
	end
	return false
end

-- Equipped items --------------------------------------------------------------

local EQUIP_SLOTS = { 13, 14, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 15, 16, 17, 18 }

local function ItemName(slot)
	local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
	link = ns.String(link)
	return link and link:match("%[(.-)%]") or nil, link
end

ns.weaponEnchants = {}

local function ScanEquipment()
	wipe(ns.weaponEnchants)
	wipe(useSpells)
	wipe(useNames)
	wipe(enchants)
	wipe(extraItems)
	for _, slot in ipairs(EQUIP_SLOTS) do
		local itemID = GetInventoryItemID and ns.Number(GetInventoryItemID("player", slot))
		if itemID then
			local spellName, spellID = ns.ItemSpell(itemID)
			local itemName, link = ItemName(slot)
			local entry = {
				name = itemName or spellName,
				icon = GetInventoryItemTexture and GetInventoryItemTexture("player", slot) or nil,
				slot = slot,
			}
			if EXTRA_ATTACK_ITEMS[itemID] then
				entry.extra = true
				extraItems[#extraItems + 1] = entry
			end
			if spellID then
				useSpells[spellID] = entry
			end
			if spellName then
				useNames[spellName:lower()] = entry
			end
			if (slot == 16 or slot == 17) and link then
				local enchantID = tonumber(link:match("item:%d+:(%d+)") or "")
				ns.weaponEnchants[slot] = enchantID or 0
				local info = enchantID and DAMAGE_ENCHANTS[enchantID]
				if info then
					enchants[#enchants + 1] = { name = info[1], school = info[2], procNames = info[3], slot = slot }
				end
			end
		end
	end
end

-- Casts -----------------------------------------------------------------------

local function OnSent(unit, _, castGUID, spellID)
	if ns.IsSecret(unit) or unit ~= "player" then
		return
	end
	local now = ns.Now()
	everSent = true
	castGUID = ns.String(castGUID)
	spellID = ns.Number(spellID)
	if castGUID then
		sentByGUID[castGUID] = now
	end
	if spellID then
		sentBySpell[spellID] = now
		local name = ns.SpellName(spellID)
		if name then
			castNames[name:lower()] = now
		end
	end
	Prune(now)
end

local function OnSucceeded(unit, castGUID, spellID)
	if ns.IsSecret(unit) or unit ~= "player" then
		return
	end
	spellID = ns.Number(spellID)
	if not spellID or REPEATING[spellID] then
		return
	end
	local db = ns.db
	local name = ns.SpellName(spellID)
	local now = ns.Now()

	local item = useSpells[spellID] or (name and useNames[name:lower()])
	if item then
		item.usedAt = now
		if item.extra and not db.learned[item.name] then
			-- This client reports the extra attack as a cast, so the swing guess is not needed.
			db.learned[item.name] = true
			ns.Debug("learned " .. tostring(item.name))
		end
		if db.trinkets then
			ns.Show("trinket", name or item.name, item.icon or ns.SpellIcon(spellID), item.name)
		end
		return
	end

	castGUID = ns.String(castGUID)
	local started = (castGUID and sentByGUID[castGUID])
		or (sentBySpell[spellID] and now - sentBySpell[spellID] <= CAST_WINDOW)
	if started then
		castTimes[#castTimes + 1] = now
		if name and BLEEDS[name:lower()] then
			bleedCasts[name:lower()] = now
		end
	end
	ns.Debug(string.format("cast %s (%d) %s", tostring(name), spellID, started and "by you" or "triggered"))
	if started or not everSent or not name then
		return
	end
	if ns.KnowsSpell(spellID) then
		return
	end
	local lower = name:lower()
	for _, enchant in ipairs(enchants) do
		for _, procName in ipairs(enchant.procNames) do
			if procName == lower and not db.learned[enchant.name] then
				-- This client reports the enchant as a cast, so the school guess is not needed.
				db.learned[enchant.name] = true
				ns.Debug("learned " .. enchant.name)
			end
		end
	end
	if db.procs then
		ns.Show("proc", name, ns.SpellIcon(spellID))
	end
end

-- Auras -----------------------------------------------------------------------

local function ReadAura(unit, index, filter)
	if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, filter)
		if not ok then
			-- Forever refuses aura reads to addons in combat. Stop asking until it ends;
			-- UNIT_AURA's own list of added auras is used meanwhile.
			if not ns.auraBlocked then
				ns.auraBlocked = true
				ns.Debug("aura reads blocked in combat, using UNIT_AURA's list instead")
			end
			return false
		end
		if type(aura) ~= "table" then
			return nil
		end
		return {
			id = ns.Number(aura.auraInstanceID),
			spellID = ns.Number(aura.spellId),
			name = ns.String(aura.name),
			icon = not ns.IsSecret(aura.icon) and aura.icon or nil,
			duration = ns.Number(aura.duration),
			source = ns.String(aura.sourceUnit),
		}
	end
	if UnitAura then
		local ok, name, icon, _, _, duration, _, source, _, _, spellID = pcall(UnitAura, unit, index, filter)
		if not ok then
			return false
		end
		if name == nil then
			return nil
		end
		return {
			spellID = ns.Number(spellID),
			name = ns.String(name),
			icon = not ns.IsSecret(icon) and icon or nil,
			duration = ns.Number(duration),
			source = ns.String(source),
		}
	end
	return false
end

local function AuraKey(aura)
	if aura.id then
		return aura.id
	end
	if aura.spellID then
		return "s" .. aura.spellID
	end
	if aura.name then
		return "n" .. aura.name
	end
	return nil
end

local function FromYou(source)
	return source == nil or source == "player" or source == "pet" or source == "vehicle"
end

-- Decides whether a new aura is a proc and shows it.
-- aura = { name, spellID, duration, source, icon }; unknown fields are nil.
local function ConsiderAura(unit, aura, now)
	local isPlayer = unit == "player"
	local db = ns.db
	-- In combat the client may hide the name; the spell ID can still give it.
	if not aura.name then
		aura.name = ns.SpellName(aura.spellID)
	end
	local watched = ns.IsWatched(aura.name)
	-- An unknown (hidden) duration is not a reason to skip.
	local duration = aura.duration
	local tooLong = duration ~= nil and (duration <= 0 or duration > db.maxDuration)
	local skip
	if not aura.name then
		skip = "name hidden"
	elseif watched then
		skip = nil -- on the always-show list
	elseif tooLong then
		skip = "duration " .. tostring(duration)
	elseif not FromYou(aura.source) then
		skip = "from " .. tostring(aura.source)
	elseif CastExplains(aura.spellID, aura.name, now) then
		skip = "your cast"
	end
	ns.Debug(string.format("%s aura %s (%s): %s", unit, tostring(aura.name),
		tostring(aura.spellID), skip or "shown"))
	if skip then
		return
	end
	local item = (aura.spellID and useSpells[aura.spellID]) or useNames[aura.name:lower()]
	if item and item.usedAt and now - item.usedAt <= CAST_WINDOW then
		-- The buff of an item you just used was already shown with the use.
	elseif item and isPlayer then
		-- An "Equip:" effect of an item, such as Force of Will.
		if db.trinkets then
			ns.Show("trinket", aura.name, aura.icon or item.icon, aura.name)
		end
	elseif isPlayer and db.buffs or (not isPlayer and db.debuffs) then
		if isPlayer then
			-- Known as a proc from now on, also in combat where only its name is given.
			db.procNames[aura.name:lower()] = true
		end
		ns.Show(isPlayer and "buff" or "debuff", aura.name, aura.icon or ns.SpellIcon(aura.spellID))
	end
end

-- Compares the unit's auras with the last look and reports the new ones.
-- The first look after login or a target change only remembers what is there.
local function ScanAuras(unit)
	if ns.auraBlocked then
		return
	end
	local isPlayer = unit == "player"
	local filter = isPlayer and "HELPFUL" or "HARMFUL|PLAYER"
	if not isPlayer then
		-- UNIT_AURA for a new target can come before PLAYER_TARGET_CHANGED.
		local guid = UnitGUID and ns.String(UnitGUID("target"))
		if guid ~= targetGUID then
			targetGUID = guid
			wipe(auraState.target)
			auraReady.target = false
		end
	end
	local state = auraState[unit]
	local report = auraReady[unit]
	local seen = {}
	local now = ns.Now()
	local db = ns.db
	for index = 1, 40 do
		local aura = ReadAura(unit, index, filter)
		if not aura then
			break
		end
		local key = AuraKey(aura)
		if not key and report then
			ns.Debug(unit .. " aura with every field hidden")
		end
		if isPlayer and aura.name and aura.spellID and ns.IsWatched(aura.name)
			and not WATCH_IDS[aura.spellID] and not db.watchIDs[aura.spellID] then
			db.watchIDs[aura.spellID] = aura.name
			ns.Debug("learned buff ID " .. aura.spellID .. " for " .. aura.name)
		end
		if key then
			seen[key] = true
			if not state[key] then
				state[key] = true
				if report then
					ConsiderAura(unit, aura, now)
				end
			end
		end
	end
	for key in pairs(state) do
		if not seen[key] then
			state[key] = nil
		end
	end
	auraReady[unit] = true
end

local function FieldOf(aura, field)
	local ok, value = pcall(function()
		return aura[field]
	end)
	if ok then
		return value
	end
	return nil
end

-- In combat: the auras UNIT_AURA says were added, with hidden numbers recovered.
local function ConsiderAdded(updateInfo)
	if type(updateInfo) ~= "table" then
		return
	end
	local added = FieldOf(updateInfo, "addedAuras")
	if type(added) ~= "table" then
		return
	end
	local now = ns.Now()
	local function describe(value)
		if value == nil then
			return "nil"
		end
		return type(value) .. (ns.IsSecret(value) and "(hidden)" or "")
	end
	local ok, err = pcall(function()
		-- The list is a hidden table: ipairs refuses it, so read it by index.
		for index = 1, 40 do
			local okItem, raw = pcall(function()
				return added[index]
			end)
			if not okItem then
				ns.Debug("added auras: reading item " .. index .. " failed: " .. tostring(raw))
				ns.addedBlocked = true
				return
			end
			if type(raw) ~= "table" then
				break
			end
			ns.Debug(string.format("added aura %d: spellId=%s name=%s duration=%s helpful=%s", index,
				describe(FieldOf(raw, "spellId")), describe(FieldOf(raw, "name")),
				describe(FieldOf(raw, "duration")), describe(FieldOf(raw, "isHelpful"))))
			do
				local helpful = FieldOf(raw, "isHelpful")
				if helpful == nil or ns.IsSecret(helpful) or helpful == true then
					local spellID = ns.Number(FieldOf(raw, "spellId")) or ns.Recover(FieldOf(raw, "spellId"))
					local duration = ns.Number(FieldOf(raw, "duration"))
					if duration == nil then
						local rawDuration = FieldOf(raw, "duration")
						if type(rawDuration) == "number" then
							-- Below 1 second means a permanent aura (0).
							duration = ns.Recover(rawDuration) or 0
						end
					end
					ConsiderAura("player", {
						spellID = spellID,
						name = ns.String(FieldOf(raw, "name")),
						duration = duration,
						source = ns.String(FieldOf(raw, "sourceUnit")),
					}, now)
				end
			end
		end
	end)
	if not ok then
		ns.Debug("added auras unreadable: " .. tostring(err))
	end
end

local function HasPlayerAura(spellID)
	if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
		if ok then
			-- type() is safe on a hidden value; comparing it with nil may not be.
			return type(aura) == "table"
		end
	end
	return nil
end

local function CheckWatchedIDs()
	local db = ns.db
	local function check(spellID, name)
		if not ns.IsWatched(name) then
			return
		end
		local present = HasPlayerAura(spellID)
		if present == nil then
			return
		end
		if present and not watchPresent[spellID] and watchReady then
			ns.Debug("buff by ID " .. spellID .. ": " .. name)
			ns.Show("buff", name, ns.SpellIcon(spellID))
		end
		watchPresent[spellID] = present
	end
	for spellID, name in pairs(WATCH_IDS) do
		check(spellID, name)
	end
	for spellID, name in pairs(db.watchIDs) do
		check(spellID, name)
	end
	watchReady = true
end

local function ResetTarget()
	wipe(auraState.target)
	auraReady.target = false
	targetGUID = UnitGUID and ns.String(UnitGUID("target"))
	if targetGUID then
		ScanAuras("target")
	end
end

-- Damage enchants -------------------------------------------------------------

local function InGroup()
	return (IsInRaid and IsInRaid()) or (IsInGroup and IsInGroup()) or false
end

local function ShowExtraAttack(source)
	local db = ns.db
	local item = extraItems[1]
	ns.Debug("extra attack (" .. source .. "): " .. (item and item.name or "no known item"))
	if item then
		if db.trinkets then
			ns.Show("trinket", item.name, item.icon, item.name)
		end
	elseif db.procs then
		-- Sword Specialization, Windfury and the like.
		ns.Show("proc", "Extra Attack", nil)
	end
end

-- Which of your weapons can have hit at this moment, by their own swing speed.
local function DueHands(at)
	local due = {}
	if type(UnitAttackSpeed) ~= "function" then
		return nil
	end
	local ok, main, off = pcall(UnitAttackSpeed, "player")
	main, off = ok and ns.Number(main), ok and ns.Number(off)
	if not main then
		return nil
	end
	for hand, speed in pairs({ main = main, off = off or nil }) do
		local last = lastSwingOf[hand]
		if speed > 0 and (not last or at - last >= speed * SWING_SHARE) then
			due[#due + 1] = hand
		end
	end
	return due
end

-- A group of hits holds an extra attack when it has more hits than your due weapons
-- and your own casts explain.
local function JudgeHits(group)
	local due = DueHands(group.last)
	local casts = 0
	for index = #castTimes, 1, -1 do
		local age = group.at - castTimes[index]
		if age > 5 then
			table.remove(castTimes, index)
		elseif age <= 0.4 and age >= -0.2 then
			casts = casts + 1
		end
	end
	local ticks = 0
	for name, at in pairs(bleedCasts) do
		local age, period = group.at - at, BLEEDS[name]
		local off = (age + period / 2) % period - period / 2
		if age > period / 2 and age < BLEED_LENGTH and math.abs(off) <= 0.25 then
			ticks = ticks + 1
		end
	end
	local swings = math.max(0, group.count - casts - ticks)
	for index = 1, math.min(swings, due and #due or 0) do
		lastSwingOf[due[index]] = group.at
	end
	if group.count < 2 then
		return
	end
	local skip
	if #extraItems == 0 then
		skip = "no extra attack item worn"
	elseif ns.db.learned[extraItems[1].name] then
		skip = "the game reports it itself"
	elseif InGroup() or (UnitExists and UnitExists("pet")) then
		-- Someone else's hits land with yours all the time.
		skip = "in group or with a pet"
	elseif not due then
		skip = "weapon speed hidden"
	elseif group.count <= #due + casts + ticks then
		skip = string.format("explained by %d weapon(s), %d cast(s), %d bleed(s)", #due, casts, ticks)
	end
	ns.Debug(string.format("%d melee hits at once: %s", group.count, skip or "extra attack"))
	if not skip then
		ShowExtraAttack("swing timing")
	end
end

local function NoteMeleeHit(now)
	if hitGroup and now - hitGroup.at <= EXTRA_WINDOW then
		hitGroup.count = hitGroup.count + 1
		hitGroup.last = now
		return
	end
	local group = { at = now, last = now, count = 1 }
	hitGroup = group
	C_Timer.After(JUDGE_DELAY, function()
		ns.Guard("hits", JudgeHits, group)
	end)
end

local function OnUnitCombat(unit, action, _, _, school)
	if ns.IsSecret(unit) or unit ~= "target" or ns.IsSecret(action) then
		return
	end
	if not (UnitCanAttack and UnitCanAttack("player", "target")) then
		return
	end
	school = ns.Number(school)
	local now = ns.Now()
	ns.Log("hit " .. action .. " school " .. tostring(school) .. (meleeOn and "" or " (not attacking)"))
	if (action == "WOUND" and school == 1) or MELEE_MISSES[action] then
		if meleeOn then
			NoteMeleeHit(now)
			lastSwing = now
		end
		return
	end
	if action ~= "WOUND" or not school then
		return
	end
	local db = ns.db
	local skip
	if not db.enchants then
		skip = "enchants off"
	elseif #enchants == 0 then
		skip = "no known damage enchant on your weapons"
	elseif not meleeOn then
		skip = "not auto-attacking"
	elseif InGroup() and now - lastSwing > SWING_WINDOW then
		-- Alone, any such hit on your target is yours. In a group someone else may cast
		-- that school, so the hit must come right with a swing.
		skip = string.format("in group, %.2fs after your swing", now - lastSwing)
	end
	ns.Debug("target hit, school " .. school .. (skip and (": " .. skip) or ""))
	if skip then
		return
	end
	for _, enchant in ipairs(enchants) do
		if bit.band(school, enchant.school) ~= 0 and not db.learned[enchant.name] then
			local icon = GetInventoryItemTexture and GetInventoryItemTexture("player", enchant.slot) or nil
			ns.Show("enchant", enchant.name, icon)
			return
		end
	end
end

-- Events ----------------------------------------------------------------------

local frame = CreateFrame("Frame")
local handlers = {}

function handlers.ADDON_LOADED(name)
	if name ~= ns.addonName then
		return
	end
	ns.InitDB()
	frame:UnregisterEvent("ADDON_LOADED")
end

function handlers.PLAYER_LOGIN()
	ScanEquipment()
	ScanAuras("player")
	CheckWatchedIDs()
	ResetTarget()
	meleeOn = (IsCurrentSpell and IsCurrentSpell(6603)) and true or false
end

function handlers.PLAYER_EQUIPMENT_CHANGED()
	ScanEquipment()
end

function handlers.UNIT_SPELLCAST_SENT(...)
	OnSent(...)
end

function handlers.UNIT_SPELLCAST_SUCCEEDED(...)
	OnSucceeded(...)
end

function handlers.UNIT_AURA(unit, updateInfo)
	if ns.IsSecret(unit) then
		return
	end
	if unit == "player" or unit == "target" then
		ScanAuras(unit)
	end
	if unit == "player" and ns.auraBlocked and not ns.addedBlocked then
		ConsiderAdded(updateInfo)
	end
	if unit == "player" then
		CheckWatchedIDs()
	end
end

function handlers.PLAYER_REGEN_ENABLED()
	if ns.auraBlocked then
		-- Reads work again; remember what is there now without reporting it.
		ns.auraBlocked = false
		auraReady.player = false
		ScanAuras("player")
		ResetTarget()
	end
end

-- Blizzard's combat text is told about buffs you gain even when aura reads are
-- blocked. Only the name comes with it, so in combat only buffs known to be procs
-- (always-show list, equipped items, buffs shown as procs before) are shown.
function handlers.COMBAT_TEXT_UPDATE(messageType)
	if ns.IsSecret(messageType) then
		return
	end
	ns.Log("combat text " .. tostring(messageType))
	if messageType == "EXTRA_ATTACKS" then
		-- The game itself says you gained an extra attack; the timing guess is not needed.
		for _, item in ipairs(extraItems) do
			ns.db.learned[item.name] = true
		end
		ShowExtraAttack("combat text")
		return
	end
	if messageType ~= "SPELL_AURA_START" then
		return
	end
	if type(GetCurrentCombatTextEventInfo) ~= "function" then
		return
	end
	local ok, data = pcall(GetCurrentCombatTextEventInfo)
	local name, how
	if ok then
		name, how = ns.Unhide(data)
		if name == "" then
			name = nil
		end
	end
	ns.Debug("combat text aura: " .. (name and (name .. " (" .. how .. ")")
		or (ok and (ns.IsSecret(data) and "<hidden>" or tostring(data)) or "error")))
	if not name then
		return
	end
	local db = ns.db
	local key = name:lower()
	local item = useNames[key]
	if not ns.auraBlocked then
		-- Aura reads work; ScanAuras already looked at this buff with all its details.
		return
	end
	if item then
		if not (item.usedAt and ns.Now() - item.usedAt <= CAST_WINDOW) and db.trinkets then
			ns.Show("trinket", name, item.icon, name)
		end
	elseif ns.IsWatched(name) or db.procNames[key] then
		if db.buffs or ns.IsWatched(name) then
			local info = C_Spell and C_Spell.GetSpellInfo and select(2, pcall(C_Spell.GetSpellInfo, name))
			local icon = type(info) == "table" and not ns.IsSecret(info.iconID) and info.iconID or nil
			ns.Show("buff", name, icon)
		end
	else
		ns.Debug("combat text aura " .. name .. ": not known as a proc")
	end
end

function handlers.PLAYER_TARGET_CHANGED()
	ResetTarget()
end

function handlers.UNIT_COMBAT(...)
	OnUnitCombat(...)
end

function handlers.PLAYER_ENTER_COMBAT()
	meleeOn = true
end

function handlers.PLAYER_LEAVE_COMBAT()
	meleeOn = false
end

frame:SetScript("OnEvent", function(_, event, ...)
	local handler = handlers[event]
	if handler and (ns.db or event == "ADDON_LOADED") then
		local ok, err = pcall(handler, ...)
		if not ok and ns.lastError ~= err then
			ns.lastError = err
			ns.Print("|cffff6060" .. event .. ":|r " .. tostring(err))
		end
	end
end)

for event in pairs(handlers) do
	-- pcall: an event this client does not have must not stop the others.
	pcall(frame.RegisterEvent, frame, event)
end

ns.ScanEquipment = ScanEquipment

-- /ptf auras: what the client hands over for each buff on you right now.
function ns.ListAuras()
	local function show(value)
		if value == nil then
			return "nil"
		end
		if ns.IsSecret(value) then
			return "<hidden>"
		end
		return tostring(value)
	end
	local inCombat = InCombatLockdown and InCombatLockdown()
	ns.Print("your buffs" .. (inCombat and " (in combat)" or "") .. ":")
	for index = 1, 40 do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HELPFUL")
		if not ok then
			ns.Print("  error: " .. tostring(aura))
			return
		end
		if aura == nil then
			break
		end
		if type(aura) ~= "table" then
			ns.Print("  " .. index .. ": " .. show(aura))
		else
			ns.Print(string.format("  %d: name=%s id=%s instance=%s duration=%s source=%s", index,
				show(aura.name), show(aura.spellId), show(aura.auraInstanceID),
				show(aura.duration), show(aura.sourceUnit)))
		end
	end
end

function ns.Status()
	local items, enchantNames = 0, {}
	for _ in pairs(useSpells) do
		items = items + 1
	end
	for _, enchant in ipairs(enchants) do
		enchantNames[#enchantNames + 1] = enchant.name .. (ns.db.learned[enchant.name] and " (cast)" or " (school guess)")
	end
	local extraNames = {}
	for _, entry in ipairs(extraItems) do
		extraNames[#extraNames + 1] = tostring(entry.name) .. (ns.db.learned[entry.name] and " (cast)" or " (swing guess)")
	end
	return items, enchantNames, everSent, extraNames
end
