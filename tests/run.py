"""Runs the addon against a small fake WoW client: python tests/run.py [combat log] [player name]"""
import csv, datetime, pathlib, sys
from lupa.lua51 import LuaRuntime

ROOT = pathlib.Path(__file__).resolve().parent.parent / "ProcTextForever"
MOCK = r'''
names = {}; now = 100; timers = {}; shown = {}; shownAt = {}; grouped = false; speeds = { 2.0 }; trinket = 11815
GetTime = function() return now end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
bit = { band = function(a, b) local r, p = 0, 1
  while a > 0 and b > 0 do if a % 2 == 1 and b % 2 == 1 then r = r + p end
  a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2 end return r end }
C_Timer = { After = function(d, f) timers[#timers + 1] = { now + d, f } end }
local function widget() return setmetatable({}, { __index = function(_, k)
  if k == "age" or k == "base" then return nil end
  return function(self, a, b) if k == "SetScript" and a == "OnEvent" then fire = b end
    if k == "CreateFontString" then return widget() end end end }) end
CreateFrame = widget; UIParent = widget(); SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) lastChat = t end }
UnitGUID = function(u) return u end; UnitExists = function(u) return u == "target" end
UnitCanAttack = function() return true end; UnitAttackSpeed = function() return speeds[1], speeds[2] end
IsInGroup = function() return grouped end; IsInRaid = function() return false end
GetInventoryItemID = function(_, s) if s == 13 then return trinket end if s == 16 then return 1 end end
GetInventoryItemLink = function(_, s) if s == 13 then return "item:11815::|h[Hand of Justice]|h" end
  if s == 16 then return "item:1:803:|h[Sword]|h" end end
GetInventoryItemTexture = function() return 1 end
C_Spell = { GetSpellName = function(id) return names[id] or "Spell" .. id end }
C_UnitAuras = { GetAuraDataByIndex = function() return nil end }
function advance(t)
  while true do
    local best
    for i, x in ipairs(timers) do if x[1] <= t and (not best or x[1] < timers[best][1]) then best = i end end
    if not best then break end
    local x = table.remove(timers, best); now = math.max(now, x[1]); x[2]()
  end
  now = t
end
function ev(...) fire(nil, ...) end
function hit(t) advance(t); ev("UNIT_COMBAT", "target", "WOUND", "", 1, 1) end
function cast(t, id) advance(t); ev("UNIT_SPELLCAST_SENT", "player", "", "g" .. t, id)
  ev("UNIT_SPELLCAST_SUCCEEDED", "player", "g" .. t, id) end
'''

def client(**settings):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(MOCK)
    ns = lua.table()
    for name in ("Core", "Detect", "Commands"):
        chunk = lua.eval("function(src, name) return assert(loadstring(src, name)) end")(
            (ROOT / f"{name}.lua").read_text(encoding="utf-8"), name)
        chunk("ProcTextForever", ns)
    g = lua.globals()
    for key, value in settings.items():
        g[key] = value
    g.ev("ADDON_LOADED", "ProcTextForever"); g.ev("PLAYER_LOGIN"); g.ev("PLAYER_ENTER_COMBAT")
    lua.eval("function(ns) ns.Show = function(kind, name) shown[#shown + 1] = name; shownAt[#shownAt + 1] = now end end")(ns)
    assert not ns.lastError, ns.lastError
    return lua, g, ns

def result(g, ns):
    g.advance(g.now + 5)
    assert not ns.lastError, ns.lastError
    return list(g.shown.values())

def scenarios():
    def run(hits=(), casts=(), **settings):
        lua, g, ns = client(**settings)
        if "speeds" not in settings: g.speeds = lua.table(2.0)
        else: g.speeds = lua.table(*settings["speeds"])
        for t, what in sorted([(t, None) for t in hits] + list(casts), key=lambda x: x[0]):
            g.hit(100 + t) if what is None else g.cast(100 + t, what)
        return result(g, ns)
    HOJ = ["Hand of Justice"]
    assert run([1, 3, 5, 7]) == []
    assert run([1, 3, 3.02, 5]) == HOJ, "extra attack after a swing"
    assert run([1, 1.9, 1.93, 3], [(1.9, 50)]) == HOJ, "extra attack off an ability between swings"
    assert run([1, 3, 3.02, 5], [(3.01, 50)]) == [], "ability landing with a swing"
    assert run([1, 1.01, 3, 3.01], speeds=(2.0, 2.0)) == [], "both weapons together"
    assert run([1, 1.01, 3, 3.01, 3.02], speeds=(2.0, 2.0)) == HOJ, "dual wield extra attack"
    assert run([1, 3, 3.02], grouped=True) == [], "group: timing is not proof"
    assert run([1, 3, 3.02], trinket=1) == [], "no extra attack item"
    lua, g, ns = client(grouped=True)
    g.ev("COMBAT_TEXT_UPDATE", "EXTRA_ATTACKS")
    assert result(g, ns) == HOJ, "combat text works in a group"
    lua, g, ns = client()
    g.ev("UNIT_COMBAT", "target", "WOUND", "", 1, 4)
    assert result(g, ns) == ["Fiery Weapon"]
    lua.execute('for _, c in ipairs({"", "status", "test", "auras", "debug", "watched", "ignored"}) do SlashCmdList.PROCTEXTFOREVER(c) end')
    g.hit(g.now + 1); result(g, ns)
    print("scenarios ok")

def replay(path, who, speeds):
    """Feeds one player's real hits through the detector and compares with the log's extra attacks."""
    lua, g, ns = client()
    g.speeds = lua.table(*speeds)
    base, truth, hits, target = None, [], 0, None
    for line in open(path, encoding="utf-8", errors="replace"):
        stamp, _, rest = line.partition("  ")
        if f'"{who}' not in rest: continue
        f = next(csv.reader([rest]))
        if not f[2].startswith(who): continue
        t = datetime.datetime.strptime(stamp, "%m/%d/%Y %H:%M:%S.%f").timestamp()
        base = base or t - 200
        t -= base
        if f[0] in ("SWING_DAMAGE", "SWING_MISSED") or (f[0] in ("SPELL_DAMAGE", "SPELL_MISSED", "SPELL_PERIODIC_DAMAGE") and f[11] == "0x1"):
            if f[0].startswith("SWING"): target = f[5]
            elif f[5] != target: continue
            g.hit(max(t, g.now)); hits += 1
        elif f[0] == "SPELL_CAST_SUCCESS":
            g.names[int(f[9])] = f[10]
            g.cast(max(t, g.now), int(f[9]))
        elif f[0] == "SPELL_EXTRA_ATTACKS": truth.append(t)
    shown = result(g, ns)
    if "-v" in sys.argv:
        print([round(x + base, 2) for x in g.shownAt.values()])
    print(f"{who}: {hits} hits, {len(truth)} extra attacks in the log, {len(shown)} shown")

scenarios()
if len(sys.argv) > 2:
    replay(sys.argv[1], sys.argv[2], [float(x) for x in sys.argv[3:] if x != "-v"] or [2.0])
