-- Methox Ledger: what can I craft today and sell to a vendor for more than it costs?
--
-- It remembers, per character, the professions and recipes it has seen (a profession's
-- recipes are read when its window is open), prices every reagent at the cheaper of
-- Auctionator's last auction house scan and what a merchant asked, and compares that with
-- what a vendor pays for the result. Two views use the answer:
--   Window.lua   /ledger: every recipe that pays, of all your characters, with a shopping list
--   Pane.lua     one line under the recipe in the game's own profession window, and a
--                mark on the recipes that pay in its list
-- Since 0.9.0 it also lays out the cheapest way to level a profession (Level.lua, with
-- LevelData.lua for what the client does not say): the LEVEL view of the list.
-- Since 0.10.0 the list has a second buyer: AH, what a recipe would leave if its result
-- sold on the auction house at the lowest price listed there, less the house's cut.
--
-- It only advises. It never buys, crafts or sells, and it looks at nothing in a fight.
-- It notes what you put up on the auction house yourself and what of it sold (/ledger sold).
-- It does keep count of a "round": the money that left at the auction house and at
-- merchants and the money vendors paid, so the list can say what was really earned.
-- Auctionator knows the lowest buyout only, so every reagent comes with a ceiling: the
-- highest price at which the recipe still pays.

local ADDON_NAME = ...
local ML = CreateFrame("Frame", "MethoxLedgerCore")
MethoxLedger = ML

-- It runs on every character. Each is remembered under its own name, so what it reads on
-- one shows on the others of the same account.
local function Key(s) return ((s or ""):lower():gsub("[%s%-]", "")) end

-- This character's name. On this client a name has two parts, which UnitName gives as two
-- values; on a client with one-part names the second value is absent.
function ML.Character()
	local ok, first, last = pcall(UnitName, "player")
	if not ok or type(first) ~= "string" or first == "" then return nil end
	if type(last) == "string" and last ~= "" then return first .. " " .. last end
	return first
end

local PREFIX = "|cff8788eeMethox Ledger|r "
local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg)) end
ML.Print = Print

local DEFAULTS = {
	point = { "CENTER", "CENTER", 0, 40 },
	scale = 1.0,
	who = "all",     -- which character the window lists: "all" or a character's name
	view = "profit", -- what the window shows: "profit" (what pays at a vendor), "ah" (what would pay on the auction house), "de" (disenchanted), "level" (the route to level a profession)
	levelScope = "step", -- the LEVEL view's shopping list: for the "step" on show or for "all" of the route
	details = false, -- the round at the bottom of the list: its second line open or not
	times = 20,      -- the shopping list is for this many crafts
	keep = 2000,     -- copper MAX leaves in the purse (the user: "iets van ruimte om te bewegen, misschien 20s")
	pane = true,     -- the line and the marks in the game's profession window
	live = true,     -- with the auction house open, ask it for the price ladder of what is on the shopping list
	minimap = { angle = 200, show = true }, -- the button on the minimap: where on its edge, and whether
	chars = {},      -- per character: profs[name] = { skill, max, at, recipes[id] = {...} }
	avoid = {},      -- per character: recipes[id] = true the levelling route must leave out (AVOID in the LEVEL view)
	round = {},      -- since, ah (spent there), bought and sold (at merchants): real money, all characters
	bought = {},     -- the last auction house purchases: at, who, id, n, paid, ceiling, recipe
	basis = {},      -- per character and item: n units still carried and what was paid for them
	posts = {},      -- what was put up on the auction house: at, who, id, name, n, left, each, first, sold, expired
	sold = {},       -- the sales read off the auction house's mail: at, who, name, n, gross, cut, waited
	watching = true, -- with the auction house open, read the ladders of the watched items every few minutes
	watch = {},      -- item ids the user asked to have watched
	unwatched = {},  -- item ids of his own auctions he took off the watch
	cooldowns = {},  -- per character and recipe: ready (the moment it can be made again), by ("client" or "cast"), at
	flow = {},       -- per watched item what left its ladder between readings: n, secs, front, money, pulled, added, trail
	log = {},        -- quiet log: what was read and what went wrong
	probe = {},      -- quiet log: what this client's profession API answered
}

local DB
local me -- this character's name, the key of its entry in DB.chars

local MAX_AGE = 2    -- days: an auction price older than this is no price
local CUT = 0.05     -- what the auction house keeps of a sale (5% on this client's invoices)
ML.CUT = CUT
local THIN = 0.20    -- a reagent less than this far under its ceiling makes the recipe "thin"
ML.THIN = THIN
ML.MAX_AGE = MAX_AGE

---------------------------------------------------------------------------
-- Quiet log
---------------------------------------------------------------------------
local function Log(what)
	if not DB then return end
	local log = DB.log
	log[#log + 1] = { at = date("%Y-%m-%d %H:%M:%S"), what = tostring(what) }
	while #log > 40 do table.remove(log, 1) end
end
ML.Log = Log

-- Calls a function that may not exist or may throw; nil then.
local function Call(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c = pcall(fn, ...)
	if ok then return a, b, c end
	return nil
end
ML.Call = Call

---------------------------------------------------------------------------
-- Reading a profession (only while its window is open)
---------------------------------------------------------------------------
local T = C_TradeSkillUI
local BASIC = (Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic) or 1

local function Shape(t)
	if type(t) ~= "table" then return type(t) end
	local keys = {}
	for k, v in pairs(t) do keys[#keys + 1] = tostring(k) .. "=" .. (type(v) == "table" and "{}" or tostring(v)) end
	table.sort(keys)
	return table.concat(keys, ", ")
end

local function ReadRecipe(id)
	local info = Call(T.GetRecipeInfo, id)
	if type(info) ~= "table" or type(info.name) ~= "string" then return nil end
	local schematic = Call(T.GetRecipeSchematic, id, false)
	if type(schematic) ~= "table" then return nil end
	if not DB.probe.schematic then
		DB.probe.recipeInfo = Shape(info)
		DB.probe.schematic = Shape(schematic)
		DB.probe.slot = Shape(schematic.reagentSlotSchematics and schematic.reagentSlotSchematics[1])
	end
	local item = schematic.outputItemID
	if type(item) ~= "number" then
		local out = Call(T.GetRecipeOutputItemData, id)
		if type(out) == "table" then
			item = out.itemID
			if type(item) ~= "number" and type(out.hyperlink) == "string" then item = tonumber(out.hyperlink:match("item:(%d+)")) end
		end
	end
	-- A recipe that makes nothing to hold, an enchant, was left out until 0.17.0. It has no
	-- place in the lists of what to sell, but it is often the cheapest skill point (the
	-- user saw the route send him to Runed Silver Rods at 20 silver where an enchant on his
	-- own boots cost 4, 2026-11-28). Kept without an item: only the levelling route uses it.
	local enchant
	if type(item) ~= "number" then item, enchant = nil, true end
	local reagents = {}
	for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
		local first = slot.reagents and slot.reagents[1]
		if slot.reagentType == BASIC and first and type(first.itemID) == "number" then
			reagents[#reagents + 1] = { first.itemID, slot.quantityRequired or 1 }
		end
	end
	if #reagents == 0 then return nil end
	local cast = 3
	local spell = C_Spell and Call(C_Spell.GetSpellInfo, id)
	if type(spell) == "table" and type(spell.castTime) == "number" and spell.castTime > 0 then cast = spell.castTime / 1000 end
	-- a recipe on a cooldown (a transmute): how long, in seconds. Under a minute is no
	-- cooldown worth the name.
	local wait = Call(GetSpellBaseCooldown, id)
	wait = (type(wait) == "number" and wait >= 60000) and math.floor(wait / 1000 + 0.5) or nil
	-- what it asks for besides its reagents (a Philosopher's Stone), by name
	local tools
	local asks = Call(T.GetRecipeRequirements, id)
	if type(asks) == "table" then
		if not DB.probe.requirement and asks[1] then DB.probe.requirement = Shape(asks[1]) end
		local names = {}
		for _, r in ipairs(asks) do
			if type(r) == "table" and type(r.name) == "string" and r.name ~= "" then names[#names + 1] = r.name end
		end
		if #names > 0 then tools = table.concat(names, ", ") end
	end
	local low, high = schematic.quantityMin, schematic.quantityMax
	local count = (type(low) == "number" and low > 0) and low or 1
	local most = (type(high) == "number" and high > count) and high or nil
	return {
		name = info.name, icon = info.icon, item = item, count = count,
		most = most,           -- a craft makes count to most; nil when it always makes count
		varies = most and true or nil,
		cast = cast, reagents = reagents, learned = info.learned and true or false,
		wait = wait, tools = tools, enchant = enchant,
	}
end

local function Index()
	if not (DB and me and T) then return end
	if InCombatLockdown and InCombatLockdown() then return end
	-- someone else's profession (a link, a guild window, an NPC) is not ours to remember
	if Call(T.IsTradeSkillLinked) or Call(T.IsTradeSkillGuild) or Call(T.IsNPCCrafting) then return end
	if T.IsTradeSkillReady and not Call(T.IsTradeSkillReady) then return end

	local base, child = Call(T.GetBaseProfessionInfo), Call(T.GetChildProfessionInfo)
	DB.probe.base, DB.probe.child = Shape(base), Shape(child)
	if type(base) ~= "table" then base = {} end
	if type(child) ~= "table" then child = {} end
	local name = base.professionName or child.parentProfessionName or child.professionName
	if type(name) ~= "string" or name == "" then return end
	local skill = ((child.skillLevel or 0) > 0 and child.skillLevel) or base.skillLevel or 0
	local max = ((child.maxSkillLevel or 0) > 0 and child.maxSkillLevel) or base.maxSkillLevel or 0

	local ids = Call(T.GetAllRecipeIDs)
	if type(ids) ~= "table" then
		Log(name .. ": GetAllRecipeIDs gave " .. type(ids))
		return
	end
	local recipes, total, known = {}, 0, 0
	for _, id in ipairs(ids) do
		local recipe = ReadRecipe(id)
		if recipe then
			recipes[id] = recipe
			total = total + 1
			if recipe.learned then known = known + 1 end
		end
	end
	if total == 0 and #ids > 0 then
		Log(("%s: %d recipes listed, none readable"):format(name, #ids))
		return
	end

	local char = DB.chars[me]
	if not char then char = { profs = {} } DB.chars[me] = char end
	char.realm = Call(GetRealmName)
	char.side = Call(UnitFactionGroup, "player") or char.side -- "Alliance" or "Horde", for FACTION_PLAN
	local before = char.profs[name]
	char.profs[name] = { skill = skill, max = max, at = time(), recipes = recipes }
	if not before or before.skill ~= skill or before.known ~= known then
		-- one line per profession while only its skill moves: a point a line pushed everything
		-- else out of the log while levelling
		local text = ("%s %d/%d: %d recipes with an item, %d known"):format(name, skill, max, total, known)
		local last = DB.log[#DB.log]
		if last and last.prof == name and before and before.known == known then
			last.at, last.what = date("%Y-%m-%d %H:%M:%S"), text
		else
			Log(text)
			DB.log[#DB.log].prof = name
		end
	end
	char.profs[name].known = known
	ML.Changed()
	if ML.Prune then ML.Prune("a profession window") end
	if ML.ReadCooldowns then
		local ok, err = pcall(ML.ReadCooldowns, "a profession window")
		if not ok then Log("cooldown: " .. tostring(err)) end
	end
end

-- A profession the character dropped stayed in the list for good: it is only read when its
-- window is open, and a profession that is gone has no window (the user dropped Mining
-- for Alchemy and kept seeing MINING among his professions, and his smelting kept counting
-- as something he could make himself; 2026-11-26). The client names the two professions a
-- character has; one of the kind that takes such a place and is no longer named is
-- dropped. Cooking, Fishing and First Aid are not of that kind and are never dropped here.
local PRIMARY = { Alchemy = true, Blacksmithing = true, Enchanting = true, Engineering = true, Herbalism = true, Inscription = true,
	Jewelcrafting = true, Leatherworking = true, Mining = true, Skinning = true, Tailoring = true }

local function Drop(name, why)
	local char = DB.chars[me]
	if not (char and char.profs[name]) then return false end
	char.profs[name] = nil
	if DB.levelProf == name then DB.levelProf = nil end
	Log(("%s: %s, dropped from the list"):format(name, why))
	ML.Changed()
	return true
end

local function Prune(when)
	if not (DB and me) then return end
	if InCombatLockdown and InCombatLockdown() then return end
	if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then
		DB.probe.professions = "the client has no GetProfessions"
		return
	end
	local ok, first, second = pcall(GetProfessions)
	if not ok then
		DB.probe.professions = "GetProfessions: " .. tostring(first)
		return
	end
	local has, said = {}, {}
	for i = 1, 2 do
		local index = i == 1 and first or second
		if type(index) == "number" then
			local name = Call(GetProfessionInfo, index)
			if type(name) == "string" and name ~= "" then
				has[name] = true
				said[#said + 1] = name
			end
		end
	end
	DB.probe.professions = (#said > 0 and table.concat(said, ", ") or "none named") .. " (" .. when .. ")"
	-- nothing named: the client has not got that far yet, or cannot say; no ground to drop on
	if #said == 0 then return end
	local char = DB.chars[me]
	local gone = {}
	for name in pairs(char and char.profs or {}) do
		if PRIMARY[name] and not has[name] then gone[#gone + 1] = name end
	end
	for _, name in ipairs(gone) do Drop(name, "no longer a profession of this character") end
end
ML.Prune = Prune

---------------------------------------------------------------------------
-- Cooldowns (0.23.0)
---------------------------------------------------------------------------
-- The game shows what is left of a transmute's cooldown only in the profession window of
-- the character that has it. The user asked for a place that keeps them for all of his
-- characters (2026-12-13). Kept as the moment it is ready again, so it stays right on
-- another character and after logging out: DB.cooldowns[character][recipe] = { ready, by,
-- at }. Two sources. The client, asked for what is left (nobody saw these calls answer for
-- a recipe on this client: probe.cooldown says what they gave). And the character's own
-- cast of the recipe, which starts the length the client gave for it. What the client
-- says is left wins; when it says "none" while a cast says otherwise, the cast stands
-- and the log says so, since a wrong "ready" is worse than a late one.
local COOL_MIN = 3600       -- a recipe's cooldown from an hour up is kept
local COOL_SAY = 20 * 3600  -- the line at login is for those of about a day or longer
local COOL_SOON = 2 * 3600  -- ... that are ready, or will be within this

local function Secret(v) return type(issecretvalue) == "function" and issecretvalue(v) end

-- What the client says is left of a recipe's cooldown: seconds, 0 for none, nil when it
-- does not say; and how it answered.
local function ClientLeft(id, wait)
	local how, answered = {}, false
	if T and type(T.GetRecipeCooldown) == "function" then
		local ok, left = pcall(T.GetRecipeCooldown, id)
		how[#how + 1] = "recipe: " .. (not ok and "threw" or Secret(left) and "secret" or tostring(left))
		if ok and not Secret(left) then
			answered = true
			if type(left) == "number" and left > 0 and left <= wait + 60 then return left, table.concat(how, ", ") end
		end
	end
	local start, length, ok
	if C_Spell and type(C_Spell.GetSpellCooldown) == "function" then
		local cd
		ok, cd = pcall(C_Spell.GetSpellCooldown, id)
		if ok and type(cd) == "table" then start, length = cd.startTime, cd.duration end
	elseif type(GetSpellCooldown) == "function" then
		ok, start, length = pcall(GetSpellCooldown, id)
	end
	if Secret(start) or Secret(length) then
		how[#how + 1] = "spell: secret"
	elseif ok and type(start) == "number" and type(length) == "number" then
		how[#how + 1] = ("spell: %.0f of %.0f"):format(start, length)
		-- under a minute is the pause after any cast, not this recipe's cooldown
		if length >= 60 then
			local left = start + length - GetTime()
			-- a start from before the computer was restarted gives nonsense: no answer then
			if left > wait + 60 then return nil, table.concat(how, ", ") end
			return math.max(0, left), table.concat(how, ", ")
		end
		answered = true
	elseif ok ~= nil then
		how[#how + 1] = "spell: " .. (ok and "nothing" or "threw")
	end
	return answered and 0 or nil, table.concat(how, ", ")
end

local function ReadCooldowns(when)
	if not (DB and me) then return end
	if InCombatLockdown and InCombatLockdown() then return end
	local char = DB.chars[me]
	if not char then return end
	DB.cooldowns[me] = DB.cooldowns[me] or {}
	local mine, changed, now = DB.cooldowns[me], false, time()
	for _, prof in pairs(char.profs) do
		for id, r in pairs(prof.recipes or {}) do
			if r.learned and r.wait and r.wait >= COOL_MIN then
				local left, how = ClientLeft(id, r.wait)
				local said = ("%s: %s, so %s (%s)"):format(r.name, how, tostring(left and math.floor(left)), when)
				DB.probe.cooldown = said
				if left and left > 0 then DB.probe.cooldownRunning = said end
				local c = mine[id]
				if left and left > 0 then
					local ready = now + math.floor(left + 0.5)
					if not c or math.abs(c.ready - ready) > 60 then
						mine[id] = { ready = ready, by = "client", at = now }
						changed = true
					end
				elseif left == 0 then
					if not c then
						mine[id] = { ready = 0, by = "client", at = now }
						changed = true
					elseif c.ready > now + 60 and not c.clash then
						c.clash = now
						Log(("cooldown: the client says %s is ready, its %s says not for %d min (%s)"):format(r.name, c.by, math.floor((c.ready - now) / 60), how))
					end
				end
			end
		end
	end
	if changed then ML.Changed() end
end

-- The character's own cast of a recipe that has a cooldown starts it.
local function CastDone(unit, spell)
	if not (DB and me) or Secret(unit) or Secret(spell) or unit ~= "player" or type(spell) ~= "number" then return end
	local char = DB.chars[me]
	for _, prof in pairs(char and char.profs or {}) do
		local r = prof.recipes and prof.recipes[spell]
		if r and r.wait and r.wait >= COOL_MIN then
			r.learned = true -- it was just cast
			DB.cooldowns[me] = DB.cooldowns[me] or {}
			DB.cooldowns[me][spell] = { ready = time() + r.wait, by = "cast", at = time() }
			ML.Changed()
			-- recipes that share its cooldown: the client knows, a moment later
			C_Timer.After(1.5, function()
				local ok, err = pcall(ReadCooldowns, "a cast")
				if not ok then Log("cooldown: " .. tostring(err)) end
			end)
			return
		end
	end
end

-- Seconds left of a character's cooldown on a recipe, 0 when ready, nil when never seen.
function ML.Cooldown(who, id)
	local c = DB and DB.cooldowns[who] and DB.cooldowns[who][id]
	if not c then return nil end
	return math.max(0, c.ready - time())
end

-- "ready", "in 40 min", "in 31 h", "in 3 d 2 h"
function ML.Until(left)
	if left <= 0 then return "ready" end
	if left < 3600 then return ("in %d min"):format(math.max(1, math.floor(left / 60 + 0.5))) end
	if left < 48 * 3600 then return ("in %d h"):format(math.floor(left / 3600 + 0.5)) end
	local hours = math.floor(left / 3600 + 0.5)
	return ("in %d d %d h"):format(math.floor(hours / 24), hours % 24)
end

-- Every cooldown seen, of all characters: who, id, name, wait, left. The ready ones
-- first, then by what is left.
function ML.Cooldowns()
	local list = {}
	for who, char in pairs(DB and DB.chars or {}) do
		for _, prof in pairs(char.profs or {}) do
			for id, r in pairs(prof.recipes or {}) do
				local left = r.learned and r.wait and r.wait >= COOL_MIN and ML.Cooldown(who, id)
				if left then list[#list + 1] = { who = who, id = id, name = r.name, wait = r.wait, left = left } end
			end
		end
	end
	table.sort(list, function(a, b)
		if a.left ~= b.left then return a.left < b.left end
		if a.who ~= b.who then return a.who < b.who end
		return a.name < b.name
	end)
	return list
end

-- The COOLDOWNS view (0.26.0): every learned recipe with a cooldown, of all characters, also
-- those never seen running (left nil), with what is known of the last one: ready (the
-- moment), at (when it was read or cast) and by ("client" or "cast").
function ML.CooldownBook()
	local list = {}
	for who, char in pairs(DB and DB.chars or {}) do
		for prof, p in pairs(char.profs or {}) do
			for id, r in pairs(p.recipes or {}) do
				if r.learned and r.wait and r.wait >= COOL_MIN then
					local c = DB.cooldowns[who] and DB.cooldowns[who][id]
					list[#list + 1] = {
						who = who, id = id, prof = prof, name = r.name, item = r.item, icon = r.icon, wait = r.wait,
						left = ML.Cooldown(who, id), ready = c and c.ready, at = c and c.at, by = c and c.by,
					}
				end
			end
		end
	end
	return list
end

ML.COOL_SAY = COOL_SAY

-- One line in the chat at login, only when a long cooldown is ready or nearly.
local function SayCooldowns()
	local parts, more = {}, 0
	for _, c in ipairs(ML.Cooldowns()) do
		if c.wait >= COOL_SAY and c.left <= COOL_SOON then
			if #parts < 4 then
				parts[#parts + 1] = ("|cffffffff%s|r %s (%s)"):format(c.name, ML.Until(c.left), c.who)
			else
				more = more + 1
			end
		end
	end
	if #parts == 0 then return end
	Print("cooldowns: " .. table.concat(parts, ", ") .. (more > 0 and (" and %d more"):format(more) or ""))
end

ML.ReadCooldowns = ReadCooldowns

-- A recipe learned at a trainer was only known to the Ledger once the profession window
-- had been open again: the route went on saying "TRAINER, ..." for what the user had just
-- bought, standing at the trainer (2026-12-13). The client names the recipe when it is
-- learned; the next reading of the window still has the last word.
local function Learned(id)
	if not (DB and me) then return end
	DB.probe.learned = Secret(id) and "secret" or (type(id) .. " " .. tostring(id))
	if Secret(id) or type(id) ~= "number" then return end
	local char = DB.chars[me]
	for name, prof in pairs(char and char.profs or {}) do
		local r = prof.recipes and prof.recipes[id]
		if r and not r.learned then
			r.learned = true
			prof.known = (prof.known or 0) + 1
			Log(("%s: learned %s"):format(name, r.name))
			ML.Changed()
		end
	end
end

local queued
local function QueueIndex()
	if queued then return end
	queued = true
	C_Timer.After(0.4, function()
		queued = false
		local ok, err = pcall(Index)
		if not ok then Log("index: " .. tostring(err)) end
	end)
end

---------------------------------------------------------------------------
-- Prices
---------------------------------------------------------------------------
local CALLER = "MethoxLedger"
local function API() return Auctionator and Auctionator.API and Auctionator.API.v1 end

function ML.HasPrices() return API() ~= nil end

-- The lowest buyout of the last scan, or nil when it was not seen in the last days.
function ML.AuctionPrice(id)
	local A = API()
	if not A then return nil end
	local price = Call(A.GetAuctionPriceByItemID, CALLER, id)
	if type(price) ~= "number" or price <= 0 then return nil end
	local age = Call(A.GetAuctionAgeByItemID, CALLER, id)
	if type(age) ~= "number" or age > MAX_AGE then return nil end
	return price
end

-- What a merchant asked, if the user ever stood at one that sells it.
function ML.VendorPrice(id)
	local A = API()
	if not A then return nil end
	local price = Call(A.GetVendorPriceByItemID, CALLER, id)
	if type(price) == "number" and price > 0 then return price end
	return nil
end

-- What a vendor pays for one. nil while the client does not have the item yet.
local sell, asked = {}, {}
function ML.SellPrice(id)
	local known = sell[id]
	if known ~= nil then return known > 0 and known or nil end
	local get = C_Item and C_Item.GetItemInfo or GetItemInfo
	local ok, name, _, _, _, _, _, _, _, _, _, price = pcall(get, id)
	if ok and name and type(price) == "number" then
		sell[id] = price
		return price > 0 and price or nil
	end
	if not asked[id] and C_Item and C_Item.RequestLoadItemDataByID then
		asked[id] = true
		pcall(C_Item.RequestLoadItemDataByID, id)
	end
	return nil
end

function ML.ItemName(id)
	local get = C_Item and C_Item.GetItemInfo or GetItemInfo
	local ok, name = pcall(get, id)
	if ok and type(name) == "string" then return name end
	return "item " .. tostring(id)
end

function ML.ItemIcon(id)
	local icon = C_Item and Call(C_Item.GetItemIconByID, id)
	return icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- Crafted items the build marks as not disenchantable (the enchanter's own wands, a soul
-- bag): Auctionator's value goes by kind, quality and level only and would price them.
local NO_DISENCHANT = {
-- 10 items, build 1.60.1.71542; made by _tools\nodisenchant.js
	[249385] = true, -- Enchanting: Brilliant Wand
	[249234] = true, -- Enchanting: Dreambough Wand
	[249237] = true, -- Enchanting: Greater Eternal Wand
	[11288] = true, -- Enchanting: Greater Magic Wand
	[217287] = true, -- Enchanting: Greater Mystic Wand
	[249232] = true, -- Enchanting: Lesser Eternal Wand
	[11287] = true, -- Enchanting: Lesser Magic Wand
	[11289] = true, -- Enchanting: Lesser Mystic Wand
	[249144] = true, -- Enchanting: Twisted Nether Wand
	[279271] = true, -- Tailoring: Felblood Soul Bag
}

-- What disenchanting one of an item brings on the auction house, before its cut, and
-- whether it binds when picked up. Auctionator works the value out (its
-- GetDisenchantPriceByItemID: the dust, essences and shards an item of that kind, quality
-- and level gives, each at its lowest buyout, weighed by Classic's odds; whether Forever
-- keeps those odds is not known). nil when the item cannot be disenchanted, has no value
-- or the client does not have it yet (it is asked for, and the lists redraw when it comes).
local binds = {}
function ML.Disenchant(id)
	if NO_DISENCHANT[id] then return nil end
	local A = API()
	if not (A and A.GetDisenchantPriceByItemID) then return nil end
	if binds[id] == nil then
		local get = C_Item and C_Item.GetItemInfo or GetItemInfo
		local ok, name, _, _, _, _, _, _, _, _, _, _, _, _, bind = pcall(get, id)
		if not (ok and name) then
			ML.SellPrice(id) -- asks the client for it
			return nil
		end
		binds[id] = bind == 1
	end
	local value = Call(A.GetDisenchantPriceByItemID, CALLER, id)
	if type(value) ~= "number" or value <= 0 then return nil end
	return { value = value, bop = binds[id] }
end

-- Which characters of the account can disenchant: those with Enchanting, the highest skill first.
function ML.Enchanters()
	local list = {}
	for who, char in pairs(DB.chars) do
		local prof = char.profs and char.profs.Enchanting
		if prof then list[#list + 1] = { who = who, skill = prof.skill or 0 } end
	end
	table.sort(list, function(a, b)
		if a.skill ~= b.skill then return a.skill > b.skill end
		return a.who < b.who
	end)
	return list
end

-- Seconds since Auctionator's last full scan, or nil.
function ML.ScanAge()
	local saved = _G.AUCTIONATOR_SAVEDVARS
	local at = type(saved) == "table" and saved.TimeOfLastBrowseScan
	if type(at) == "number" and at > 0 then return time() - at end
	return nil
end

---------------------------------------------------------------------------
-- The sums
---------------------------------------------------------------------------
-- Reagents a vendor sells with unlimited stock, and their list price in copper (the
-- build's own table; read off the merchants one account has stood at). Auctionator only
-- knows a merchant's price once this account has seen that merchant, so on a fresh
-- account thread and vials would look like auction house goods. A reputation discount
-- makes the real price up to a tenth lower.
local VENDOR_LIST = {
	[159] = 5, -- Refreshing Spring Water
	[1179] = 25, -- Ice Cold Milk
	[1205] = 100, -- Melon Juice
	[1645] = 400, -- Moonberry Juice
	[1708] = 200, -- Sweet Nectar
	[2320] = 10, -- Coarse Thread
	[2321] = 100, -- Fine Thread
	[2324] = 25, -- Bleach
	[2325] = 1000, -- Black Dye
	[2594] = 1500, -- Flagon of Dwarven Honeymead
	[2596] = 120, -- Skin of Dwarven Stout
	[2604] = 50, -- Red Dye
	[2605] = 100, -- Green Dye
	[2678] = 2, -- Mild Spices
	[2686] = 50, -- Thunder Ale
	[2692] = 40, -- Hot Spices
	[2723] = 50, -- Bottle of Dalaran Noir
	[2880] = 100, -- Weak Flux
	[2894] = 50, -- Rhapsody Malt
	[2928] = 20, -- Dust of Decay
	[2930] = 50, -- Essence of Pain
	[3030] = 1.5, -- Razor Arrow
	[3371] = 4, -- Empty Vial
	[3372] = 40, -- Leaded Vial
	[3466] = 2000, -- Strong Flux
	[3713] = 160, -- Soothing Spices
	[3857] = 500, -- Coal
	[4289] = 50, -- Salt
	[4291] = 500, -- Silken Thread
	[4340] = 350, -- Gray Dye
	[4341] = 500, -- Yellow Dye
	[4342] = 2500, -- Purple Dye
	[4399] = 200, -- Wooden Stock
	[4400] = 2000, -- Heavy Stock
	[4470] = 38, -- Simple Wood
	[4536] = 5, -- Shiny Red Apple
	[5173] = 100, -- Deathweed
	[6217] = 124, -- Copper Rod
	[6260] = 50, -- Blue Dye
	[6261] = 1000, -- Orange Dye
	[6530] = 100, -- Nightcrawlers
	[8343] = 2000, -- Heavy Silken Thread
	[8766] = 800, -- Morning Glory Dew
	[8923] = 200, -- Essence of Agony
	[8924] = 100, -- Dust of Deterioration
	[8925] = 500, -- Crystal Vial
	[10284] = 200, -- Simple Flour
	[10290] = 2500, -- Pink Dye
	[10647] = 2000, -- Engineer's Ink
	[10648] = 500, -- Blank Parchment
	[11291] = 4500, -- Star Wood
	[14341] = 5000, -- Rune Thread
	[16583] = 10000, -- Demonic Figurine
	[17034] = 200, -- Maple Seed
	[17035] = 400, -- Stranglethorn Seed
	[18256] = 6000, -- Imbued Vial
	[18567] = 150000, -- Elemental Flux
	[247786] = 10, -- Mote of Magic
	[272941] = 200000, -- Thick Logs
}

-- What one craft makes on average: some explosives make 2 to 4.
local function Yield(recipe)
	if recipe.most then return (recipe.count + recipe.most) / 2 end
	return recipe.count
end

local Cost

-- The cheapest way to one of an item: the auction house, a merchant, or making it with a
-- recipe this character knows (a bolt from cloth, a bar from ore). "buys" is what ends up
-- bought, per one item; "makes" is what the character crafts on the way, per one item.
local function Cheapest(makers, id, depth, busy)
	local best
	local auction, vendor = ML.AuctionPrice(id), ML.VendorPrice(id)
	-- a vendor sells it but this account has not seen one: the list price stands in,
	-- unless the auction house is cheaper than any discount could make the vendor
	local listed = not vendor and VENDOR_LIST[id] or nil
	if auction and not (listed and auction >= listed * 0.9) then
		best = { unit = auction, crafts = 0, seconds = 0, buys = { [id] = { n = 1, unit = auction, from = "AH" } } }
	end
	if vendor and (not best or vendor < best.unit) then
		best = { unit = vendor, crafts = 0, seconds = 0, buys = { [id] = { n = 1, unit = vendor, from = "vendor" } } }
	end
	if listed and not best then
		best = { unit = listed, crafts = 0, seconds = 0, buys = { [id] = { n = 1, unit = listed, from = "vendor", guess = true } } }
	end
	if depth > 0 and makers[id] and not busy[id] then
		busy[id] = true
		for _, recipe in ipairs(makers[id]) do
			local c = Cost(makers, recipe, depth - 1, busy)
			local made = Yield(recipe)
			if c and (not best or c.total / made < best.unit - 0.001) then
				local buys, makes = {}, { [id] = 1 }
				for k, b in pairs(c.buys) do buys[k] = { n = b.n / made, unit = b.unit, from = b.from, guess = b.guess } end
				for k, n in pairs(c.makes) do makes[k] = (makes[k] or 0) + n / made end
				best = {
					unit = c.total / made,
					crafts = (c.crafts + 1) / made,
					seconds = (c.seconds + recipe.cast) / made,
					buys = buys,
					makes = makes,
				}
			end
		end
		busy[id] = nil
	end
	return best
end

Cost = function(makers, recipe, depth, busy)
	local total, crafts, seconds, buys, makes = 0, 0, 0, {}, {}
	for _, reagent in ipairs(recipe.reagents) do
		local id, n = reagent[1], reagent[2]
		local c = Cheapest(makers, id, depth, busy)
		if not c then return nil end
		total = total + c.unit * n
		crafts = crafts + c.crafts * n
		seconds = seconds + c.seconds * n
		for k, b in pairs(c.buys) do
			if buys[k] then buys[k].n = buys[k].n + b.n * n
			else buys[k] = { n = b.n * n, unit = b.unit, from = b.from, guess = b.guess } end
		end
		for k, m in pairs(c.makes or {}) do makes[k] = (makes[k] or 0) + m * n end
	end
	return { total = total, crafts = crafts, seconds = seconds, buys = buys, makes = makes }
end

-- One recipe of one character, priced. nil when it does not pay or cannot be priced.
-- market: who takes the result. A vendor pays his fixed price at once. "ah" is the auction
-- house: the lowest price one is listed for now, less the house's cut. That is a listing,
-- not a sale: it is what a craft would bring if it sold at that price.
-- A transmute is on a cooldown, so an hour of casting it means nothing and the vendor's
-- list stays without it. In the auction house's list it stands with what one of it leaves
-- and how often it can be done (0.12.0: the user asked for it before buying the recipes).
-- "de" (0.21.0) disenchants the result and sells what comes out on the auction house, less
-- its cut. Something that binds when picked up can only be disenchanted by the one who made
-- it, so that character needs Enchanting; anything else can be sent to whoever has it.
local function Price(who, prof, id, recipe, makers, market, enchanters)
	local transmute = recipe.name:find("^Transmute") and true or false
	if transmute and market ~= "ah" then return nil end
	local pays, listed, de
	if market == "ah" then
		listed = ML.AuctionPrice(recipe.item)
		pays = listed and math.floor(listed * (1 - CUT))
		if pays and pays < 1 then pays = nil end
	elseif market == "de" then
		local d = ML.Disenchant(recipe.item)
		if not d then return nil end
		local by
		for _, c in ipairs(enchanters or {}) do
			if c.who == who then by = who end
		end
		if not by and not d.bop and enchanters and enchanters[1] then by = enchanters[1].who end
		if not by then return nil end
		listed = d.value
		pays = math.floor(d.value * (1 - CUT))
		if pays < 1 then return nil end
		de = { by = by, bop = d.bop }
	else
		pays = ML.SellPrice(recipe.item)
	end
	if not pays then return nil end
	local c = Cost(makers, recipe, 2, {})
	if not c then return nil end
	local income = pays * Yield(recipe)
	local profit = income - c.total
	if profit < 1 then return nil end
	local e = {
		who = who, prof = prof, id = id, name = recipe.name, icon = recipe.icon, item = recipe.item,
		market = (market == "ah" or market == "de") and market or "vendor", listed = listed, de = de,
		transmute = transmute or nil, wait = recipe.wait, tools = recipe.tools,
		count = recipe.count, most = recipe.most, mean = Yield(recipe), varies = recipe.varies, learned = recipe.learned,
		sell = pays, income = income, cost = c.total, profit = profit,
		crafts = c.crafts + 1, seconds = c.seconds + recipe.cast, buys = {},
	}
	e.perMin = profit / e.seconds * 60
	e.perHour = e.perMin * 60 -- an hour of nothing but casting: buying and walking are not in it
	e.perCraft = profit / e.crafts -- per cast, the casts of what it makes first included; "per craft" on screen is e.profit (0.22.1)
	local room = 1
	for item, b in pairs(c.buys) do
		local buy = { id = item, n = b.n, unit = b.unit, from = b.from, guess = b.guess }
		if b.from == "AH" then
			-- the highest whole price that still leaves something: at unit + profit / n it is all gone
			buy.ceiling = math.ceil(b.unit + profit / b.n) - 1
			room = math.min(room, (buy.ceiling - b.unit) / b.unit)
		end
		e.buys[#e.buys + 1] = buy
	end
	table.sort(e.buys, function(a, b)
		if (a.from == "AH") ~= (b.from == "AH") then return a.from == "AH" end
		return a.unit * a.n > b.unit * b.n
	end)
	-- what the character makes on the way, largest amount first
	e.makes = {}
	for item, amount in pairs(c.makes) do e.makes[#e.makes + 1] = { id = item, n = amount } end
	table.sort(e.makes, function(a, b) return a.n > b.n end)
	e.room = room
	e.thin = room < THIN
	return e
end

-- Recipes whose plan only one faction can get: it comes from that side's quest or vendor
-- and does not drop. The client lists them to everyone, so an Alliance smith saw Barbaric
-- Iron Helm (a Horde quest's plan) as money to be made. Not learned and the other side's:
-- not offered. From QuestieDB's sources per plan item; remake with _tools\factionplans.js.
local FACTION_PLAN = {
	[1301534] = "Alliance", -- Blacksmithing: Azure Skyforged Helm (vendor Archmage Alvareaux)
	[1301535] = "Alliance", -- Blacksmithing: Azure Skyforged Pauldrons (vendor Archmage Alvareaux)
	[11643] = "Alliance", -- Blacksmithing: Golden Scale Gauntlets (quest The Origins of Smithing)
	[439120] = "Alliance", -- Blacksmithing: Golden Scale Gauntlets (quest The Origins of Smithing)
	[8367] = "Alliance", -- Blacksmithing: Ironforge Breastplate (quest Gearing Redridge)
	[1252357] = "Alliance", -- Blacksmithing: Mithril Warhammer (vendor Martha Wellsworth)
	[9818] = "Horde", -- Blacksmithing: Barbaric Iron Boots (quest Trampled Under Foot)
	[9813] = "Horde", -- Blacksmithing: Barbaric Iron Breastplate (quest Barbaric Battlements)
	[9820] = "Horde", -- Blacksmithing: Barbaric Iron Gloves (quest Joys of Omosh)
	[9814] = "Horde", -- Blacksmithing: Barbaric Iron Helm (quest Horns of Frenzy)
	[9811] = "Horde", -- Blacksmithing: Barbaric Iron Shoulders (quest On Iron Pauldrons)
	[1301526] = "Horde", -- Blacksmithing: Cloudy Skyforged Helm (vendor Sutara Plainstalker)
	[1301527] = "Horde", -- Blacksmithing: Cloudy Skyforged Pauldrons (vendor Sutara Plainstalker)
	[2795] = "Alliance", -- Cooking: Beer Basted Boar Ribs (vendor Kendor Kabonka, quest Beer Basted Boar Ribs)
	[3371] = "Alliance", -- Cooking: Blood Sausage (vendor Kendor Kabonka, quest Thelsamar Blood Sausages)
	[6501] = "Alliance", -- Cooking: Clam Chowder (vendor Kriggon Talsone, vendor Heldan Galesong)
	[3373] = "Alliance", -- Cooking: Crocolisk Gumbo (vendor Kendor Kabonka, quest Apprentice's Duties)
	[3370] = "Alliance", -- Cooking: Crocolisk Steak (vendor Kendor Kabonka, quest Crocolisk Hunting)
	[6415] = "Alliance", -- Cooking: Fillet of Frenzy (vendor Laird)
	[3377] = "Alliance", -- Cooking: Gooey Spider Cake (vendor Kendor Kabonka, quest Dusky Crab Cakes)
	[2542] = "Alliance", -- Cooking: Goretusk Liver Pie (vendor Kendor Kabonka, quest Goretusk Liver Pie)
	[6412] = "Alliance", -- Cooking: Kaldorei Spider Kabob (quest Recipe of the Kaldorei)
	[7754] = "Alliance", -- Cooking: Loch Frenzy Delight (vendor Khara Deepwater)
	[3372] = "Alliance", -- Cooking: Murloc Fin Soup (vendor Kendor Kabonka, quest Selling Fish)
	[1295834] = "Alliance", -- Cooking: Plain Ol' Paletusk (vendor Martha Wellsworth)
	[2547] = "Alliance", -- Cooking: Redridge Goulash (vendor Kendor Kabonka, quest Redridge Goulash)
	[2549] = "Alliance", -- Cooking: Seasoned Wolf Kabob (vendor Kendor Kabonka, quest Seasoned Wolf Kabobs)
	[3399] = "Alliance", -- Cooking: Tasty Lion Steak (quest Costly Menace)
	[2543] = "Alliance", -- Cooking: Westfall Stew (vendor Kendor Kabonka, quest Westfall Stew)
	[15935] = "Horde", -- Cooking: Crispy Bat Wing (vendor Abigail Shiel)
	[6418] = "Horde", -- Cooking: Crispy Lizard Tail (vendor Tari'qa)
	[6417] = "Horde", -- Cooking: Dig Rat Stew (quest Dig Rat Stew)
	[24418] = "Horde", -- Cooking: Heavy Crocolisk Stew (vendor Ogg'marr)
	[6414] = "Horde", -- Cooking: Roasted Kodo Meat (vendor Wunna Darkmane)
	[6413] = "Horde", -- Cooking: Scorpid Surprise (vendor Grimtak, vendor Naluk)
	[23067] = "Alliance", -- Engineering: Blue Firework (vendor Darian Singh, vendor Gearcutter Cogspinner)
	[19790] = "Alliance", -- Engineering: Thorium Grenade (vendor Gearcutter Cogspinner)
	[19791] = "Alliance", -- Engineering: Thorium Widget (vendor Gearcutter Cogspinner)
	[23066] = "Horde", -- Engineering: Red Firework (vendor Sovik)
	[1301536] = "Alliance", -- Leatherworking: Azure Gustwoven Hood (vendor Archmage Alvareaux)
	[1301537] = "Alliance", -- Leatherworking: Azure Gustwoven Spaulders (vendor Archmage Alvareaux)
	[1301538] = "Alliance", -- Leatherworking: Azure Windraveled Cover (vendor Archmage Alvareaux)
	[1301539] = "Alliance", -- Leatherworking: Azure Windraveled Drapes (vendor Archmage Alvareaux)
	[9070] = "Alliance", -- Leatherworking: Black Whelp Cloak (vendor Clyde Ranthal)
	[1255146] = "Alliance", -- Leatherworking: Black Whelp Slippers (vendor Granny Finespindle)
	[24940] = "Alliance", -- Leatherworking: Black Whelp Tunic (vendor Amy Davenport)
	[1255145] = "Alliance", -- Leatherworking: Dark Leather Boots (vendor Granny Finespindle)
	[9146] = "Alliance", -- Leatherworking: Herbalist's Gloves (vendor Harlown Darkweave)
	[1255075] = "Alliance", -- Leatherworking: Mender's Leather Belt (vendor Granny Finespindle)
	[1255143] = "Alliance", -- Leatherworking: Moonglow Boots (vendor Granny Finespindle)
	[8322] = "Alliance", -- Leatherworking: Moonglow Vest (quest Moonglow Vest)
	[1255144] = "Alliance", -- Leatherworking: Murloc Scale Shoes (vendor Granny Finespindle)
	[1255081] = "Alliance", -- Leatherworking: Prowler's Leather Belt (vendor Granny Finespindle)
	[4097] = "Alliance", -- Leatherworking: Raptor Hide Belt (vendor Androd Fadran)
	[9072] = "Alliance", -- Leatherworking: Red Whelp Gloves (vendor Wenna Silkbeard)
	[1255077] = "Alliance", -- Leatherworking: Skirmisher's Leather Belt (vendor Granny Finespindle)
	[1255080] = "Alliance", -- Leatherworking: Skulker's Leather Belt (vendor Granny Finespindle)
	[1255076] = "Alliance", -- Leatherworking: Skycaller's Leather Belt (vendor Granny Finespindle)
	[1255079] = "Alliance", -- Leatherworking: Stalker's Leather Belt (vendor Granny Finespindle)
	[1255078] = "Alliance", -- Leatherworking: Warden's Leather Belt (vendor Granny Finespindle)
	[1301528] = "Horde", -- Leatherworking: Cloudy Gustwoven Hood (vendor Sutara Plainstalker)
	[1301529] = "Horde", -- Leatherworking: Cloudy Gustwoven Spaulders (vendor Sutara Plainstalker)
	[1301530] = "Horde", -- Leatherworking: Cloudy Windraveled Cover (vendor Sutara Plainstalker)
	[1301531] = "Horde", -- Leatherworking: Cloudy Windraveled Drapes (vendor Sutara Plainstalker)
	[1254965] = "Horde", -- Leatherworking: Forceful Rugged Armor Kit (vendor Jangdor Swiftstrider)
	[5244] = "Horde", -- Leatherworking: Kodo Hide Bag (quest Kodo Hide Bag)
	[4096] = "Horde", -- Leatherworking: Raptor Hide Harness (vendor Tunkk)
	[1301540] = "Alliance", -- Tailoring: Azure Stormsewn Cowl (vendor Archmage Alvareaux)
	[1301541] = "Alliance", -- Tailoring: Azure Stormsewn Epaulets (vendor Archmage Alvareaux)
	[3869] = "Alliance", -- Tailoring: Bright Yellow Shirt (vendor Danielle Zipstitch)
	[1301532] = "Horde", -- Tailoring: Cloudy Stormsewn Cowl (vendor Sutara Plainstalker)
	[1301533] = "Horde", -- Tailoring: Cloudy Stormsewn Epaulets (vendor Sutara Plainstalker)
}

local cache = {} -- per market ("vendor", "ah", "de"): the list of what pays
local book = {} -- per character: its recipes by id, and which known recipes make an item
-- Every recipe that pays, of every character this account has shown the addon: at a
-- vendor, with market "ah" on the auction house, or with "de" disenchanted.
function ML.Entries(market)
	market = (market == "ah" or market == "de") and market or "vendor"
	if cache[market] then return cache[market] end
	local list, byRecipe = {}, {}
	local enchanters = market == "de" and ML.Enchanters() or nil
	book = {}
	for who, char in pairs(DB.chars) do
		local makers = {}
		book[who] = { makers = makers, recipes = {} }
		-- a character read before 0.6.2 has no side yet: take this one's, the account's usual
		local side = char.side or Call(UnitFactionGroup, "player")
		for _, prof in pairs(char.profs) do
			for _, recipe in pairs(prof.recipes) do
				if recipe.learned and recipe.item then
					makers[recipe.item] = makers[recipe.item] or {}
					table.insert(makers[recipe.item], recipe)
				end
			end
		end
		for name, prof in pairs(char.profs) do
			for id, recipe in pairs(prof.recipes) do
				book[who].recipes[id] = recipe
				local only = not recipe.learned and FACTION_PLAN[id]
				-- an enchant makes nothing to sell: it is in the book for the levelling route only
				local e = recipe.item and not (only and side and only ~= side) and Price(who, name, id, recipe, makers, market, enchanters)
				if e then
					list[#list + 1] = e
					byRecipe[who .. ":" .. id] = e
				end
			end
		end
	end
	cache[market] = list
	if market == "vendor" then ML.byRecipe = byRecipe end
	return list
end

-- How this account's own auctions of an item have gone, from what was noted of them: how
-- many went up, how many of those sold and how many came back. nil when none went up.
function ML.SoldOf(id)
	local up, sold, back = 0, 0, 0
	for _, p in ipairs(DB.posts) do
		if p.id == id then
			up, sold = up + (p.n or 0), sold + (p.sold or 0)
			if p.expired or p.cancelled then back = back + (p.left or 0) end
		end
	end
	if up == 0 then return nil end
	return { up = up, sold = sold, back = back }
end

-- What one craft of a recipe of a character costs, whether or not it pays: the same sum
-- as the list's (cheapest of auction house and vendor, or made with a recipe the character
-- knows). total, buys per item ({ n, unit, from, guess }) and makes; nil when a reagent
-- has no price. For the levelling route.
function ML.CostOf(who, id)
	ML.Entries()
	local b = book[who]
	local recipe = b and b.recipes[id]
	if not recipe then return nil end
	return Cost(b.makers, recipe, 2, {})
end

-- Takes an amount of an item for a craft: first from what is carried, then the way the
-- sums found cheapest, bought or made with a known recipe, whose own reagents are taken
-- the same way. Writes into out what was used from the bags (have), what is left to buy
-- (buy) and what is left to make (make). False when something has no price.
local function Take(makers, item, amount, depth, stock, out, busy)
	if stock then
		if stock[item] == nil then stock[item] = ML.Carried(item) end
		local from = math.min(stock[item], amount)
		if from > 0 then
			stock[item] = stock[item] - from
			out.have[item] = (out.have[item] or 0) + from
			amount = amount - from
		end
	end
	if amount <= 0.0001 then return true end
	local c = Cheapest(makers, item, depth, busy)
	if not c then return false end
	if c.makes and c.makes[item] then
		-- made: with the recipe that makes it cheapest, as the sums chose
		local best, bestUnit
		busy[item] = true
		for _, recipe in ipairs(makers[item] or {}) do
			local cc = Cost(makers, recipe, depth - 1, busy)
			if cc then
				local unit = cc.total / Yield(recipe)
				if not bestUnit or unit < bestUnit then best, bestUnit = recipe, unit end
			end
		end
		if best then
			out.make[item] = (out.make[item] or 0) + amount
			local crafts = amount / Yield(best)
			for _, g in ipairs(best.reagents) do
				if not Take(makers, g[1], g[2] * crafts, depth - 1, stock, out, busy) then
					busy[item] = nil
					return false
				end
			end
			busy[item] = nil
			return true
		end
		busy[item] = nil
	end
	local b = c.buys and c.buys[item]
	local line = out.buy[item]
	if not line then
		line = { n = 0, unit = c.unit, from = b and b.from or "AH", guess = b and b.guess }
		out.buy[item] = line
	end
	line.n = line.n + amount
	return true
end

-- What n crafts of a recipe still take once what the character carries is used first:
-- the materials themselves, and what was already made of them (Fire Oil in the bags for an
-- elixir that takes Fire Oil). The user asked for it (2026-11-25): the lists told him to buy
-- for things he had standing in his bags. Returns buy[item] = { n, unit, from, guess },
-- make[item] = n and have[item] = n; nil when a reagent has no price. stock: a table to
-- share between calls, so that two recipes do not both use the same bag; only this
-- character's bags can be seen, another character's count as empty.
function ML.Needs(who, id, n, stock)
	ML.Entries()
	local b = book[who]
	local recipe = b and b.recipes[id]
	if not recipe then return nil end
	if who ~= me then stock = nil elseif not stock then stock = {} end
	local out = { buy = {}, make = {}, have = {} }
	for _, g in ipairs(recipe.reagents) do
		if not Take(b.makers, g[1], g[2] * n, 2, stock, out, {}) then return nil end
	end
	return out
end

-- The priced entry of one of this character's recipes, or nil.
function ML.Entry(id)
	ML.Entries()
	return me and ML.byRecipe[me .. ":" .. id] or nil
end

function ML.Me() return me end
-- Every character the addon knows, this one first.
function ML.Names()
	local names = {}
	for name in pairs(DB.chars) do
		if name ~= me then names[#names + 1] = name end
	end
	table.sort(names)
	if me then table.insert(names, 1, me) end
	return names
end

-- Something the sums rest on changed: forget them and let the views redraw.
local redraw
function ML.Changed()
	cache = {}
	if ML.Level then ML.Level.Forget() end
	if redraw then return end
	redraw = true
	C_Timer.After(0.2, function()
		redraw = false
		if ML.Window and ML.Window.Refresh then ML.Window.Refresh() end
		if ML.Pane and ML.Pane.Refresh then ML.Pane.Refresh() end
	end)
end

-- "1g 73s 96c" with the letters in the colour of the coin.
function ML.Money(copper)
	copper = math.floor(copper + 0.5)
	local sign = ""
	if copper < 0 then sign, copper = "-", -copper end
	local g, s, c = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
	local text = sign
	if g > 0 then text = text .. g .. "|cffffd100g|r " end
	if g > 0 or s > 0 then text = text .. s .. "|cffc7c7cfs|r " end
	return text .. c .. "|cffeda55fc|r"
end

-- The same, but only the two largest coins: "2g 4s". For a tight line.
function ML.MoneyShort(copper)
	copper = math.floor(copper + 0.5)
	local g, s, c = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
	if g > 0 then return g .. "|cffffd100g|r " .. s .. "|cffc7c7cfs|r" end
	if s > 0 then return s .. "|cffc7c7cfs|r " .. c .. "|cffeda55fc|r" end
	return c .. "|cffeda55fc|r"
end

---------------------------------------------------------------------------
-- The round: what really went out and came in
---------------------------------------------------------------------------
-- Money is only counted while the auction house or a merchant is open, so mail, trades,
-- quests and loot stay out of it. A "repair all" is skipped. What it cannot tell apart:
-- anything else bought at a merchant or the auction house counts as spent.
local money, atVendor, atAuction, repairedAt

function ML.Round()
	local r = DB.round
	if type(r.since) ~= "number" then r.since, r.ah, r.bought, r.sold = time(), 0, 0, 0 end
	return r
end

function ML.NewRound()
	DB.round = { since = time(), ah = 0, bought = 0, sold = 0 }
	Log("round: new")
	if ML.Window then ML.Window.Refresh() end
end

local function Purse()
	local ok, copper = pcall(GetMoney)
	if ok and type(copper) == "number" then return copper end
	return nil
end

-- Receipts. The client says which item and how many when a purchase is confirmed; the
-- money that leaves right after is what it cost. From that: a line in the chat saying
-- whether it stayed under the ceiling, and a running "paid for what I carry" per item.
local pending -- { id, n, at }: a confirmed purchase whose money has not moved yet

-- What this character paid for what it still carries of an item: per unit, and for how
-- many units that is known. What left the bags since is taken to have gone at the average.
function ML.PaidEach(id)
	local mine = me and DB.basis[me]
	local b = mine and mine[id]
	if not b then return nil end
	if time() - (b.at or 0) > 10 then -- right after a purchase the bags are not there yet
		local have = ML.Carried(id)
		if have <= 0 then
			mine[id] = nil
			return nil
		end
		if have < b.n then b.cost, b.n = b.cost * have / b.n, have end
	end
	if b.n <= 0 then return nil end
	return b.cost / b.n, b.n
end

local function Receipt(id, n, paid)
	-- the ceiling to hold it against: of the recipe on show when that uses the item, else the
	-- most forgiving one among this character's recipes that pay
	local ceiling, recipe
	for _, e in ipairs(ML.Entries()) do
		if e.who == me and e.learned then
			for _, b in ipairs(e.buys) do
				if b.id == id and b.ceiling and (not ceiling or b.ceiling > ceiling) then ceiling, recipe = b.ceiling, e.name end
			end
		end
	end
	local shown = ML.Window and ML.Window.Shown()
	if shown then
		for _, b in ipairs(shown.buys) do
			if b.id == id and b.ceiling then ceiling, recipe = b.ceiling, shown.name end
		end
	end

	local each = paid / n
	local log = DB.bought
	log[#log + 1] = { at = time(), who = me, id = id, n = n, paid = paid, ceiling = ceiling, recipe = recipe }
	while #log > 30 do table.remove(log, 1) end

	DB.basis[me] = DB.basis[me] or {}
	local b = DB.basis[me][id] or { n = 0, cost = 0 }
	b.n, b.cost, b.at = b.n + n, b.cost + paid, time()
	DB.basis[me][id] = b

	local text = ("bought %d %s for %s, %s each."):format(n, ML.ItemName(id), ML.Money(paid), ML.Money(each))
	if ceiling then
		if each <= ceiling then
			text = text .. (" Under the ceiling of %s for %s."):format(ML.Money(ceiling), recipe)
		else
			text = text .. (" |cffff5c4dOver the ceiling of %s for %s: about %s too much.|r"):format(ML.Money(ceiling), recipe, ML.Money((each - ceiling) * n))
		end
	end
	Print(text)
end

-- The last purchases, newest first.
function ML.Bought() return DB.bought end

local function MoneyMoved()
	local now = Purse()
	if not now then return end
	local delta = now - (money or now)
	money = now
	if delta == 0 or not (atVendor or atAuction) then return end
	local r = ML.Round()
	if atVendor then
		if delta < 0 and repairedAt and GetTime() - repairedAt < 2 then
			repairedAt = nil
			return
		end
		if delta > 0 then r.sold = r.sold + delta else r.bought = r.bought - delta end
	else
		r.ah = r.ah - delta -- a refund there (a cancelled bid) takes it off again
		if pending and delta < 0 and GetTime() - pending.at < 30 then
			local bought = pending
			pending = nil
			local ok, err = pcall(Receipt, bought.id, bought.n, -delta)
			if not ok then Log("receipt: " .. tostring(err)) end
		end
	end
	if ML.Window then ML.Window.Refresh() end -- the sums themselves have not changed
end

-- How many of an item this character carries.
function ML.Carried(id)
	local n = Call((C_Item and C_Item.GetItemCount) or GetItemCount, id)
	return type(n) == "number" and n or 0
end

-- What this character can make of one of its recipes from what it carries right now,
-- whether or not the recipe pays when the reagents are bought: how many crafts, how long
-- they take and what a vendor pays for the result. A reagent that is short is
-- made from a recipe the character knows when its own reagents are there. nil when there
-- is not enough for one craft.
function ML.FromBags(id)
	ML.Entries()
	local mine = me and book[me]
	local recipe = mine and mine.recipes[id]
	if not (recipe and recipe.learned and recipe.item) then return nil end
	local makers = mine.makers

	-- takes an amount out of a working stock, crafting what is short; false when it cannot
	local function take(w, item, amount, depth)
		if w.stock[item] == nil then w.stock[item] = ML.Carried(item) end
		local have = w.stock[item]
		local from = math.min(have, amount)
		if from > 0 then
			w.stock[item] = have - from
			w.used[item] = (w.used[item] or 0) + from
		end
		local short = amount - from
		if short <= 0 then return true end
		local maker = depth > 0 and makers[item] and makers[item][1]
		if not maker then return false end
		local crafts = math.ceil(short / maker.count) -- the lowest a craft makes, to be sure
		for _, g in ipairs(maker.reagents) do
			if not take(w, g[1], g[2] * crafts, depth - 1) then return false end
		end
		w.stock[item] = w.stock[item] + crafts * maker.count - short
		w.seconds = w.seconds + crafts * maker.cast
		return true
	end

	local done = { stock = {}, used = {}, seconds = 0 }
	local crafts = 0
	for _ = 1, 500 do
		local w = { stock = {}, used = {}, seconds = done.seconds + recipe.cast }
		for k, v in pairs(done.stock) do w.stock[k] = v end
		for k, v in pairs(done.used) do w.used[k] = v end
		local enough = true
		for _, g in ipairs(recipe.reagents) do
			if not take(w, g[1], g[2], 2) then
				enough = false
				break
			end
		end
		if not enough then break end
		done, crafts = w, crafts + 1
	end
	if crafts == 0 then return nil end

	-- what was paid for what goes in: the receipts' average where known, the vendor's
	-- price for vendor goods, and "sure" is false when part of it has no known price
	local paid, sure = 0, true
	for item, amount in pairs(done.used) do
		local each, known = ML.PaidEach(item)
		local covered = each and math.min(amount, known) or 0
		paid = paid + covered * (each or 0)
		if amount > covered then
			local vendor = ML.VendorPrice(item) or VENDOR_LIST[item]
			if vendor then paid = paid + (amount - covered) * vendor else sure = false end
		end
	end

	local pays = ML.SellPrice(recipe.item)
	return {
		crafts = crafts, seconds = done.seconds,
		pays = pays and crafts * Yield(recipe) * pays or nil,
		paid = paid, sure = sure,
	}
end

-- What this character carries of the things its paying recipes make, at the vendor's price.
function ML.Stock()
	if not me then return 0 end
	local count = (C_Item and C_Item.GetItemCount) or GetItemCount
	local total, seen = 0, {}
	for _, e in ipairs(ML.Entries()) do
		if e.who == me and e.learned and not seen[e.item] then
			seen[e.item] = true
			local n = Call(count, e.item)
			if type(n) == "number" and n > 0 then total = total + n * e.sell end
		end
	end
	return total
end

---------------------------------------------------------------------------
-- The auction house's own price ladder
---------------------------------------------------------------------------
-- Auctionator's scan keeps one number per item, the lowest buyout. Fifty of something
-- cost more than fifty times that. With the auction house open the client can be asked
-- for an item's listings, cheapest first; that is read here, one item at a time and only
-- for what the list is showing. It only looks: nothing is bought.
local LADDER_AGE = 120 -- seconds a ladder counts as current
local ladders, failed, wanted, waiting = {}, {}, {}, nil
local deaf = {} -- per item how often a request went unanswered in a row: not a stackable item
local Pump

-- { at, rows = { { unit price, amount }, ... } } cheapest first, or nil when not known.
-- "age" is how old it may be, in seconds; without it, current enough to buy on.
function ML.Ladder(id, age)
	local l = ladders[id]
	if l and GetTime() - l.at < (age or LADDER_AGE) then return l end
	return nil
end

-- Asks for the ladders of these items, unless they are current or already asked for.
function ML.WantLadder(ids, age)
	-- after a /reload with the auction house open no event says so
	if not atAuction and _G.AuctionHouseFrame and _G.AuctionHouseFrame:IsShown() then atAuction = true end
	if not (atAuction and DB.live) then return end
	for _, id in ipairs(ids) do
		local skip = ML.Ladder(id, age) or (waiting and waiting.id == id) or (failed[id] and GetTime() - failed[id] < LADDER_AGE)
		for _, queued in ipairs(wanted) do skip = skip or queued == id end
		if not skip then wanted[#wanted + 1] = id end
	end
	Pump()
end

function ML.LadderStop()
	wanted, waiting = {}, nil
end

Pump = function()
	if waiting or #wanted == 0 or not atAuction then return end
	local AH = C_AuctionHouse
	if not (AH and AH.SendSearchQuery and AH.MakeItemKey) then
		wanted = {}
		return
	end
	-- the client takes one request at a time; AUCTION_HOUSE_THROTTLED_SYSTEM_READY calls again
	if AH.IsThrottledMessageSystemReady and not Call(AH.IsThrottledMessageSystemReady) then return end
	local id = table.remove(wanted, 1)
	local key = Call(AH.MakeItemKey, id)
	if not key then return Pump() end
	waiting = { id = id }
	local ok, err = pcall(AH.SendSearchQuery, key, { sortOrder = 0, reverseSort = false }, false)
	if not ok then
		Log("ladder: " .. tostring(err))
		failed[id], waiting = GetTime(), nil
		return
	end
	-- no answer (not a stackable item, or the request was dropped): leave it for a while
	C_Timer.After(6, function()
		if waiting and waiting.id == id then
			failed[id], waiting = GetTime(), nil
			deaf[id] = (deaf[id] or 0) + 1
			Pump()
		end
	end)
end

---------------------------------------------------------------------------
-- The watch: what leaves an item's ladder between two readings
---------------------------------------------------------------------------
-- Nobody records sales, and a number listed is stock. The user asked (2026-11-26) whether,
-- while he stands crafting with the auction house open, a few items could be read every
-- so many minutes to see how much sells; and to have it kept, to learn what it shows.
-- So: the ladders of the watched items are read again every WATCH_EVERY seconds and the
-- difference with the reading before is written down. A stackable item is always bought
-- cheapest first, so what is missing from the cheap end of the reading before, up to the
-- first row that still stands, went from the front: bought, or taken down by the cheapest
-- seller. What is missing above a row that still stands was taken down or ran out. What
-- was put up and bought again between two readings is never seen. It only looks and only notes; nothing is
-- shown in the list. Watched are the items in DB.watch and what the user himself put up
-- in the last fourteen days.
-- every 90 seconds since 0.16.3 (it was 180): the user asked for more often, to catch more of
-- what is put up and bought between two readings of a fast item. 16 items is one request
-- per six seconds; whether the client keeps up shows in the gaps of the trail.
local WATCH_EVERY, WATCH_GAP, WATCH_MOST, WATCH_TRAIL = 90, 900, 16, 90
local WATCH_OWN, WATCH_FLOOR = 12, 50 -- the list he fills holds twelve, so four of his own auctions fit; "best" wants 50 listed
local seenAt, watching = {}, nil -- seenAt[zone:id] = { at, rows }: the reading before

-- Which auction house a reading is of. Two readings of 2026-11-26, 23 minutes apart, one
-- in Darnassus and one in Gadgetzan, had nothing in common (Arcanite Bar 415 listed from
-- 32g, then 55 from 33g): Gadgetzan's auction house is another market. So every zone
-- keeps its own book, DB.flow[zone][item]; whether the cities share one is not known,
-- and two books of one market are only thinner, never wrong.
-- The cities of one side share one auction house: on 2026-11-27 Blood Sausage stood in
-- Darnassus at 18:20 as 41x508 42x48 45x43 46x5 47x18 and in Stormwind at 20:20 as 40x81
-- 41x360 42x5 45x40 46x5, and Linen Bandage kept its row of 29 at 19c: one market two
-- hours on, not two. So the capitals write into one book, "City", and a trail entry keeps
-- which city it was read in (z). The names are the English client's; another language's
-- client keeps a book per city, which is thinner but not wrong.
local CITY = { ["Stormwind City"] = true, Ironforge = true, Darnassus = true, Orgrimmar = true, ["Thunder Bluff"] = true, Undercity = true }
local function Market()
	local zone = Call(GetRealZoneText) or Call(GetZoneText)
	if type(zone) ~= "string" or zone == "" then return "?" end
	if CITY[zone] then return "City", zone end
	return zone
end

-- all: also the items the auction house does not answer for (for the list to say so)
local function WatchList(all)
	local ids, has = {}, {}
	local function add(id)
		if type(id) == "number" and not has[id] and #ids < WATCH_MOST and (all or (deaf[id] or 0) < 3) then
			has[id] = true
			ids[#ids + 1] = id
		end
	end
	for _, id in ipairs(DB.watch) do add(id) end
	local posts, now = DB.posts, time()
	for i = #posts, 1, -1 do
		local p = posts[i]
		if now - (p.at or 0) > 14 * 86400 then break end
		if not DB.unwatched[p.id] then add(p.id) end
	end
	return ids, has
end
ML.WatchList = WatchList
ML.Deaf = deaf

-- The books 0.16.0 kept per city become the one book of the cities, once, at login.
local function MergeBooks()
	for name in pairs(CITY) do
		local book = DB.flow[name]
		if type(book) == "table" then
			local city = DB.flow.City or {}
			DB.flow.City = city
			for id, f in pairs(book) do
				for _, t in ipairs(f.trail or {}) do t.z = t.z or name end
				local into = city[id]
				if not into then
					city[id] = f
				else
					into.n, into.secs = (into.n or 0) + (f.n or 0), (into.secs or 0) + (f.secs or 0)
					into.front, into.money = (into.front or 0) + (f.front or 0), (into.money or 0) + (f.money or 0)
					into.pulled, into.added = (into.pulled or 0) + (f.pulled or 0), (into.added or 0) + (f.added or 0)
					if (f.at or 0) > (into.at or 0) then into.at, into.low, into.total = f.at, f.low, f.total end
					for _, t in ipairs(f.trail or {}) do into.trail[#into.trail + 1] = t end
					table.sort(into.trail, function(a, b) return (a.at or 0) < (b.at or 0) end)
					while #into.trail > WATCH_TRAIL do table.remove(into.trail, 1) end
				end
			end
			DB.flow[name] = nil
			if DB.flowZone == name then DB.flowZone = "City" end
			if DB.watchZone == name then DB.watchZone = "City" end
			Log("watch: the readings of " .. name .. " went into the cities' one book")
		end
	end
end

local function Flow(id, rows)
	local _, has = WatchList()
	if not has[id] then return end
	local zone, city = Market()
	local key = zone .. ":" .. id
	local now, was = time(), seenAt[key]
	if was and now - was.at < 30 then return end -- the same answer twice
	if #rows == 0 then -- nothing listed or nothing answered: no reading to go by
		seenAt[key] = nil
		return
	end
	seenAt[key] = { at = now, rows = rows }
	local low, total, new = nil, 0, {}
	for _, r in ipairs(rows) do
		if not low or r[1] < low then low = r[1] end
		total = total + r[2]
		new[r[1]] = (new[r[1]] or 0) + r[2]
	end
	local book = DB.flow[zone]
	if not book then
		book = {}
		DB.flow[zone] = book
	end
	DB.flowZone = zone
	local f = book[id]
	if not f then
		f = { name = ML.ItemName(id), n = 0, secs = 0, front = 0, money = 0, pulled = 0, added = 0, trail = {} }
		book[id] = f
	end
	f.low, f.total, f.at = low, total, now
	local top = {}
	for i = 1, math.min(5, #rows) do top[i] = rows[i][1] .. "x" .. rows[i][2] end
	local entry = { at = now, low = low, total = total, top = table.concat(top, " "), z = city }
	local AH = C_AuctionHouse
	if AH and Call(AH.HasFullCommoditySearchResults, id) == false then entry.part = true end -- not the whole ladder
	if was and now - was.at <= WATCH_GAP then
		-- the reading before, cheapest first: a buyer eats it from the front, so what is
		-- missing counts as "front" up to the first row that still stands, whole or in part
		local old, prices = {}, {}
		for _, r in ipairs(was.rows) do
			if not old[r[1]] then prices[#prices + 1] = r[1] end
			old[r[1]] = (old[r[1]] or 0) + r[2]
		end
		table.sort(prices)
		local front, money, pulled, added, eating = 0, 0, 0, 0, true
		for _, price in ipairs(prices) do
			local left = new[price] or 0
			local gone = old[price] - left
			if gone > 0 then
				if eating then
					front, money = front + gone, money + gone * price
				else
					pulled = pulled + gone
				end
			end
			if left > 0 then eating = false end
		end
		for price, n in pairs(new) do
			local more = n - (old[price] or 0)
			if more > 0 then added = added + more end
		end
		local gap = now - was.at
		entry.gap, entry.front, entry.pulled, entry.added = gap, front, pulled, added
		f.n, f.secs = f.n + 1, f.secs + gap
		f.front, f.money, f.pulled, f.added = f.front + front, f.money + money, f.pulled + pulled, f.added + added
	end
	local trail = f.trail
	trail[#trail + 1] = entry
	while #trail > WATCH_TRAIL do table.remove(trail, 1) end
end

-- Runs while the auction house is open: asks again for what was read longest ago.
local function Watch()
	if not atAuction then
		watching = nil
		return
	end
	if DB.live and DB.watching then
		local ids = WatchList()
		if #ids > 0 then ML.WantLadder(ids, WATCH_EVERY) end
	end
	C_Timer.After(10, Watch)
end
local function WatchStart()
	if watching then return end
	watching = true
	C_Timer.After(2, Watch)
end

local function ReadLadder(id)
	local AH = C_AuctionHouse
	local n = AH and Call(AH.GetNumCommoditySearchResults, id)
	if type(n) ~= "number" then return end
	local rows = {}
	for i = 1, n do
		local r = Call(AH.GetCommoditySearchResultInfo, id, i)
		if type(r) == "table" and type(r.unitPrice) == "number" and type(r.quantity) == "number" then
			if i == 1 and not DB.probe.ladder then DB.probe.ladder = Shape(r) end
			local own = type(r.numOwnerItems) == "number" and r.numOwnerItems or 0 -- one's own cannot be bought
			if r.quantity - own > 0 then rows[#rows + 1] = { r.unitPrice, r.quantity - own } end
		end
	end
	ladders[id] = { at = GetTime(), rows = rows }
	deaf[id] = nil
	local ok, err = pcall(Flow, id, rows)
	if not ok and not ML.flowLogged then
		ML.flowLogged = true
		Log("watch: " .. tostring(err))
	end
	if not ML.ladderLogged then
		ML.ladderLogged = true
		Log(("ladder: %s, %d price rows"):format(ML.ItemName(id), #rows))
	end
	if waiting and waiting.id == id then waiting = nil end
	Pump()
	if ML.Window then ML.Window.Refresh() end
end

---------------------------------------------------------------------------
-- Sales: what was put up, what sold and how fast
---------------------------------------------------------------------------
-- The list could say what a thing is listed for, not whether anyone buys it: nobody keeps
-- a record of sales. Three things the client does tell, and this only notes them down:
--   a post     C_AuctionHouse.PostCommodity or PostItem is called (by whichever window)
--   a buyer    the system line "A buyer has been found for your auction of X."
--   the money  the invoice of the mail the gold is taken from: how many, for how much
-- A post waits in DB.posts. The buyer line gives it the moment of its first sale, the
-- invoice the amount and the money, and that goes into DB.sold. A sale made while
-- offline has no buyer line: its moment is then when the mail was emptied, at the latest.
local POSTS, SOLD = 150, 150
local lastInvoice
local soldLine, expiredLine

-- A global string like "A buyer has been found for your auction of %s." as a pattern
-- that catches the name.
local function Catch(text)
	if type(text) ~= "string" or text == "" then return nil end
	local p = text:gsub("%%%d?%$?s", "\1"):gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0"):gsub("\1", "(.+)")
	return "^" .. p .. "$"
end

-- The oldest post of this character with that name that still has something up.
local function OpenPost(name)
	for _, p in ipairs(DB.posts) do
		if p.who == me and p.name == name and not p.expired and not p.cancelled and (p.left or 0) > 0 then return p end
	end
end

local function Posted(loc, duration, n, each)
	if type(n) ~= "number" or n < 1 then return end
	local id = C_Item and Call(C_Item.GetItemID, loc)
	if not DB.probe.post then DB.probe.post = ("%s, %s, %s, %s -> item %s"):format(type(loc), type(duration), type(n), type(each), type(id)) end
	if type(id) ~= "number" then
		Log("sale: a post without an item")
		return
	end
	local posts = DB.posts
	posts[#posts + 1] = {
		at = time(), who = me, id = id, name = ML.ItemName(id), n = n, left = n,
		each = type(each) == "number" and each or nil, duration = type(duration) == "number" and duration or nil,
	}
	while #posts > POSTS do table.remove(posts, 1) end
end

-- The auction the last post became, so that taking it down again can be told.
local function Created(auction)
	local p = DB.posts[#DB.posts]
	if p and p.who == me and not p.auction and time() - p.at < 15 then p.auction = auction end
end

local function Cancelled(auction)
	if auction == nil then return end
	for _, p in ipairs(DB.posts) do
		if p.auction == auction and not p.cancelled then p.cancelled = time() end
	end
end

local function SystemLine(text)
	if type(text) ~= "string" or (issecretvalue and issecretvalue(text)) then return end
	soldLine = soldLine or Catch(_G.ERR_AUCTION_SOLD_S) or false
	expiredLine = expiredLine or Catch(_G.ERR_AUCTION_EXPIRED_S) or false
	local name = soldLine and text:match(soldLine)
	if name then
		name = name:match("%[(.-)%]") or name -- a link, should the client send one
		DB.probe.buyerLines = (DB.probe.buyerLines or 0) + 1
		local p = OpenPost(name)
		if p then
			if not p.first then p.first, p.seen = time(), true end
			p.buyers = (p.buyers or 0) + 1
		end
		return
	end
	name = expiredLine and text:match(expiredLine)
	if name then
		name = name:match("%[(.-)%]") or name
		local p = OpenPost(name)
		if p then p.expired = time() end
	end
end

-- The gold of a mail is being taken: when that mail is the auction house's note of a
-- sale, write the sale down.
local function Invoice(index)
	if type(index) ~= "number" or type(GetInboxInvoiceInfo) ~= "function" then return end
	local ok, kind, name, _, bid, buyout, deposit, cut, _, _, _, count = pcall(GetInboxInvoiceInfo, index)
	if not ok or type(kind) ~= "string" then return end
	if not DB.probe.invoice then
		DB.probe.invoice = ("%s: %s, bid %s, buyout %s, deposit %s, cut %s, count %s"):format(kind, type(name), type(bid), type(buyout), type(deposit), type(cut), type(count))
	end
	if kind ~= "seller" or type(name) ~= "string" then return end
	-- On this client a stackable item's invoice carries the money in "bid" and the number
	-- sold in "buyout" (seen 2026-11-22: 11 Heavy Stone, bid 3905, buyout 11, cut 195), so
	-- 0.7.0 wrote the amount down as the price. The larger of the two is the money.
	bid = type(bid) == "number" and bid or 0
	buyout = type(buyout) == "number" and buyout or 0
	local gross = math.max(bid, buyout)
	cut = type(cut) == "number" and cut or 0
	deposit = type(deposit) == "number" and deposit or 0
	count = type(count) == "number" and count > 0 and count or 1
	-- one click can come in through two doors (the money, and "take all of it")
	local key = table.concat({ index, name, gross, cut, count }, ":")
	-- (not always in one frame: three sales were written down twice)
	if lastInvoice and lastInvoice.key == key and GetTime() - lastInvoice.at < 0.5 then return end
	lastInvoice = { key = key, at = GetTime() }

	local p = OpenPost(name)
	local waited, sure
	if p then
		p.left = math.max(0, p.left - count)
		p.sold = (p.sold or 0) + count
		p.first = p.first or time()
		waited, sure = p.first - p.at, p.seen and true or false
	end
	local sold = DB.sold
	sold[#sold + 1] = {
		at = time(), who = me, name = name, id = p and p.id, n = count, gross = gross, cut = cut, deposit = deposit,
		bid = bid, buyout = buyout,
		listed = p and p.each, waited = waited, sure = sure,
	}
	while #sold > SOLD do table.remove(sold, 1) end
	local net = gross - cut
	Print(("sold %d %s for %s%s."):format(count, name, ML.Money(net), count > 1 and (", " .. ML.Money(net / count) .. " each") or ""))
end

-- What 0.7.0 wrote down wrong, put right once: a sale whose money is its own amount gets
-- the price it was put up for, and a sale written twice loses its second line (the one
-- that found no post any more).
local function MendSales()
	if DB.salesMended then return end
	DB.salesMended = 1
	local sold, keep = DB.sold, {}
	for i, s in ipairs(sold) do
		local before = sold[i - 1]
		local twice = before and not s.id and before.name == s.name and before.n == s.n and before.cut == s.cut
			and before.deposit == s.deposit and math.abs((s.at or 0) - (before.at or 0)) <= 2
		if not twice then
			if s.gross == s.n and type(s.listed) == "number" then s.gross, s.mended = s.listed * s.n, true end
			keep[#keep + 1] = s
		end
	end
	DB.sold = keep
end

-- "40 min", "3 h", "2 days"
local function Span(seconds)
	if seconds < 90 then return "a minute" end
	if seconds < 5400 then return ("%d min"):format(math.floor(seconds / 60)) end
	if seconds < 129600 then return ("%d h"):format(math.floor(seconds / 3600 + 0.5)) end
	return ("%d days"):format(math.floor(seconds / 86400 + 0.5))
end

-- /ledger sold: the last sales, what is still up, and per item how it has gone.
local function Sales()
	local sold, posts = DB.sold, DB.posts
	if #sold == 0 and #posts == 0 then
		Print("no auction seen yet. It notes what you put up, and a sale when you take its gold from the mail.")
		return
	end
	local total, units = 0, 0
	for _, s in ipairs(sold) do total, units = total + s.gross - s.cut, units + s.n end
	if #sold == 0 then
		Print("no sale seen yet. A sale is noted when you take its gold from the mail.")
	else
		Print(("sales seen: %d, %d items, %s after the auction house's cut."):format(#sold, units, ML.Money(total)))
	end
	for i = #sold, math.max(1, #sold - 5), -1 do
		local s = sold[i]
		local net = s.gross - s.cut
		local how = ""
		if s.waited then how = (s.sure and "  sold within " or "  collected ") .. Span(s.waited) .. (s.sure and "" or " after posting") end
		Print(("  %s  %d %s for %s%s%s"):format(date("%d %b %H:%M", s.at), s.n, s.name, ML.Money(net), s.n > 1 and (", " .. ML.Money(net / s.n) .. " each") or "", how))
	end
	-- per item: how much of what went up was sold, and how soon the first buyer came
	local by, order = {}, {}
	for _, p in ipairs(posts) do
		local b = by[p.name]
		if not b then
			b = { name = p.name, up = 0, sold = 0, expired = 0, waits = 0, waited = 0, open = 0 }
			by[p.name] = b
			order[#order + 1] = b
		end
		b.up, b.sold = b.up + p.n, b.sold + (p.sold or 0)
		if p.expired or p.cancelled then b.expired = b.expired + (p.left or 0)
		elseif (p.left or 0) > 0 then b.open = b.open + p.left end
		if p.first and p.seen then b.waits, b.waited = b.waits + 1, b.waited + (p.first - p.at) end
	end
	table.sort(order, function(a, b) return a.sold > b.sold end)
	if #order > 0 then Print("per item, of what you put up:") end
	for i = 1, math.min(8, #order) do
		local b = order[i]
		local text = ("  %s: %d of %d sold"):format(b.name, b.sold, b.up)
		if b.open > 0 then text = text .. (", %d still up"):format(b.open) end
		if b.expired > 0 then text = text .. (", |cffff5c4d%d came back|r"):format(b.expired) end
		if b.waits > 0 then text = text .. (", first buyer after about %s"):format(Span(b.waited / b.waits)) end
		Print(text)
	end
end
ML.Sales = Sales

-- /ledger watch: what is watched and what the readings have shown so far.
local function Watched()
	local ids = WatchList()
	if #ids == 0 then
		Print("nothing is watched yet. |cffffffff/ledger watch best|r picks the items for you; |cffffffff/ledger watch|r and then shift-click an item adds one; what you put up on the auction house is watched by itself.")
		return
	end
	local zone = DB.flowZone
	local book = zone and DB.flow[zone] or {}
	Print(("watching %d items, read every %d seconds while the auction house is open%s%s:"):format(#ids, WATCH_EVERY,
		(DB.watching and DB.live) and "" or " (|cffff5c4dswitched off|r)", zone and (". Last read in " .. zone) or ""))
	for _, id in ipairs(ids) do
		local f = book[id]
		if not f then
			Print(("  %s: not read yet."):format(ML.ItemName(id)))
		elseif f.n == 0 then
			Print(("  %s: %d listed from %s. One reading, nothing to compare yet."):format(ML.ItemName(id), f.total, ML.Money(f.low)))
		else
			local text = ("  %s: %d listed from %s. In %s over %d readings: %d left at the front"):format(ML.ItemName(id), f.total, ML.Money(f.low), Span(f.secs), f.n, f.front)
			if f.front > 0 then text = text .. (" (%s each)"):format(ML.Money(f.money / f.front)) end
			Print(text .. (", %d taken down higher up, %d new."):format(f.pulled, f.added))
		end
	end
	for id, n in pairs(deaf) do
		if n >= 3 then Print(("  %s cannot be read this way: it is not a stackable item."):format(ML.ItemName(id))) end
	end
	Print("  \"Left at the front\" is bought, or taken down by the cheapest seller: the game does not say which.")
end

-- /ledger watch best: the user had no idea which items to watch and asked for a start
-- (2026-11-26). It fills the list by a rule, from what the AH view counts at the last
-- scan for the recipes this character knows: the result of every transmute that pays with
-- room, then the results that stack, stood listed WATCH_FLOOR or more and leave most a
-- craft, up to WATCH_OWN items. What he added by hand stays; what an earlier "best" chose makes room.
local function Listed(id) -- how many stood listed on the last day Auctionator saw it, nil when it does not say
	local db = _G.Auctionator and _G.Auctionator.Database
	if not (type(db) == "table" and type(db.GetPriceHistory) == "function") then return nil end
	local ok, days = pcall(db.GetPriceHistory, db, tostring(id))
	if not (ok and type(days) == "table" and type(days[1]) == "table") then return nil end
	return tonumber(days[1].available)
end
local function Stacks(id) -- true, false, or nil when the client has not loaded the item yet
	local n = C_Item and Call(C_Item.GetItemMaxStackSizeByID, id)
	if type(n) ~= "number" then
		local ok, _, _, _, _, _, _, _, stack = pcall(C_Item and C_Item.GetItemInfo or GetItemInfo, id)
		n = ok and stack or nil
	end
	if type(n) ~= "number" then
		if C_Item then Call(C_Item.RequestLoadItemDataByID, id) end -- so it is there a moment later
		return nil
	end
	return n > 1
end
-- tries: how often it has waited for the game to load items. A first run in the game
-- passed over 115 of them and told the user to type it again; it waits by itself now.
-- quiet: by itself, once (Mend, below); it then says one line, not the list.
-- The order since 0.16.5: after the transmutes, what comes back on the materials (profit
-- over cost), not what a craft leaves in coppers: the user asked for what he can make
-- "voor weinig mats". On his prices of 2026-11-27 the two orders pick nearly the same
-- twelve; a craft has to leave WATCH_LEAST copper to be picked at all.
local WATCH_LEAST = 50
local function Best(tries, quiet)
	-- what this character can make: its own recipes, learned (0.14.1 also took the ones
	-- not learned, and the user: "nu pakt hij dingen die ik niet kan craften, dat is toch
	-- onlogisch, ik moet het wel kunnen maken"), and not the thin ones: a few percent of
	-- room is gone with the next price
	local entries = {}
	for _, e in ipairs(ML.Entries("ah")) do
		if e.who == me and e.learned and not e.thin and (e.transmute or e.profit >= WATCH_LEAST) then entries[#entries + 1] = e end
	end
	if #entries == 0 then
		if not quiet then Print("nothing this character can make would pay with room on the auction house by the last scan. Do a full scan in Auctionator and open your profession windows, then try again.") end
		return
	end
	table.sort(entries, function(a, b)
		local x, y = a.transmute and true or false, b.transmute and true or false
		if x ~= y then return x end
		if x then return a.profit > b.profit end
		local back, other = a.profit / math.max(1, a.cost), b.profit / math.max(1, b.cost)
		if back ~= other then return back > other end
		return a.profit > b.profit
	end)
	-- what an earlier "best" chose goes, what he added himself stays
	local was, keep = {}, {}
	for _, id in ipairs(DB.watchBest or {}) do was[id] = true end
	for _, id in ipairs(DB.watch) do
		if not was[id] then keep[#keep + 1] = id end
	end
	local has, picks, unloaded = {}, {}, 0
	for _, id in ipairs(keep) do has[id] = true end
	for _, e in ipairs(entries) do
		if #keep + #picks >= WATCH_OWN then break end
		if not has[e.item] then
			local stacks, up = Stacks(e.item), Listed(e.item)
			if stacks == nil then
				unloaded = unloaded + 1
			elseif stacks and (e.transmute or not up or up >= WATCH_FLOOR) then
				has[e.item] = true
				picks[#picks + 1] = { id = e.item, profit = e.profit, cost = e.cost, name = e.name, learned = e.learned, up = up, wait = e.wait }
			end
		end
	end
	if unloaded > 0 and (tries or 0) < 4 then
		if not tries and not quiet then Print(("the game is still loading %d items; the list comes in a moment."):format(unloaded)) end
		C_Timer.After(1.5, function()
			Best((tries or 0) + 1, quiet)
			if ML.Window then ML.Window.Refresh() end
		end)
		return
	end
	local own = #keep
	DB.watch, DB.watchBest = keep, {}
	local say = quiet and function() end or Print
	say(("watching %d items by the rule (what this character can make: every transmute that pays with room, then what stacks, has %d or more listed and gives most back on its materials):"):format(#picks, WATCH_FLOOR))
	for _, p in ipairs(picks) do
		DB.watch[#DB.watch + 1] = p.id
		DB.watchBest[#DB.watchBest + 1] = p.id
		DB.unwatched[p.id], deaf[p.id] = nil, nil
		local how = ML.ItemName(p.id) == p.name and "" or (" from " .. p.name)
		say(("  %s%s: +%s%s on %s of materials%s"):format(ML.ItemName(p.id), how, ML.Money(p.profit), p.wait and p.wait > 0 and (" once per " .. Span(p.wait)) or " a craft",
			ML.Money(p.cost), p.up and (", %d listed"):format(p.up) or ""))
	end
	if own > 0 then say(("  and %d you added yourself."):format(own)) end
	if unloaded > 0 then say(("  passed over %d that the game did not load."):format(unloaded)) end
	if quiet then Print(("the watch's own picks were chosen again on the new prices, this once: %d items (the WATCH view shows them)."):format(#picks)) end
	Log(("watch best%s: %d picked, %d kept, %d not loaded"):format(quiet and ", by itself" or "", #picks, own, unloaded))
end

-- Once, at the first login with 0.16.5: the picks of PICK FOR ME were made on prices a
-- full scan in Gadgetzan had put over the city's, so they are chosen again on what
-- stands now. After that the list only changes when the user clicks PICK FOR ME or STOP
-- WATCHING. It was first built to choose again after every scan, and the user: "maar dan
-- wisselt steeds de hele lijst toch". An item needs its half hour of watching; a list
-- that moves with every scan never gets there.
local function Mend()
	if DB.watchMended then return end
	DB.watchMended = 1
	if not (DB.watchBest and #DB.watchBest > 0) then return end
	local age = ML.ScanAge()
	if not age or age > MAX_AGE * 86400 then return end -- no prices to choose on
	Best(nil, true)
	if ML.Window then ML.Window.Refresh() end
end

ML.WatchBest = Best

-- Adding and taking off by hand, for the slash command and the list's own buttons.
local function WatchAdd(id)
	local _, has = WatchList()
	DB.unwatched[id], deaf[id] = nil, nil
	if has[id] then return end
	for i = #DB.watch, 1, -1 do
		if DB.watch[i] == id then table.remove(DB.watch, i) end
	end
	table.insert(DB.watch, 1, id) -- the newest first: the list holds only so many
	while #DB.watch > WATCH_OWN do table.remove(DB.watch) end
end
local function WatchDrop(id)
	for i = #DB.watch, 1, -1 do
		if DB.watch[i] == id then table.remove(DB.watch, i) end
	end
	DB.unwatched[id] = true -- also when it is one of his own auctions
end
ML.WatchAdd, ML.WatchDrop = WatchAdd, WatchDrop

-- What the list's WATCH view shows: the watched items with what was read of them at one
-- auction house (the one asked for, else the one read last), and the auction houses read.
function ML.Watch(zone)
	if not (zone and DB.flow[zone]) then zone = DB.flowZone end
	local book = zone and DB.flow[zone] or {}
	local list = {}
	for _, id in ipairs((WatchList(true))) do
		list[#list + 1] = { id = id, f = book[id], deaf = (deaf[id] or 0) >= 3 }
	end
	local zones = {}
	for name, items in pairs(DB.flow) do
		local last = 0
		for _, f in pairs(items) do
			if (f.at or 0) > last then last = f.at end
		end
		zones[#zones + 1] = { name = name, at = last }
	end
	table.sort(zones, function(a, b)
		if a.at ~= b.at then return a.at > b.at end
		return a.name < b.name
	end)
	return { zone = zone, zones = zones, items = list, on = (DB.watching and DB.live) and true or false, every = WATCH_EVERY }
end

-- An item by its link (shift-click), its number or its name as a recipe or a post knows it.
local function FindItem(arg)
	local id = tonumber(arg:match("item:(%d+)")) or tonumber(arg)
	if id then return id end
	local want = Key((arg:gsub("[%[%]]", "")))
	if want == "" then return nil end
	for _, p in ipairs(DB.posts) do
		if Key(p.name) == want then return p.id end
	end
	for _, known in ipairs(DB.watch) do
		if Key(ML.ItemName(known)) == want then return known end
	end
	for _, char in pairs(DB.chars) do
		for _, prof in pairs(char.profs or {}) do
			for _, r in pairs(prof.recipes or {}) do
				-- what it makes, which is not always what the recipe is called ("Transmute: Arcanite")
				if r.item and Key(ML.ItemName(r.item)) == want then return r.item end
				for _, reagent in ipairs(r.reagents or {}) do
					if Key(ML.ItemName(reagent[1])) == want then return reagent[1] end
				end
			end
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function Reg(event) pcall(ML.RegisterEvent, ML, event) end

ML:SetScript("OnEvent", function(self, event, ...)
	if event == "ADDON_LOADED" then
		local name = ...
		if name == ADDON_NAME then
			MethoxLedgerDB = MethoxLedgerDB or {}
			DB = MethoxLedgerDB
			for k, v in pairs(DEFAULTS) do
				if DB[k] == nil then DB[k] = type(v) == "table" and CopyTable(v) or v end
			end
			ML.DB = DB
		elseif name == "Blizzard_Professions" and me and ML.Pane then
			ML.Pane.Hook()
		end
	elseif event == "PLAYER_LOGIN" then
		me = ML.Character() or "This character"
		-- a name read before under another spelling keeps its entry
		for name in pairs(DB.chars) do
			if Key(name) == Key(me) then me = name end
		end
		if DB.who ~= "all" and DB.who ~= me and not DB.chars[DB.who] then DB.who = "all" end
		-- the watch's first books (0.14) were by item alone and mixed two auction houses:
		-- they held single readings and nothing counted, so they go
		for key in pairs(DB.flow) do
			if type(key) ~= "string" then DB.flow[key] = nil end
		end
		local merged, why = pcall(MergeBooks)
		if not merged then Log("watch: " .. tostring(why)) end
		local A = API()
		if A and A.RegisterForDBUpdate then
			pcall(A.RegisterForDBUpdate, CALLER, function() ML.Changed() end)
		end
		if ML.Pane then ML.Pane.Hook() end
		if ML.Window then ML.Window.Mini() end
		money = Purse()
		if type(RepairAllItems) == "function" then
			pcall(hooksecurefunc, "RepairAllItems", function() repairedAt = GetTime() end)
		end
		if C_AuctionHouse and type(C_AuctionHouse.ConfirmCommoditiesPurchase) == "function" then
			pcall(hooksecurefunc, C_AuctionHouse, "ConfirmCommoditiesPurchase", function(id, n)
				if type(id) == "number" and type(n) == "number" and n > 0 then pending = { id = id, n = n, at = GetTime() } end
			end)
		end
		pcall(MendSales)
		-- sales: what goes up, what is taken down, and the gold taken from a sale's mail
		local AH = C_AuctionHouse
		if AH and type(AH.PostCommodity) == "function" then
			pcall(hooksecurefunc, AH, "PostCommodity", function(loc, duration, n, each) pcall(Posted, loc, duration, n, each) end)
		end
		if AH and type(AH.PostItem) == "function" then
			pcall(hooksecurefunc, AH, "PostItem", function(loc, duration, n, bid, buyout) pcall(Posted, loc, duration, n, buyout or bid) end)
		end
		if AH and type(AH.CancelAuction) == "function" then
			pcall(hooksecurefunc, AH, "CancelAuction", function(auction) pcall(Cancelled, auction) end)
		end
		for _, door in ipairs({ "TakeInboxMoney", "AutoLootMailItem" }) do
			if type(_G[door]) == "function" then pcall(hooksecurefunc, door, function(index) pcall(Invoice, index) end) end
		end
		DB.probe.sales = ("post %s/%s, cancel %s, mail %s/%s, invoice %s"):format(type(AH and AH.PostCommodity), type(AH and AH.PostItem),
			type(AH and AH.CancelAuction), type(TakeInboxMoney), type(AutoLootMailItem), type(GetInboxInvoiceInfo))
		-- what the character dropped since it was last read; a moment later, when the client knows
		C_Timer.After(5, function()
			local ok, err = pcall(Prune, "login")
			if not ok then Log("prune: " .. tostring(err)) end
			local mended, why = pcall(Mend)
			if not mended then Log("watch: " .. tostring(why)) end
			local read, wrong = pcall(ReadCooldowns, "login")
			if not read then Log("cooldown: " .. tostring(wrong)) end
			pcall(SayCooldowns)
			-- after a /reload with the auction house open no event says so
			if _G.AuctionHouseFrame and _G.AuctionHouseFrame:IsShown() then
				atAuction = true
				WatchStart()
			end
		end)
		Print("loaded. Type |cffffffff/ledger|r for the list.")
		if not API() then Print("needs the addon |cffffffffAuctionator|r for its prices, and that is not loaded.") end
	elseif not me then
		return
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		local id, ok = ...
		if ok and asked[id] and sell[id] == nil then ML.Changed() end
	elseif event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
		atAuction = event == "AUCTION_HOUSE_SHOW"
		if atAuction then WatchStart() end
		if not atAuction then
			ML.LadderStop()
			if ML.Window and ML.Window.AuctionClosed then ML.Window.AuctionClosed() end
		end
		if ML.Window then ML.Window.Refresh() end -- the SHOP button follows the auction house
	elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
		ReadLadder((...))
	elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
		Pump()
	elseif event == "COMMODITY_PURCHASE_FAILED" then
		pending = nil
	elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
		ladders = {} -- what was bought is gone from them
		if ML.Window then ML.Window.Refresh() end
	elseif event == "CHAT_MSG_SYSTEM" then
		pcall(SystemLine, (...))
	elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
		pcall(Created, (...))
	elseif event == "MERCHANT_SHOW" or event == "MERCHANT_CLOSED" then
		atVendor = event == "MERCHANT_SHOW"
	elseif event == "PLAYER_MONEY" then
		MoneyMoved()
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, _, spell = ...
		local ok, err = pcall(CastDone, unit, spell)
		if not ok then Log("cooldown: " .. tostring(err)) end
	elseif event == "PLAYER_ENTERING_WORLD" then
		money = Purse()
	elseif event == "BAG_UPDATE_DELAYED" then
		if ML.Window then ML.Window.Refresh() end -- what is in the bags to sell
		if ML.Pane then ML.Pane.Refresh() end     -- and what they hold of the recipe on show
	elseif event == "SKILL_LINES_CHANGED" then
		-- a profession learned or unlearned
		C_Timer.After(1, function()
			local ok, err = pcall(Prune, "skills changed")
			if not ok then Log("prune: " .. tostring(err)) end
		end)
	elseif event == "NEW_RECIPE_LEARNED" then
		local ok, err = pcall(Learned, (...))
		if not ok then Log("learned: " .. tostring(err)) end
		QueueIndex()
	elseif event == "TRADE_SKILL_SHOW" then
		if ML.Pane then ML.Pane.Hook() end
		QueueIndex()
	else -- the list of an open profession changed, or a recipe was learned
		QueueIndex()
	end
end)

Reg("ADDON_LOADED")
Reg("PLAYER_LOGIN")
Reg("TRADE_SKILL_SHOW")
Reg("TRADE_SKILL_LIST_UPDATE")
Reg("TRADE_SKILL_DATA_SOURCE_CHANGED")
Reg("NEW_RECIPE_LEARNED")
Reg("SKILL_LINES_CHANGED")
Reg("GET_ITEM_INFO_RECEIVED")
Reg("AUCTION_HOUSE_SHOW")
Reg("AUCTION_HOUSE_CLOSED")
Reg("MERCHANT_SHOW")
Reg("MERCHANT_CLOSED")
Reg("PLAYER_MONEY")
Reg("PLAYER_ENTERING_WORLD")
Reg("BAG_UPDATE_DELAYED")
Reg("COMMODITY_SEARCH_RESULTS_UPDATED")
Reg("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
Reg("COMMODITY_PURCHASE_SUCCEEDED")
Reg("COMMODITY_PURCHASE_FAILED")
Reg("CHAT_MSG_SYSTEM")
Reg("AUCTION_HOUSE_AUCTION_CREATED")
Reg("UNIT_SPELLCAST_SUCCEEDED")

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function Ago(seconds)
	if seconds < 90 then return "just now" end
	if seconds < 5400 then return ("%d min ago"):format(math.floor(seconds / 60)) end
	if seconds < 129600 then return ("%d h ago"):format(math.floor(seconds / 3600 + 0.5)) end
	return ("%d days ago"):format(math.floor(seconds / 86400 + 0.5))
end
ML.Ago = Ago

local function Status()
	Print("status for " .. tostring(me))
	local age = ML.ScanAge()
	Print("  prices: " .. (ML.HasPrices() and ("Auctionator, last full scan " .. (age and Ago(age) or "never")) or "|cffff5555Auctionator is not loaded|r"))
	for _, who in ipairs(ML.Names()) do
		local char = DB.chars[who]
		if not char then
			Print(("  %s: nothing read yet. Open each profession window once on that character."):format(who))
		else
			for name, prof in pairs(char.profs) do
				Print(("  %s: %s %d/%d, %d recipes known, read %s"):format(who, name, prof.skill or 0, prof.max or 0, prof.known or 0, Ago(time() - (prof.at or 0))))
			end
		end
	end
	local r = ML.Round()
	Print(("  round since %s: auction house -%s, merchants -%s, vendor sales +%s, net %s"):format(
		date("%d %b %H:%M", r.since), ML.Money(r.ah), ML.Money(r.bought), ML.Money(r.sold), ML.Money(r.sold - r.bought - r.ah)))
	local list, thin = ML.Entries(), 0
	for _, e in ipairs(list) do if e.thin then thin = thin + 1 end end
	Print(("  %d recipes pay, %d of them thin (under %d%% room)"):format(#list, thin, math.floor(THIN * 100 + 0.5)))
	for i = math.max(1, #DB.log - 4), #DB.log do
		Print(("  log %s  %s"):format(DB.log[i].at, DB.log[i].what))
	end
end

local function Help()
	Print("commands:")
	Print("  |cffffffff/ledger|r  open or close the list")
	Print("  |cffffffff/ledger ah|r  the list on what would pay on the auction house instead of at a vendor")
	Print("  |cffffffff/ledger level|r  the list on the route to level this character's professions")
	Print("  |cffffffff/ledger status|r  what it has read, and from when the prices are")
	Print("  |cffffffff/ledger round|r  what really went out and came in; |cffffffff/ledger round new|r starts counting again")
	Print("  |cffffffff/ledger bought|r  your last auction house purchases and whether they stayed under the ceiling")
	Print("  |cffffffff/ledger sold|r  what you put up on the auction house, what sold, for how much and how soon")
	Print("  |cffffffff/ledger watch|r  what left the auction house of the watched items while you stood there; |cffffffff/ledger watch best|r picks the items for you, |cffffffff/ledger watch <item>|r adds one (shift-click it), |cffffffff/ledger unwatch <item>|r takes it off, |cffffffff/ledger watch clear|r forgets every reading, |cffffffff/ledger watch off|r stops it")
	Print("  |cffffffff/ledger pane on|off|r  the line and marks in the profession window")
	Print("  |cffffffff/ledger minimap on|off|r  the button on the minimap")
	Print("  |cffffffff/ledger live on|off|r  with the auction house open, read what an amount really costs there")
	Print("  |cffffffff/ledger keep 20|r  how many silver MAX leaves in your purse")
	Print("  |cffffffff/ledger scale 1.2|r  size of the list (or drag its bottom right corner)")
	Print("  |cffffffff/ledger forget <name>|r  drop one character from the list")
	Print("  |cffffffff/ledger drop <profession>|r  drop a profession this character no longer has")
	Print("  |cffffffff/ledger reset|r  forget every recipe it has read")
	Print("  Shift-click a recipe or a material in the list to link it in chat or search it on the auction house.")
	Print("  It reads a profession when you open its window. It never buys or crafts.")
end

SLASH_METHOXLEDGER1 = "/ledger"
SlashCmdList["METHOXLEDGER"] = function(msg)
	if not (DB and me) then
		Print("is still loading.")
		return
	end
	local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
	if cmd == "" then
		if ML.Window then ML.Window.Toggle() end
	elseif cmd == "level" or cmd == "ah" or cmd == "de" or cmd == "vendor" then
		DB.view = cmd == "vendor" and "profit" or cmd
		if ML.Window then ML.Window.Open() end
	elseif cmd == "status" then
		Status()
	elseif cmd == "minimap" and (arg == "on" or arg == "off") then
		DB.minimap.show = arg == "on"
		if ML.Window then ML.Window.Mini() end
		Print("the button on the minimap is " .. arg .. ".")
	elseif cmd == "live" and (arg == "on" or arg == "off") then
		DB.live = arg == "on"
		if not DB.live then ML.LadderStop() end
		if ML.Window then ML.Window.Refresh() end
		Print("reading the auction house's price ladder is " .. arg .. ".")
	elseif cmd == "pane" and (arg == "on" or arg == "off") then
		DB.pane = arg == "on"
		ML.Changed()
		Print("the line in the profession window is " .. arg .. ".")
	elseif cmd == "keep" and tonumber(arg) then
		-- what MAX leaves in the purse, typed in silver
		DB.keep = math.max(0, math.floor(tonumber(arg) * 100 + 0.5))
		Print("MAX leaves " .. ML.Money(DB.keep) .. " in your purse.")
	elseif cmd == "scale" and tonumber(arg) then
		if ML.Window then ML.Window.Scale(tonumber(arg)) else DB.scale = math.max(0.6, math.min(2, tonumber(arg))) end
		Print(("scale %.2f"):format(DB.scale))
	elseif cmd == "bought" then
		local log = DB.bought
		if #log == 0 then Print("no auction house purchase seen yet.") end
		for i = #log, math.max(1, #log - 7), -1 do
			local r = log[i]
			local each = r.paid / r.n
			local verdict = ""
			if r.ceiling then
				verdict = each <= r.ceiling and ("  under " .. ML.Money(r.ceiling)) or ("  |cffff5c4dover " .. ML.Money(r.ceiling) .. "|r")
			end
			Print(("  %s  %d %s for %s, %s each%s"):format(date("%d %b %H:%M", r.at), r.n, ML.ItemName(r.id), ML.Money(r.paid), ML.Money(each), verdict))
		end
	elseif cmd == "sold" then
		Sales()
	elseif cmd == "round" then
		if arg == "new" then
			ML.NewRound()
			Print("a new round starts now.")
		else
			local r = ML.Round()
			Print(("round since %s: auction house -%s, merchants -%s, vendor sales +%s, net %s. In the bags to sell: %s."):format(
				date("%d %b %H:%M", r.since), ML.Money(r.ah), ML.Money(r.bought), ML.Money(r.sold), ML.Money(r.sold - r.bought - r.ah), ML.Money(ML.Stock())))
		end
	elseif cmd == "watch" and (arg == "on" or arg == "off") then
		DB.watching = arg == "on"
		Print("watching items on the auction house is " .. arg .. ".")
	elseif cmd == "watch" and arg == "clear" then
		-- a clean slate (the user's word, after prices from another auction house had got
		-- into the sums): every reading goes, the list of what is watched stays
		DB.flow, DB.flowZone, DB.watchZone = {}, nil, nil
		for key in pairs(seenAt) do seenAt[key] = nil end
		Log("watch: every reading cleared")
		if ML.Window then ML.Window.Refresh() end
		Print("every reading of the watch is gone; the items stay on the list and are read anew.")
	elseif cmd == "watch" and arg == "" then
		Watched()
	elseif cmd == "watch" and arg == "best" then
		Best()
		if ML.Window then ML.Window.Refresh() end
	elseif cmd == "watch" or (cmd == "unwatch" and arg ~= "") then
		local id = FindItem(arg)
		if not id then
			Print("does not know that item. Type |cffffffff/ledger " .. cmd .. "|r, a space, and shift-click the item.")
		elseif cmd == "watch" then
			WatchAdd(id)
			if ML.Window then ML.Window.Refresh() end
			Print(("watching %s: read every %d seconds while the auction house is open. |cffffffff/ledger watch|r shows what it saw."):format(ML.ItemName(id), WATCH_EVERY))
		else
			WatchDrop(id)
			if ML.Window then ML.Window.Refresh() end
			Print("no longer watching " .. ML.ItemName(id) .. ". What was read of it is kept.")
		end
	elseif cmd == "drop" and arg ~= "" then
		-- by hand, for when the client does not say which professions the character has
		local char, gone = DB.chars[me], nil
		for name in pairs(char and char.profs or {}) do
			if Key(name) == Key(arg) then gone = name end
		end
		if gone then
			Drop(gone, "dropped by hand")
			Print("dropped " .. gone .. " from this character. Open its window again if you still have it.")
		else
			local names = {}
			for name in pairs(char and char.profs or {}) do names[#names + 1] = name end
			table.sort(names)
			Print("this character has no profession called " .. arg .. " in the list. It has: " .. (#names > 0 and table.concat(names, ", ") or "none") .. ".")
		end
	elseif cmd == "forget" and arg ~= "" then
		local gone
		for name in pairs(DB.chars) do
			if Key(name) == Key(arg) then gone = name end
		end
		if gone then
			DB.chars[gone] = nil
			if DB.who == gone then DB.who = "all" end
			ML.Changed()
			Print("forgot " .. gone .. ".")
		else
			Print("knows no character called " .. arg .. ". It knows: " .. table.concat(ML.Names(), ", ") .. ".")
		end
	elseif cmd == "reset" then
		DB.chars = {}
		ML.Changed()
		Print("forgot every recipe. Open your profession windows to read them again.")
	else
		Help()
	end
end
