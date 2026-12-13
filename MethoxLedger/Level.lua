-- Methox Ledger, levelling a profession: the cheapest way from the skill it has to the
-- cap of its rank, one skill point at a time. The user got tired of copying a route from
-- a page outside the game and working out the next step himself (2026-11-25); this is that
-- page's sum (_tools\levelplan\planner.js) inside the game. Two views use it:
--   Window.lua   the LEVEL view of the list: the route as steps, and what to buy for them
--   Pane.lua     one block in the game's profession window: what to make now
--
-- It only advises: it never buys, crafts or learns anything.
--
-- What it counts with:
--   - which recipes the character knows, what they take and what that costs: the Ledger's
--     own reading and prices
--   - where a recipe turns yellow and grey, and the skill it is learned at: LevelData.lua,
--     from the build's own tables, since the client only says the colour of this moment
--   - what a trainer was seen to ask, where Methox Scribe has read that trainer
-- A recipe gives a point for sure while it is orange (below yellow). From yellow to grey
-- Classic's rule lets the chance fall in a straight line to nothing. The first route
-- counted with that line and with the average number of crafts, and the user ran out of
-- materials on it (2026-11-25, Blackmouth Oil: 23 crafts where about 18 were counted). What
-- Methox Scribe had counted by then, 56 crafts between yellow and grey: in the first half
-- (the client shows the recipe yellow) 33 of 41 gave a point, as the line says; in the
-- second half (green) 3 of 15, where the line says 6. So since 0.10.1:
--   - green counts for half of the line, and the route only makes a green recipe when
--     nothing orange or yellow is to be had;
--   - a stretch that is not sure is counted on the safe side: the average number of crafts
--     plus one spread of it, so that the materials bought are enough more often than not.
-- Few crafts stand behind those figures; Scribe keeps counting.

local ML = MethoxLedger
local L = {}
ML.Level = L

-- the rank that lifts a cap, and from which skill and level it can be trained
local CAPS = {
	{ at = 75, rank = "Journeyman", skill = 50, level = 10 },
	{ at = 150, rank = "Expert", skill = 125, level = 20 },
	{ at = 225, rank = "Artisan", skill = 200, level = 35 },
}
L.CAPS = CAPS
local TOP = 300

-- What a recipe asks besides its reagents that is carried, not stood at: by the name the
-- client gives (ReadRecipe's `tools`), the item that has to be in the bags. An anvil, a
-- forge or a loom is a place and is not checked. 0.20.0: the route sent the user from
-- Enchanting 221 to 225 with Enchant Cloak - Greater Defense, which asks a Runed
-- Truesilver Rod he did not have (2026-11-30). Strict: a higher rod does not stand in for
-- a lower one, since nothing says this client allows that.
local TOOLS = {
	["Runed Copper Rod"] = 6218, ["Runed Silver Rod"] = 6339, ["Runed Golden Rod"] = 11130,
	["Runed Truesilver Rod"] = 11145, ["Runed Arcanite Rod"] = 16207,
	["Blacksmith Hammer"] = 5956, ["Arclight Spanner"] = 6219, ["Gyromatic Micro-Adjustor"] = 10498,
	["Philosopher's Stone"] = 9149, ["Flint and Tinder"] = 4471,
}

-- The first tool of a recipe this character does not carry, or nil.
local function Lacks(recipe)
	if type(recipe.tools) ~= "string" then return nil end
	for name in recipe.tools:gmatch("[^,]+") do
		name = name:match("^%s*(.-)%s*$")
		local id = TOOLS[name]
		if id and ML.Carried(id) == 0 then return name end
	end
	return nil
end

-- What of the tools is carried, as one string: when it changes, the routes are worked out
-- again (a rod made or bought, put in the bank).
local carried
function L.ToolsChanged()
	local parts = {}
	for name, id in pairs(TOOLS) do
		if ML.Carried(id) > 0 then parts[#parts + 1] = name end
	end
	table.sort(parts)
	local now = table.concat(parts, ",")
	local changed = carried ~= nil and now ~= carried
	carried = now
	if changed then L.Forget() end
	return changed
end

local EFFORT = 100 -- copper a craft counts for beyond its materials, when choosing only

local function Chance(r, s)
	if s < r.y then return 1 end
	if s >= r.g then return 0 end
	local t = (s - r.y) / (r.g - r.y)
	if t < 0.5 then return 1 - t end -- yellow: the straight line
	return (1 - t) / 2              -- green: half of it, as counted so far
end

-- Green: the second half of the way from yellow to grey, where few crafts give a point.
local function Green(r, s)
	return s < r.g and s >= (r.y + r.g) / 2
end

local function Count(n) return math.ceil(n - 0.0001) end

-- What Methox Scribe read at this profession's trainers, when that addon is there: per
-- service name the skill asked, the price and who teaches it.
local function Taught(prof)
	local scribe = _G.MethoxScribeDB
	local all = type(scribe) == "table" and type(scribe.trainers) == "table" and scribe.trainers[prof]
	return type(all) == "table" and all or nil
end

-- Every recipe of one profession of one character as the route sees it, or nil.
local function Rows(who, profName)
	local char = ML.DB.chars[who]
	local prof = char and char.profs[profName]
	local data = ML.LevelData and ML.LevelData.r
	if not (prof and data) then return nil end
	local taught = Taught(profName)
	-- a trainer's list that was read in full says what it does not teach as well: up to
	-- the highest skill on it, a recipe that is not there is no trainer's recipe
	local top, services, topNpc = nil, 0, nil
	for _, service in pairs(taught or {}) do
		if type(service) == "table" and type(service.skill) == "number" then
			services = services + 1
			if not top or service.skill > top then top, topNpc = service.skill, service.npc end
		end
	end
	if services < 5 then top = nil end
	-- and above that skill (0.24.0): a recipe guessed to be a trainer's is not this trainer's.
	-- The route sent the user at Tailoring 200 to "NOW: TRAINER, SIMPLE BLACK DRESS" with a pin
	-- on the Expert trainer, whose list as read ends at 190 (2026-12-13). Such a recipe is
	-- "far": most likely the next rank's trainer has it, and nobody read that one yet.
	local farRank = top and L.RankFor(top)
	farRank = farRank == "Journeyman" and "Expert" or farRank and "Artisan" or nil
	-- a trainer of that rank was read already (0.24.1): then it is not his either, and
	-- nothing says whose it is. No rank, no pin.
	local ranks = ML.LevelData and ML.LevelData.ranks and ML.LevelData.ranks[profName]
	for _, p in ipairs(farRank and ranks and ranks[farRank] or {}) do
		for _, service in pairs(taught or {}) do
			if type(service) == "table" and service.npc == p[1] then farRank = nil end
		end
		if not farRank then break end
	end

	-- recipes the user told the route to leave out (0.18.0: it wanted him to make bags, which
	-- he can neither disenchant nor sell for anything). Kept apart, so the view can list them
	-- and bring one back.
	local avoid = ML.DB.avoid and ML.DB.avoid[who] or nil
	-- only this character's bags can be seen; another one's route keeps every recipe
	local mine = who == ML.Me()
	local rows, avoided, lacking = {}, {}, {}
	for id, recipe in pairs(prof.recipes) do
		local d = data[id]
		local tool = d and mine and Lacks(recipe)
		if d and avoid and avoid[id] then
			avoided[#avoided + 1] = { id = id, name = recipe.name, icon = recipe.icon, item = recipe.item }
		elseif tool then
			-- yellow, grey and the skill it is learned at, to tell later whether it mattered
			lacking[#lacking + 1] = { id = id, name = recipe.name, tool = tool, y = d[1], g = d[2], learn = d[3],
				known = recipe.learned and true or false }
		elseif d and not recipe.name:find("^Transmute") then
			local row = {
				id = id, name = recipe.name, icon = recipe.icon, item = recipe.item,
				count = recipe.count, most = recipe.most,
				y = d[1], g = d[2], learn = d[3], kind = d[4],
				known = recipe.learned and true or false,
					enchant = recipe.enchant, -- makes nothing: no item, nothing for a vendor
			}
			if not row.known then
				local asked = taught and taught[recipe.name]
				if type(asked) == "table" and type(asked.skill) == "number" then
					row.learn, row.kind = asked.skill, 0
					row.fee, row.npc = asked.cost, asked.npc
				elseif row.kind == 2 and top and row.learn <= top then
					row.kind = 3 -- not on the list that was read: where it comes from is not known
				elseif row.kind == 2 and top then
					row.far, row.rank, row.notAt = true, farRank, topNpc
				end
			end
			local c = ML.CostOf(who, id)
			if c then
				row.c, row.buys, row.makes = c.total, c.buys, c.makes
			end
			local made = recipe.most and (recipe.count + recipe.most) / 2 or recipe.count
			row.v = recipe.item and (ML.SellPrice(recipe.item) or 0) * made or 0
			rows[#rows + 1] = row
		end
	end
	table.sort(rows, function(a, b) return a.id < b.id end) -- a fixed order, so a tie always falls the same way
	table.sort(avoided, function(a, b) return a.name < b.name end)
	return rows, prof, avoided, lacking
end

-- May this recipe be made at this skill? A known one, or one a trainer teaches by then.
-- A recipe from a plan that has to be bought or found is left out, and so is one whose
-- source is not known.
local function Usable(r, at)
	if not r.c then return false end
	if Chance(r, at) <= 0 then return false end
	if r.known then return true end
	return (r.kind == 0 or r.kind == 2) and r.learn <= at
end

-- What a point costs through this recipe at this skill, for choosing. What a vendor pays
-- for the result comes off. A craft that leaves money is not worth more for being green:
-- dividing its gain by a small chance would send the route grinding green recipes by the
-- hundred. A recipe that still has to be learned counts a little dearer, so the route
-- stays with what the character has while that is not much worse.
local function PerPoint(r, at)
	local n, c = r.c - r.v + EFFORT, Chance(r, at)
	local p = n >= 0 and n / c or n * c
	if not r.known then p = p + math.abs(p) * 0.15 + 20 end
	return p
end

---------------------------------------------------------------------------
-- Where to go (0.19.0): who sells a recipe's plan and who trains a rank, from LevelData's
-- src and ranks, and the game's own map pin to it. The user asked for both on 2026-11-30.
---------------------------------------------------------------------------
local function Side()
	return ML.Call(UnitFactionGroup, "player") == "Horde" and "H" or "A"
end

local function ZoneName(map)
	local info = C_Map and ML.Call(C_Map.GetMapInfo, map)
	if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then return info.name end
	return "map " .. map
end

-- { name, map, x, y, zone } of one row of src or ranks
local function Place(p)
	return { name = p[1], map = p[2], x = p[3], y = p[4], zone = p[2] > 0 and ZoneName(p[2]) or nil }
end

-- The rows of a list this side can use, the ones in the zone the player stands in first.
local function Pick(list)
	local side = Side()
	local here = C_Map and ML.Call(C_Map.GetBestMapForUnit, "player")
	local near, far = {}, {}
	for _, p in ipairs(list or {}) do
		if p[5] == side or p[5] == "AH" then
			if here and p[2] == here then near[#near + 1] = p else far[#far + 1] = p end
		end
	end
	for _, p in ipairs(far) do near[#near + 1] = p end
	return near
end

local function Spot(p) return ("%s, %s %d, %d"):format(p.name, p.zone or "?", math.floor(p.x + 0.5), math.floor(p.y + 0.5)) end
L.Spot = Spot

-- Where a recipe that is not learned comes from: { text, place, fdb } (place only for a
-- vendor; fdb when the data is ForeverDB's, which has to be credited where it shows), or
-- nil when nothing is known.
L.CREDIT = "Data from ForeverDB.net (foreverdb.net)."
function L.Source(id)
	local s = ML.LevelData and ML.LevelData.src and ML.LevelData.src[id]
	if not s then return nil end
	local fdb = s.f == 1
	local v = Pick(s.v)
	if #v > 0 then
		local p = Place(v[1])
		local text = "Sold by " .. Spot(p)
		if v[2] then text = text .. " (also " .. Spot(Place(v[2])) .. ")" end
		return { text = text .. ".", place = p, fdb = fdb }
	end
	local side = Side()
	if s.q and (s.q[2] == side or s.q[2] == "AH") then
		-- "#96622": a quest ForeverDB knows by its number only
		local quest = s.q[1]:match("^#(%d+)$")
		return { text = quest and ("From quest %s (no name known yet)."):format(quest) or ("From the quest %s."):format(s.q[1]), fdb = fdb }
	end
	if s.d and s.d > 0 then return { text = ("Drops from %d kind%s of mob."):format(s.d, s.d > 1 and "s" or ""), fdb = fdb } end
	return nil
end

-- The rank a trainer has to teach for a recipe learned at this skill.
function L.RankFor(skill)
	if (skill or 0) < 150 then return "Journeyman" end
	if skill < 225 then return "Expert" end
	return "Artisan"
end

-- Where to train: the trainer named (one Methox Scribe read) when the list has him, else the
-- first of this side for that rank, the zone the player stands in first. A place or nil.
function L.Trainer(prof, rank, name)
	local ranks = ML.LevelData and ML.LevelData.ranks and ML.LevelData.ranks[prof]
	if not ranks then return nil end
	if name then
		for _, list in pairs(ranks) do
			for _, p in ipairs(list) do
				if p[1] == name and p[2] > 0 then return Place(p) end
			end
		end
	end
	for _, p in ipairs(Pick(ranks[rank])) do
		if p[2] > 0 then return Place(p) end
	end
	return nil
end

-- The world map, opened on the zone of the pin with the pin pinged, the way the game opens it
-- for its own waypoint (OpenMapToUserWaypoint, Blizzard_WorldMap); else on the zone alone.
-- Not in a fight: an addon showing a Blizzard panel then may be refused. The user asked to
-- see where to go on the map at once (2026-11-30).
function L.OpenMap(place)
	if InCombatLockdown and InCombatLockdown() then return end
	if not (_G.OpenMapToUserWaypoint or _G.OpenWorldMap) then
		local load = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn
		if load then pcall(load, "Blizzard_WorldMap") end
	end
	local ok, err
	if _G.OpenMapToUserWaypoint then
		ok, err = pcall(_G.OpenMapToUserWaypoint)
	elseif _G.OpenWorldMap then
		ok, err = pcall(_G.OpenWorldMap, place.map)
	else
		ok, err = false, "no OpenMapToUserWaypoint or OpenWorldMap"
	end
	if not ML.DB.probe.openMap or not ok then ML.DB.probe.openMap = ok and "opened" or tostring(err) end
	if not ok then ML.Log("open map: " .. tostring(err)) end
end

-- The game's own map pin, with the arrow at the edge of the screen. true when it was set.
function ML.Waypoint(place)
	if not (place and place.map and place.map > 0) then
		ML.Print("no place on the map is known for that.")
		return false
	end
	local M, S = C_Map, C_SuperTrack
	if not (M and M.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates) then
		ML.DB.probe.waypoint = "no C_Map.SetUserWaypoint or UiMapPoint"
		ML.Print("this client has no map pin an addon can set.")
		return false
	end
	if M.CanSetUserWaypointOnMap and ML.Call(M.CanSetUserWaypointOnMap, place.map) == false then
		ML.Print(("the game does not take a pin on that map (%s)."):format(place.zone or place.map))
		return false
	end
	local ok, err = pcall(function()
		M.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(place.map, place.x / 100, place.y / 100))
		if S and S.SetSuperTrackedUserWaypoint then S.SetSuperTrackedUserWaypoint(true) end
	end)
	if not ML.DB.probe.waypoint or not ok then ML.DB.probe.waypoint = ok and "set" or tostring(err) end
	if ok then
		ML.Print("map pin: " .. Spot(place) .. ".")
		L.OpenMap(place)
		return true
	end
	ML.Log("waypoint: " .. tostring(err))
	ML.Print("the game did not take the map pin (see /ledger status).")
	return false
end

local plans = {}
function L.Forget() plans = {} end

-- Leaves a recipe of a character out of its route, or lets it back in.
function L.Avoid(who, id, on)
	local DB = ML.DB
	if not (who and id) then return end
	DB.avoid = DB.avoid or {}
	DB.avoid[who] = DB.avoid[who] or {}
	DB.avoid[who][id] = on and true or nil
	if not next(DB.avoid[who]) then DB.avoid[who] = nil end
	plans = {}
end

-- A skill of the player's own choosing to end the route at (0.25.0: he needed Tailoring
-- 230 for Mooncloth and the route and its shopping ran to 300). nil for none.
function L.GoalOf(who, profName)
	local t = ML.DB.levelTo
	t = t and who and t[who]
	local n = t and tonumber(t[profName])
	return n and n >= 1 and math.floor(n) or nil
end

function L.Goal(who, profName, n)
	local DB = ML.DB
	if not (who and profName) then return end
	n = tonumber(n)
	n = n and n >= 1 and math.min(math.floor(n), TOP) or nil
	DB.levelTo = DB.levelTo or {}
	DB.levelTo[who] = DB.levelTo[who] or {}
	DB.levelTo[who][profName] = n
	if not next(DB.levelTo[who]) then DB.levelTo[who] = nil end
	plans = {}
end

-- The route of one profession of one character: from its skill to the cap of its rank,
-- or, at that cap, to the next one. nil when the profession was not read or has no
-- recipe the route knows about.
--   steps     { row, a, b, crafts, buy, mats, back } in order; a step with .cap is the
--             rank to train there instead. crafts is the average it takes, buy the number
--             to count on (the same when every craft gives a point)
--   blocked   the skill at which nothing known gives a point any more, or nil
function L.Plan(who, profName)
	L.ToolsChanged() -- forgets the routes when a tool came or went since they were made
	local key = who .. ":" .. profName
	if plans[key] ~= nil then return plans[key] or nil end
	plans[key] = false
	local rows, prof, avoided, lacking = Rows(who, profName)
	-- with every recipe avoided there is still a plan: one that says so and can bring them back
	if not rows or (#rows == 0 and #avoided == 0 and #lacking == 0) then return nil end
	local from, max = prof.skill or 0, prof.max or 0
	local to = max
	if from >= max then
		to = nil
		for _, cap in ipairs(CAPS) do
			if not to and cap.at > from then to = cap.at end
		end
		to = to or (from < TOP and TOP or from)
	end
	to = math.min(to, TOP)
	-- his own end for the route, when it still lies ahead; one that was reached is forgotten
	local usual, goal = to, L.GoalOf(who, profName)
	if goal and goal > from then
		to = math.min(goal, TOP)
	elseif goal then
		ML.DB.levelTo[who][profName] = nil
		goal = nil
	end

	local plan = { who = who, prof = profName, from = from, to = to, usual = usual, goal = goal, max = max, steps = {}, mats = 0, back = 0, avoided = avoided }
	-- the recipes left out for a tool not carried, per tool, counting only those that would
	-- give a point somewhere on this stretch (orange or yellow before grey, learned or
	-- learnable by then): 67 recipes ask a Runed Truesilver Rod, few of them matter now
	plan.lacking = {}
	local byTool = {}
	for _, r in ipairs(lacking or {}) do
		if r.g > from and (r.known or r.learn < to) then
			local t = byTool[r.tool]
			if not t then
				t = { tool = r.tool, names = {} }
				byTool[r.tool] = t
				plan.lacking[#plan.lacking + 1] = t
			end
			t.names[#t.names + 1] = r.name
		end
	end
	for _, t in ipairs(plan.lacking) do table.sort(t.names) end
	-- a trainer of the next rank whose list nobody read, while the skill already lets the
	-- character train there: going there first makes the route sure (and often cheaper)
	for _, r in ipairs(rows) do
		if r.far and r.g > from and not plan.visit then
			for _, cap in ipairs(CAPS) do
				if cap.rank == r.rank and from >= cap.skill then plan.visit = cap end
			end
		end
	end
	table.sort(plan.lacking, function(a, b) return a.tool < b.tool end)
	local s, current, step = from, nil, nil
	while s < to do
		for _, cap in ipairs(CAPS) do
			if cap.at == s and max <= s then
				plan.steps[#plan.steps + 1] = { cap = cap, at = s }
				step = nil
			end
		end
		-- the cheapest point among what is orange or yellow here; a green recipe only when
		-- there is nothing else. A "far" recipe, one no trainer that was read teaches, only
		-- when nothing sure is orange or yellow: the route must not rest on a guess while
		-- there is something he can learn where he stands.
		local best, bestCost, slow, slowCost, far, farCost
		for _, r in ipairs(rows) do
			if Usable(r, s) then
				local p = PerPoint(r, s)
				if Green(r, s) then
					if not r.far and (not slowCost or p < slowCost) then slow, slowCost = r, p end
				elseif r.far then
					if not farCost or p < farCost then far, farCost = r, p end
				elseif not bestCost or p < bestCost then
					best, bestCost = r, p
				end
			end
		end
		if not best then best, bestCost = far, farCost end
		if not best then best, bestCost = slow, slowCost end
		if not best then
			plan.blocked = s
			break
		end
		-- stay with the recipe of the step before while it is not much dearer, but not into
		-- its green when something else is not green
		if current and current ~= best and Usable(current, s) and (Green(best, s) or not Green(current, s)) and (best.far or not current.far) then
			local stay = PerPoint(current, s)
			if stay <= bestCost + math.abs(bestCost) * 0.25 + 50 then best = current end
		end
		local c = Chance(best, s)
		local n = 1 / c
		if not step or step.row ~= best then
			step = { row = best, a = s, b = s, crafts = 0, spread = 0, mats = 0, back = 0, sure = true }
			plan.steps[#plan.steps + 1] = step
		end
		step.b = s + 1
		step.crafts = step.crafts + n
		step.spread = step.spread + (1 - c) / (c * c) -- how far the number of crafts for this point strays
		if Green(best, s) then step.green = true end
		step.mats = step.mats + best.c * n
		step.back = step.back + best.v * n
		if n > 1.0001 then step.sure = false end -- yellow or green somewhere in it
		plan.mats = plan.mats + best.c * n
		plan.back = plan.back + best.v * n
		current = best
		s = s + 1
	end
	plan.reached = s
	-- the number of crafts to count on: the average, and for a stretch that is not sure
	-- one spread on top
	for _, st in ipairs(plan.steps) do
		if st.row then st.buy = Count(st.crafts + (st.sure and 0 or math.sqrt(st.spread))) end
	end
	-- at the end of the rank: the next one has to be trained before the skill goes on
	if not plan.blocked and to < TOP then
		for _, cap in ipairs(CAPS) do
			if cap.at == to and max <= to then plan.steps[#plan.steps + 1] = { cap = cap, at = to, last = true } end
		end
	end
	plans[key] = plan
	return plan
end

-- The first step that is something to make, and its place in the route.
function L.First(plan)
	for i, step in ipairs(plan.steps) do
		if step.row then return step, i end
	end
end

-- What follows a step, in a few words: the trainer for the next recipe, the rank to
-- train, the next recipe, or nothing.
function L.After(plan, index)
	local nxt = plan.steps[index + 1]
	if not nxt then
		if plan.blocked then return ("from %d nothing known gives a point"):format(plan.blocked) end
		return nil
	end
	if nxt.cap then return ("then train %s at %d"):format(nxt.cap.rank, nxt.at) end
	if not nxt.row.known then return ("then trainer at %d: %s"):format(math.max(nxt.row.learn, 1), nxt.row.name) end
	return ("then %s"):format(nxt.row.name)
end

-- What to buy for one step of a route (index) or for all of it (index nil). What the
-- character carries is used first, the materials and what was already made of them, and
-- no bag twice when the route has more steps. Per item: buy (left to buy), have (taken
-- from the bags), n (both), where the cheapest comes from and its price each; "bags" as
-- the source when nothing of it has to be bought. Auction house goods first.
function L.Shopping(plan, index)
	local mine = plan.who == ML.Me()
	local stock = mine and {} or nil
	local lines = {}
	local function Line(id)
		local line = lines[id]
		if not line then
			line = { id = id, buy = 0, have = 0, unit = 0, from = "bags" }
			lines[id] = line
		end
		return line
	end
	local back, crafts = 0, 0
	for i, step in ipairs(plan.steps) do
		if step.row and (not index or i == index) then
			local n = step.buy
			crafts = crafts + n
			back = back + step.row.v * n
			local needs = ML.Needs(plan.who, step.row.id, n, stock)
			if needs then
				for id, b in pairs(needs.buy) do
					local line = Line(id)
					line.buy, line.unit, line.from, line.guess = line.buy + b.n, b.unit, b.from, b.guess
				end
				for id, h in pairs(needs.have) do
					local line = Line(id)
					line.have = line.have + h
				end
			else
				-- nothing to hold against the bags: the plain amounts
				for id, b in pairs(step.row.buys or {}) do
					local line = Line(id)
					line.buy, line.unit, line.from, line.guess = line.buy + b.n * n, b.unit, b.from, b.guess
				end
			end
		end
	end
	local list, cost = {}, 0
	for _, line in pairs(lines) do
		line.buy = Count(line.buy)
		line.have = math.floor(line.have + 0.5)
		line.n = line.buy + line.have
		cost = cost + line.buy * line.unit
		if line.n > 0 then list[#list + 1] = line end
	end
	local function order(l) return l.buy == 0 and 2 or (l.from == "AH" and 0 or 1) end
	table.sort(list, function(a, b)
		if order(a) ~= order(b) then return order(a) < order(b) end
		if a.buy * a.unit ~= b.buy * b.unit then return a.buy * a.unit > b.buy * b.unit end
		return a.id < b.id
	end)
	return list, cost, back, crafts
end

-- Hands what is left to buy on the auction house to Auctionator's Shopping tab: exact
-- name and the amount. No highest price goes with it: this is for the skill, not for a
-- profit, so there is no ceiling to hold it to. The buying stays in Auctionator's window.
function L.Shop(list)
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		ML.Print("open the auction house first.")
		return false
	end
	local A = Auctionator and Auctionator.API and Auctionator.API.v1
	if not (A and A.MultiSearchAdvanced) then
		ML.Print("this Auctionator has no search to hand the list to.")
		return false
	end
	local terms, said = {}, {}
	for _, line in ipairs(list) do
		local name = ML.ItemName(line.id)
		if line.from == "AH" and line.buy > 0 and not name:find("^item %d+$") then
			terms[#terms + 1] = { searchString = name, isExact = true, quantity = line.buy }
			said[#said + 1] = line.buy .. " " .. name
		end
	end
	if #terms == 0 then
		ML.Print("nothing left to buy on the auction house for this.")
		return false
	end
	local ok, err = pcall(A.MultiSearchAdvanced, "MethoxLedger", terms)
	if ok then
		ML.Log("level shop: " .. table.concat(said, ", "))
		ML.Print("shopping for " .. table.concat(said, ", ") .. ".")
		return true
	end
	ML.Log("level shop failed: " .. tostring(err))
	ML.Print("Auctionator did not take the search (see /ledger status).")
	return false
end

-- The profession of this character a recipe belongs to, or nil.
function L.ProfOf(id)
	local char = ML.Me() and ML.DB.chars[ML.Me()]
	for name, prof in pairs(char and char.profs or {}) do
		if prof.recipes[id] then return name end
	end
end

-- This character's professions that have a route: the one whose window was open last
-- comes first, since that is the one being worked on.
function L.Profs()
	local me = ML.Me()
	local char = me and ML.DB.chars[me]
	local names = {}
	for name in pairs(char and char.profs or {}) do
		if L.Plan(me, name) then names[#names + 1] = name end
	end
	table.sort(names, function(a, b)
		local ta, tb = char.profs[a].at or 0, char.profs[b].at or 0
		if ta ~= tb then return ta > tb end
		return a < b
	end)
	return names
end
