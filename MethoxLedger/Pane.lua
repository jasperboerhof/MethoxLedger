-- Methox Ledger, inside the game's own profession window.
--
--   in the recipe list:    Seasoned Wolf Kabob          64c [#]     a mark on what pays
--   under the recipe:      [icon] VENDOR 64c /craft   12s 80c /min   7g 68s /hour
--                                 buy Lean Wolf Flank up to 1s 49c
--                          LEVEL  Minor Mana Potion  ~20  to 78
--                          then trainer at 80: Blackmouth Oil         [SHOP]
--
-- Gold pays with room, grey is thin, nothing when the recipe does not pay. Auctionator's
-- own "To Craft / Profit" line stays where it is; its profit is for selling on the auction
-- house, ours is for selling to a vendor.
--
-- Everything here touches Blizzard's frames, so every step is guarded: when this client
-- names something differently the line stays away and the reason goes into the quiet log.

local ML = MethoxLedger
local P = {}
ML.Pane = P

local Money = ML.Money

local GOLD = { 0.54, 0.39, 0.08, 0.16, 0.12, 0.03 }
local GREY = { 0.23, 0.24, 0.29, 0.10, 0.10, 0.13 }
local HEIGHT, WIDTH = 34, 318

local form, line, bags, lvl, box
local marks = {}
local failed = {}

local function Shade(t, c)
	t:SetColorTexture(1, 1, 1, 1)
	if CreateColor and pcall(t.SetGradient, t, "HORIZONTAL", CreateColor(c[1], c[2], c[3], 1), CreateColor(c[4], c[5], c[6], 1)) then return end
	t:SetColorTexture((c[1] + c[4]) / 2, (c[2] + c[5]) / 2, (c[3] + c[6]) / 2, 1)
end

-- Runs a step; a failure is written down once and never reaches the game's window.
local function Guard(name, fn)
	local ok, err = pcall(fn)
	if not ok and not failed[name] then
		failed[name] = true
		ML.Log("pane " .. name .. ": " .. tostring(err))
	end
end

local function BuildLine()
	line = CreateFrame("Frame", "MethoxLedgerPaneLine", form)
	line:SetSize(WIDTH, HEIGHT)
	line:SetFrameLevel(form:GetFrameLevel() + 20)
	local edge = line:CreateTexture(nil, "BACKGROUND", nil, -2)
	edge:SetPoint("TOPLEFT", -1, 1)
	edge:SetPoint("BOTTOMRIGHT", 1, -1)
	edge:SetColorTexture(0, 0, 0, 1)
	line.icon = line:CreateTexture(nil, "ARTWORK")
	line.icon:SetPoint("TOPLEFT")
	line.icon:SetSize(HEIGHT, HEIGHT)
	line.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	line.bg = line:CreateTexture(nil, "BACKGROUND")
	line.bg:SetPoint("TOPLEFT", HEIGHT + 1, 0)
	line.bg:SetPoint("BOTTOMRIGHT")
	line.top = line:CreateFontString(nil, "OVERLAY")
	line.top:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
	line.top:SetPoint("TOPLEFT", line.icon, "TOPRIGHT", 7, -4)
	line.top:SetTextColor(1, 0.96, 0.90)
	line.sub = line:CreateFontString(nil, "OVERLAY")
	line.sub:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
	line.sub:SetPoint("BOTTOMLEFT", line.icon, "BOTTOMRIGHT", 7, 4)
	line.sub:SetTextColor(0.90, 0.86, 0.76)
	line:Hide()

	-- a second, lower block: what the bags already hold of this recipe
	bags = CreateFrame("Frame", "MethoxLedgerPaneBags", form)
	bags:SetSize(WIDTH, HEIGHT)
	bags:SetFrameLevel(form:GetFrameLevel() + 20)
	local rim = bags:CreateTexture(nil, "BACKGROUND", nil, -2)
	rim:SetPoint("TOPLEFT", -1, 1)
	rim:SetPoint("BOTTOMRIGHT", 1, -1)
	rim:SetColorTexture(0, 0, 0, 1)
	bags.bg = bags:CreateTexture(nil, "BACKGROUND")
	bags.bg:SetAllPoints()
	bags.top = bags:CreateFontString(nil, "OVERLAY")
	bags.top:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
	bags.top:SetPoint("TOPLEFT", 7, -4)
	bags.top:SetTextColor(1, 0.96, 0.90)
	bags.sub = bags:CreateFontString(nil, "OVERLAY")
	bags.sub:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
	bags.sub:SetPoint("BOTTOMLEFT", 7, 4)
	bags.sub:SetTextColor(0.90, 0.86, 0.76)
	bags:Hide()

	-- a third block (0.9.0): the step of the levelling route this profession is at, whatever
	-- recipe is on show. Two short rows, like the others: the window is no wider.
	lvl = CreateFrame("Frame", "MethoxLedgerPaneLevel", form)
	lvl:SetSize(WIDTH, HEIGHT)
	lvl:SetFrameLevel(form:GetFrameLevel() + 20)
	local border = lvl:CreateTexture(nil, "BACKGROUND", nil, -2)
	border:SetPoint("TOPLEFT", -1, 1)
	border:SetPoint("BOTTOMRIGHT", 1, -1)
	border:SetColorTexture(0, 0, 0, 1)
	lvl.bg = lvl:CreateTexture(nil, "BACKGROUND")
	lvl.bg:SetAllPoints()
	lvl.top = lvl:CreateFontString(nil, "OVERLAY")
	lvl.top:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
	lvl.top:SetPoint("TOPLEFT", 7, -4)
	lvl.top:SetWidth(WIDTH - 14)
	lvl.top:SetJustifyH("LEFT")
	lvl.top:SetWordWrap(false)
	lvl.top:SetTextColor(1, 0.96, 0.90)
	lvl.sub = lvl:CreateFontString(nil, "OVERLAY")
	lvl.sub:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
	lvl.sub:SetPoint("BOTTOMLEFT", 7, 4)
	lvl.sub:SetWidth(WIDTH - 66)
	lvl.sub:SetJustifyH("LEFT")
	lvl.sub:SetWordWrap(false)
	lvl.sub:SetTextColor(0.90, 0.86, 0.76)
	-- hands what this step still needs from the auction house to Auctionator
	local shop = CreateFrame("Button", nil, lvl)
	shop:SetSize(46, 15)
	shop:SetPoint("BOTTOMRIGHT", -4, 3)
	local gold = shop:CreateTexture(nil, "BACKGROUND")
	gold:SetAllPoints()
	gold:SetColorTexture(0.95, 0.76, 0.31, 1)
	local word = shop:CreateFontString(nil, "OVERLAY")
	word:SetFont(STANDARD_TEXT_FONT, 9, "")
	word:SetPoint("CENTER")
	word:SetTextColor(0.09, 0.07, 0.04)
	word:SetText("SHOP")
	shop:SetScript("OnClick", function()
		if lvl.list and ML.Level then ML.Level.Shop(lvl.list) end
	end)
	lvl.shop = shop
	lvl:Hide()
end

local function Time(seconds)
	seconds = math.floor(seconds + 0.5)
	if seconds < 60 then return seconds .. " sec" end
	if seconds < 3600 then return ("%d min %d sec"):format(math.floor(seconds / 60), seconds % 60) end
	return ("%d h %d min"):format(math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

local function UpdateLine()
	if not line then return end
	local info = form.GetRecipeInfo and form:GetRecipeInfo()
	local id = ML.DB.pane and type(info) == "table" and info.recipeID
	local e = id and ML.Entry(id)
	-- under Auctionator's own line when that is up, else under the reagents
	local anchor, gap = form.Reagents, -12
	local above = _G.AuctionatorCraftingInfoProfessionsFrame
	if above and above:IsShown() and above:GetParent() == form then anchor, gap = above, -6 end

	if e then
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap)
		Shade(line.bg, e.thin and GREY or GOLD)
		line.icon:SetTexture(e.icon or ML.ItemIcon(e.item))
		local craft, hour = "VENDOR " .. Money(e.perCraft) .. " /craft", ML.MoneyShort(e.perHour) .. " /hour"
		line.top:SetText(craft .. "   " .. Money(e.perMin) .. " /min   " .. hour)
		if line.top:GetStringWidth() > WIDTH - HEIGHT - 14 then line.top:SetText(craft .. "   " .. hour) end -- too long: the hour says the same as the minute
		local first
		for _, b in ipairs(e.buys) do
			if b.from == "AH" then
				first = b
				break
			end
		end
		if first then
			line.sub:SetText(("buy %s up to %s%s"):format(ML.ItemName(first.id), Money(first.ceiling), e.thin and "  (thin)" or ""))
		else
			line.sub:SetText("every reagent comes from a vendor")
		end
		line:Show()
		anchor, gap = line, -4
	else
		line:Hide()
	end

	-- what the bags already hold of it, also for a recipe that does not pay when bought:
	-- what the crafted result brings, and how long the crafting takes
	local have = id and bags and ML.FromBags(id)
	if have then
		bags:ClearAllPoints()
		bags:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap)
		Shade(bags.bg, GOLD)
		-- two short rows: the window is about as wide as this block
		bags.top:SetText(("IN BAGS  %d craft%s   %s"):format(have.crafts, have.crafts > 1 and "s" or "", Time(have.seconds)))
		if have.pays and have.paid > 0 then
			-- what went in against what comes out
			local left = have.pays - have.paid
			bags.sub:SetText(("paid %s%s, vendor %s: %s"):format(have.sure and "" or "over ", ML.MoneyShort(have.paid), ML.MoneyShort(have.pays),
				left < 0 and ("|cffff5c4d" .. Money(left) .. "|r") or ("+" .. Money(left))))
		else
			bags.sub:SetText(have.pays and ("crafted, a vendor pays " .. Money(have.pays)) or "a vendor does not buy the result")
		end
		bags:Show()
		anchor, gap = bags, -4
	elseif bags then
		bags:Hide()
	end

	-- the levelling route of the profession on show: what to make now, and what comes after
	if not lvl then return end
	local Lv = ML.Level
	local prof = ML.DB.pane and id and Lv and Lv.ProfOf(id)
	local plan = prof and Lv.Plan(ML.Me(), prof)
	local step, index
	if plan then step, index = Lv.First(plan) end
	if not step then
		lvl:Hide()
		return
	end
	local row, n = step.row, step.buy
	lvl:ClearAllPoints()
	lvl:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap)
	Shade(lvl.bg, row.id == id and GOLD or GREY)
	local make = ("%s%d  to %d"):format(step.sure and "x" or "~", n, step.b)
	local cap = plan.steps[1] and plan.steps[1].cap
	if cap then
		-- at the cap of the rank no craft gives a point: the rank comes first (a capture of
		-- 2026-11-25 showed "Fire Oil ~16 to 160" at 150/150 with no word about Expert)
		lvl.top:SetText(("LEVEL  train %s first"):format(cap.rank))
		lvl.sub:SetText(("then %s  %s"):format(row.name, make))
	elseif row.known then
		lvl.top:SetText(("LEVEL  %s  %s"):format(row.name, make))
		lvl.sub:SetText(Lv.After(plan, index) or ("the route ends at " .. plan.to))
	else
		lvl.top:SetText(("LEVEL  trainer first: %s"):format(row.name))
		lvl.sub:SetText(("then make %s"):format(make))
	end
	local list = Lv.Shopping(plan, index)
	local buy = false
	for _, item in ipairs(list) do buy = buy or (item.from == "AH" and item.buy > 0) end
	lvl.list = list
	lvl.shop:SetShown(buy)
	lvl:Show()
end

-- A small block and the profit at the right end of each recipe in the list that pays.
local function Mark(row)
	local m = marks[row]
	if m then return m end
	m = {}
	m.square = row:CreateTexture(nil, "OVERLAY")
	m.square:SetSize(8, 8)
	m.square:SetPoint("RIGHT", -4, 0)
	m.text = row:CreateFontString(nil, "OVERLAY")
	m.text:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
	m.text:SetPoint("RIGHT", m.square, "LEFT", -4, 0)
	marks[row] = m
	return m
end

local function UpdateMarks()
	if not (box and box.ForEachFrame) then return end
	local now -- the recipe the levelling route of this profession is at: nil not looked up yet, false none
	box:ForEachFrame(function(row)
		local node = row.GetElementData and row:GetElementData()
		local data = node and node.GetData and node:GetData()
		local id = type(data) == "table" and type(data.recipeInfo) == "table" and data.recipeInfo.recipeID
		local e = ML.DB.pane and id and ML.Entry(id)
		if now == nil and id and ML.DB.pane and ML.Level then
			local prof = ML.Level.ProfOf(id)
			local plan = prof and ML.Level.Plan(ML.Me(), prof)
			local step = plan and ML.Level.First(plan)
			now = step and step.row.id or false
		end
		if id and id == now then
			-- the step to make now: a gold block and the word, before the profit when it pays too
			local m = Mark(row)
			m.square:SetColorTexture(0.95, 0.76, 0.31, 1)
			m.text:SetText(e and ("level  " .. Money(e.profit)) or "level")
			m.square:Show()
			m.text:Show()
		elseif e then
			local m = Mark(row)
			if e.thin then m.square:SetColorTexture(0.48, 0.49, 0.55, 1) else m.square:SetColorTexture(0.95, 0.76, 0.31, 1) end
			m.text:SetText(Money(e.profit))
			m.square:Show()
			m.text:Show()
		elseif marks[row] then
			marks[row].square:Hide()
			marks[row].text:Hide()
		end
	end)
end

function P.Refresh()
	if not form then return end
	Guard("line", UpdateLine)
	Guard("marks", UpdateMarks)
end

-- Called whenever the profession window may have come into being; does its work once.
function P.Hook()
	if form then return end
	local page = _G.ProfessionsFrame and ProfessionsFrame.CraftingPage
	if not (page and page.SchematicForm) then return end
	form = page.SchematicForm
	Guard("build", BuildLine)
	Guard("hook form", function()
		-- a frame later, so Auctionator has placed its own line first
		hooksecurefunc(form, "Init", function() C_Timer.After(0, P.Refresh) end)
	end)
	Guard("hook list", function()
		box = page.RecipeList and page.RecipeList.ScrollBox
		if not box then error("no RecipeList.ScrollBox") end
		if type(box.Update) == "function" then
			hooksecurefunc(box, "Update", function() Guard("marks", UpdateMarks) end)
		elseif box.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event then
			box:RegisterCallback(ScrollBoxListMixin.Event.OnDataRangeChanged, function() Guard("marks", UpdateMarks) end, P)
		else
			error("the list has no Update to follow")
		end
	end)
	ML.Log("pane hooked" .. (line and "" or ", without a line") .. (box and "" or ", without marks"))
	P.Refresh()
end
