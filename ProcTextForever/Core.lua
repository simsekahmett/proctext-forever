-- ProcText Forever: shared helpers, saved settings and the text output.
-- Messages are drawn by the addon itself, in the style of Blizzard's floating combat
-- text. Calling into Blizzard_CombatText from an addon taints it on Forever, and the
-- tainted combat text then fails on hidden numbers (heals, damage) and stops showing them.
local addonName, ns = ...

ns.addonName = addonName

local DEFAULTS = {
	enabled = true,
	-- own: the addon's own text. parrot: Parrot's notification area.
	-- blizzard: Blizzard's combat text (taints it; its own numbers can stop showing).
	output = "own",
	icons = true,
	procs = true,     -- spells the game cast for you (no key press): weapon/talent/item procs
	trinkets = true,  -- on-use trinkets and other equipped items
	buffs = true,     -- short buffs that came without a cast of yours
	debuffs = true,   -- your debuffs on the target that came without a cast of yours
	enchants = true,  -- Fiery Weapon style damage enchants, guessed from the hit's school
	maxDuration = 60, -- longer buffs (Battle Shout, Blessings, ...) are not procs
	debug = false,
	ignore = {},
	-- Buffs shown whenever they come, whatever their duration or source.
	watch = {},
	-- spellID -> name of always-shown buffs, learned when the client showed both.
	watchIDs = {},
	-- Buffs once shown as procs (lower-case name), so they are known in combat too.
	procNames = {},
	-- Enchants whose proc this client reports as a spell cast; the guess is then not needed.
	learned = {},
}

-- Names that are your own ability's side effect, not a proc.
local DEFAULT_IGNORE = {
	["charge stun"] = true,
	["intercept stun"] = true,
}

ns.COLORS = {
	proc = { 1.00, 0.55, 0.10 },
	trinket = { 0.75, 0.45, 1.00 },
	buff = { 1.00, 0.85, 0.20 },
	debuff = { 0.45, 0.80, 1.00 },
	enchant = { 1.00, 0.40, 0.15 },
}

-- Secret values -------------------------------------------------------------

-- Forever hides combat values from addons. A hidden value must not be compared,
-- used as a table key or concatenated, so every read goes through these.
function ns.IsSecret(value)
	if value == nil or type(issecretvalue) ~= "function" then
		return false
	end
	local ok, secret = pcall(issecretvalue, value)
	if not ok or not secret then
		return false
	end
	-- canaccessvalue() says false in combat even for ordinary values, so it only
	-- runs once the value is known to be secret.
	if type(canaccessvalue) == "function" then
		local okAccess, allowed = pcall(canaccessvalue, value)
		if okAccess and allowed then
			return false
		end
	end
	return true
end

function ns.Number(value)
	if type(value) ~= "number" or ns.IsSecret(value) then
		return nil
	end
	return value
end

-- Tries to turn a hidden string into plain text. On Forever, string.format or a
-- font string read back can return ordinary text (CritMatic Forever uses this for
-- hit numbers). Returns the plain text and how it was obtained, or nil.
local unhideFont
function ns.Unhide(value)
	if value == nil then
		return nil
	end
	if not ns.IsSecret(value) then
		return type(value) == "string" and value or tostring(value), "plain"
	end
	local ok, text = pcall(string.format, "%s", value)
	if ok and type(text) == "string" and not ns.IsSecret(text) then
		return text, "format"
	end
	if not unhideFont and CreateFrame then
		local holder = CreateFrame("Frame", nil, UIParent)
		holder:SetSize(1, 1)
		holder:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", -2000, -200)
		holder:SetAlpha(0)
		unhideFont = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	end
	if unhideFont then
		for _, write in ipairs({ "SetText", "SetFormattedText" }) do
			local wrote
			if write == "SetText" then
				wrote = pcall(unhideFont.SetText, unhideFont, value)
			else
				wrote = pcall(unhideFont.SetFormattedText, unhideFont, "%s", value)
			end
			if wrote then
				local readOk, shown = pcall(unhideFont.GetText, unhideFont)
				if readOk and type(shown) == "string" and not ns.IsSecret(shown) and shown ~= "" then
					return shown, write
				end
			end
		end
	end
	return nil
end

function ns.String(value)
	if type(value) ~= "string" or ns.IsSecret(value) or value == "" then
		return nil
	end
	return value
end

-- A hidden number cannot be compared, but a step curve evaluated at it returns a
-- plain 0 or 1. That answers "is it below N?", and a binary search gives the number.
-- (Same idea as CritMatic Forever's RecoverSecret.)
local function NewStepCurve(stepAt)
	local curve = C_CurveUtil.CreateCurve()
	if curve.SetType and Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step then
		curve:SetType(Enum.LuaCurveType.Step)
	end
	curve:AddPoint(0, 0)
	curve:AddPoint(stepAt, 1)
	return curve
end

local curveWorks
local function CurveWorks()
	if curveWorks ~= nil then
		return curveWorks
	end
	curveWorks = false
	if not (C_CurveUtil and C_CurveUtil.CreateCurve) then
		return false
	end
	local ok, works = pcall(function()
		local curve = NewStepCurve(100)
		local low, high = curve:Evaluate(50), curve:Evaluate(150)
		return type(low) == "number" and type(high) == "number"
			and not ns.IsSecret(low) and not ns.IsSecret(high) and low < 1 and high >= 1
	end)
	curveWorks = ok and works and true or false
	return curveWorks
end

-- true: value < stepAt, false: value >= stepAt, nil: cannot tell.
local function IsBelow(value, stepAt)
	local ok, y = pcall(function()
		return NewStepCurve(stepAt):Evaluate(value)
	end)
	if not ok or type(y) ~= "number" or ns.IsSecret(y) then
		return nil
	end
	return y < 1
end

-- The whole-number part of a number, hidden or not. nil when it is below 1 or unknown.
function ns.Recover(value)
	if type(value) ~= "number" then
		return nil
	end
	if not ns.IsSecret(value) then
		return value >= 1 and math.floor(value) or nil
	end
	if not CurveWorks() or IsBelow(value, 1) ~= false then
		return nil
	end
	local low, high = 1, 2
	for _ = 1, 32 do
		local below = IsBelow(value, high)
		if below == nil then
			return nil
		end
		if below then
			break
		end
		low = high
		high = high * 2
	end
	while high - low > 1 do
		local mid = math.floor((low + high) / 2)
		local below = IsBelow(value, mid)
		if below == nil then
			return nil
		end
		if below then
			high = mid
		else
			low = mid
		end
	end
	return low
end

function ns.Now()
	return GetTime and GetTime() or 0
end

-- Spells and items ------------------------------------------------------------

function ns.SpellName(spellID)
	spellID = ns.Number(spellID)
	if not spellID then
		return nil
	end
	if C_Spell and C_Spell.GetSpellName then
		local ok, name = pcall(C_Spell.GetSpellName, spellID)
		name = ok and ns.String(name)
		if name then
			return name
		end
	end
	if GetSpellInfo then
		local ok, name = pcall(GetSpellInfo, spellID)
		name = ok and ns.String(name)
		if name then
			return name
		end
	end
	return nil
end

function ns.SpellIcon(spellID)
	spellID = ns.Number(spellID)
	if not spellID then
		return nil
	end
	if C_Spell and C_Spell.GetSpellTexture then
		local ok, icon = pcall(C_Spell.GetSpellTexture, spellID)
		if ok and not ns.IsSecret(icon) and icon then
			return icon
		end
	end
	if GetSpellTexture then
		local ok, icon = pcall(GetSpellTexture, spellID)
		if ok and not ns.IsSecret(icon) and icon then
			return icon
		end
	end
	return nil
end

-- true when the spell is in your spellbook, so it was not a proc.
function ns.KnowsSpell(spellID)
	if IsPlayerSpell then
		local ok, known = pcall(IsPlayerSpell, spellID)
		if ok and known == true then
			return true
		end
	end
	if IsSpellKnown then
		local ok, known = pcall(IsSpellKnown, spellID)
		if ok and known == true then
			return true
		end
	end
	return false
end

function ns.ItemSpell(itemID)
	local getter = (C_Item and C_Item.GetItemSpell) or GetItemSpell
	if not getter then
		return nil, nil
	end
	local ok, name, spellID = pcall(getter, itemID)
	if not ok then
		return nil, nil
	end
	return ns.String(name), ns.Number(spellID)
end

-- Settings --------------------------------------------------------------------

function ns.InitDB()
	ProcTextForeverDB = type(ProcTextForeverDB) == "table" and ProcTextForeverDB or {}
	local db = ProcTextForeverDB
	for key, value in pairs(DEFAULTS) do
		if db[key] == nil then
			db[key] = type(value) == "table" and {} or value
		end
	end
	if not db.seeded then
		db.seeded = true
		for name in pairs(DEFAULT_IGNORE) do
			db.ignore[name] = true
		end
	end
	if not db.seededWatch then
		db.seededWatch = true
		db.watch["clearcasting"] = true
	end
	if db.output == "auto" then
		-- "auto" used Blizzard's combat text, which breaks it on Forever.
		db.output = "own"
	end
	if not db.seededWatch2 then
		db.seededWatch2 = true
		db.watch["force of will"] = true
	end
	ns.db = db
end

function ns.IsWatched(name)
	return type(name) == "string" and ns.db.watch[name:lower()] == true
end

function ns.IsIgnored(name)
	return type(name) == "string" and ns.db.ignore[name:lower()] == true
end

-- Chat ------------------------------------------------------------------------

function ns.Print(text)
	local frame = DEFAULT_CHAT_FRAME
	if frame and frame.AddMessage then
		frame:AddMessage("|cffffb020ProcText|r " .. tostring(text))
	end
end

-- With debug on, the last lines are also kept in the saved file, so they can be read
-- from disk after a /reload instead of from screenshots.
local LOG_SIZE = 1500
function ns.Log(text)
	local db = ns.db
	if not (db and db.debug) then
		return
	end
	db.log = db.log or {}
	db.log[#db.log + 1] = string.format("%.3f %s", ns.Now(), text)
	if #db.log > LOG_SIZE + 300 then
		local kept = {}
		for index = #db.log - LOG_SIZE + 1, #db.log do
			kept[#kept + 1] = db.log[index]
		end
		db.log = kept
	end
end

function ns.Guard(label, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok and ns.lastError ~= err then
		ns.lastError = err
		ns.Print("|cffff6060" .. label .. ":|r " .. tostring(err))
	end
end

function ns.Debug(text)
	if ns.db and ns.db.debug then
		ns.Log(text)
		ns.Print("|cff80c0ff[debug]|r " .. tostring(text))
	end
end

-- Output ----------------------------------------------------------------------

-- Never loads Blizzard_CombatText: loading it from an addon taints all of it.
local function BlizzardReady()
	return type(CombatText_AddMessage) == "function"
end

local function ToBlizzard(text, r, g, b, big)
	if not BlizzardReady() then
		return false
	end
	local scroll = COMBAT_TEXT_SCROLL_FUNCTION or CombatText_StandardScroll
	-- "crit" makes Blizzard pulse the line like a critical hit.
	return pcall(CombatText_AddMessage, text, scroll, r, g, b, big and "crit" or nil, nil)
end

local function ParrotAddon()
	if type(_G.Parrot) == "table" and type(_G.Parrot.ShowMessage) == "function" then
		return _G.Parrot
	end
	if LibStub then
		local ace = LibStub("AceAddon-3.0", true)
		local parrot = ace and ace:GetAddon("Parrot", true)
		if parrot and type(parrot.ShowMessage) == "function" then
			return parrot
		end
	end
	return nil
end

local function ToParrot(text, r, g, b, big, icon)
	local parrot = ParrotAddon()
	if not parrot then
		return false
	end
	return pcall(parrot.ShowMessage, parrot, text, "Notification", big and true or false, r, g, b, nil, nil, nil, icon)
end

-- Our own small floating text, used only when neither of the above is there.
local OWN_LIFETIME = 2.2
local OWN_RISE = 90
local ownFrame
local ownLines = {}

local function OwnUpdate(_, elapsed)
	local active = false
	for index = 1, #ownLines do
		local line = ownLines[index]
		if line.age then
			line.age = line.age + elapsed
			local t = line.age / OWN_LIFETIME
			if t >= 1 then
				line.age = nil
				line:Hide()
			else
				active = true
				line:ClearAllPoints()
				line:SetPoint("CENTER", ownFrame, "CENTER", 0, line.base + OWN_RISE * t)
				line:SetAlpha(t < 0.7 and 1 or (1 - (t - 0.7) / 0.3))
			end
		end
	end
	if not active then
		ownFrame:SetScript("OnUpdate", nil)
	end
end

local function ToOwn(text, r, g, b, big)
	if not ownFrame then
		ownFrame = CreateFrame("Frame", nil, UIParent)
		ownFrame:SetSize(1, 1)
		ownFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
		ownFrame:SetFrameStrata("HIGH")
		for index = 1, 8 do
			local line = ownFrame:CreateFontString(nil, "OVERLAY", "CombatTextFont")
			line:Hide()
			ownLines[index] = line
		end
	end
	local pick, oldest = nil, -1
	for index = 1, #ownLines do
		local line = ownLines[index]
		if not line.age then
			pick = line
			break
		end
		if line.age > oldest then
			pick, oldest = line, line.age
		end
	end
	-- New lines start a little lower than a line that has just started, so they do not overlap.
	local base = 0
	for index = 1, #ownLines do
		local line = ownLines[index]
		if line ~= pick and line.age and line.age < 0.35 then
			base = math.min(base, line.base - 22)
		end
	end
	pick.base = base
	pick.age = 0
	pick:SetText(text)
	pick:SetTextColor(r, g, b)
	pick:SetTextHeight(big and 26 or 20)
	pick:SetAlpha(1)
	pick:Show()
	ownFrame:SetScript("OnUpdate", OwnUpdate)
	return true
end

-- The same name within this many seconds is shown once (a proc can be seen as a
-- cast and as a buff at the same time).
local REPEAT_WINDOW = 1.0
local recent = {}

function ns.Show(kind, name, icon, label)
	local db = ns.db
	if not db or not db.enabled or type(name) ~= "string" or ns.IsIgnored(name) then
		return
	end
	local now = ns.Now()
	local key = name:lower()
	if recent[key] and now - recent[key] < REPEAT_WINDOW then
		return
	end
	recent[key] = now

	local color = ns.COLORS[kind] or ns.COLORS.proc
	local r, g, b = color[1], color[2], color[3]
	local big = kind == "trinket"
	local text
	if kind == "buff" then
		text = "+" .. name
	elseif kind == "trinket" then
		text = (label or name) .. "!"
	else
		text = name .. "!"
	end
	local withIcon = text
	if db.icons and icon then
		withIcon = "|T" .. tostring(icon) .. ":0:0:0:0:64:64:5:59:5:59|t " .. text
	end

	local mode = db.output
	if mode == "blizzard" then
		if not ToBlizzard(withIcon, r, g, b, big) then
			ToOwn(withIcon, r, g, b, big)
		end
	elseif mode == "parrot" then
		if not ToParrot(text, r, g, b, big, icon) then
			ToOwn(withIcon, r, g, b, big)
		end
	else
		ToOwn(withIcon, r, g, b, big)
	end
	ns.Debug(kind .. ": " .. name)
end
