-- Methox Ledger, the list (/ledger).
--
--   LEDGER  ALL  AYLA  BRAM                                prices 47 min old   x
--   [icon] Simple Poultice    AYLA  2g 52s /hour   [icon] Simple Poultice x3
--   [icon] Rough Dynamite     BRAM  1g 10s /hour   MAKE [-] 50 [+]  2 min 30 sec  [SHOP ON AH]
--   THIN: LESS THAN 20% UNDER THE CEILING          [i] 50 Spider Ichor      AH, up to 37c
--   [icon] Blood Sausage      AYLA     41s /hour   [i] 50 Mild Spices         vendor, 2c
--   NOT LEARNED YET                                COST        VENDOR PAYS    PROFIT
--   [icon] Hot Wolf Ribs      AYLA    +77c /craft  31s 50c     42s 0c         10s 50c
--   ROUND  +12g 36s 27c  since 19 Nov                                        DETAILS
--
-- VENDOR and AH are the same list with another buyer (0.10.0): what a vendor pays at
-- once, or what the result would bring on the auction house at the lowest price listed,
-- less the house's 5%. A listing is not a sale, and the right side says so.
--
-- LEVEL, the third word in the header (0.9.0), turns the same block into the route to
-- level one of this character's professions:
--
--   LEDGER  VENDOR  AH  LEVEL | ALCHEMY  BLACKSMITHING        prices 2 min old   x
--   [icon] Minor Mana Potion      60-78  ~20      [icon] Minor Mana Potion  about x20
--   [icon] Elixir of Minor Fortitude 78-80  x2    THIS STEP  TO 150      OPEN  [SHOP ON AH]
--   AT 80: TRAINER, BLACKMOUTH OIL  2s 25c        [i] 20 Mageroyal            AH 17s 0c
--   [icon] Blackmouth Oil         80-93  ~21      [i] 6 Empty Vial (have 14)  vendor, 24c
--   AT 150: TRAIN EXPERT (FROM SKILL 125)         COST        VENDOR PAYS    NET COST
--
-- One number per recipe: what an hour of casting it leaves. Two states: gold pays with
-- room, grey pays on paper but a reagent is less than 20% under its ceiling. A bare
-- block, no frame; it stands still. (Chosen from three redesigns, variant A.)

local ML = MethoxLedger
local W = {}
ML.Window = W

local Money, Short = ML.Money, ML.MoneyShort

local LINE, GAP = 20, 2
-- 820 by 576 since 0.15.0 (it was 700 by 444, 17 rows): the user asked for a bigger window
-- when the WATCH view was drawn, and a capture showed the round's second line running
-- into its button and 17 of 57 rows. Everything below is counted from these three; the
-- corner still drags the scale for whoever finds it too big.
local LEFT, RIGHT = 360, 460
local HEAD = 24
local ROWS = 23
local LIST_TOP = HEAD + 6
local HINT = 16           -- one small line under the list, only when there is something to say
local BAND, MORE = 24, 20 -- the round: one line, and a second one while its details are open
local HEIGHT = LIST_TOP + ROWS * (LINE + GAP) + HINT + BAND
local PAD = 14            -- around the recipe on the right
local WIDE = RIGHT - 2 * PAD
local DETAIL = HEIGHT - HEAD - 12 - BAND - 10 -- how tall the right side is
local SHOP, SHOP_TOP, SHOP_STEP = 10, 82, 22

local GOLD = { 0.54, 0.39, 0.08, 0.16, 0.12, 0.03 }
local GREY = { 0.23, 0.24, 0.29, 0.10, 0.10, 0.13 }
local DIM = { 0.11, 0.11, 0.14, 0.08, 0.08, 0.10 }

local frame
local rows, whoTabs, shop = {}, {}, {}
local items = {}   -- what the list shows: { entry = e } or { label = "..." }
local offset = 0
local picked       -- "who:recipe id" of the row shown on the right
local levelPicked  -- LEVEL view: the recipe id of the step the user clicked, nil to follow the route
local watchPicked  -- WATCH view: the item on the right
local coolPicked   -- COOLDOWNS view: "who:recipe id" on the right
local WATCH_LONG = 1800 -- seconds watched before an item's number is said: under that it is too little to go by
local TRAIL_BARS, TRAIL_TALL = 40, 44 -- the readings on the right of the WATCH view: how many bars, how tall
local LEVEL_SHOP = 12 -- the LEVEL view lists this many materials, the profit view SHOP of them

local TIMES = { 1, 10, 20, 50 }

local function Shade(t, dir, c)
	t:SetColorTexture(1, 1, 1, 1)
	if CreateColor and pcall(t.SetGradient, t, dir, CreateColor(c[1], c[2], c[3], 1), CreateColor(c[4], c[5], c[6], 1)) then return end
	t:SetColorTexture((c[1] + c[4]) / 2, (c[2] + c[5]) / 2, (c[3] + c[6]) / 2, 1)
end

local function Font(parent, size, outline)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	fs:SetFont(STANDARD_TEXT_FONT, size, outline and "OUTLINE" or "")
	fs:SetTextColor(1, 0.96, 0.90)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	return fs
end

-- A block to click: gold when it is on, dark when it is not.
local function Chip(parent, text, onClick, height)
	local b = CreateFrame("Button", nil, parent)
	b.bg = b:CreateTexture(nil, "BACKGROUND")
	b.bg:SetAllPoints()
	b.text = Font(b, 10)
	b.text:SetPoint("CENTER")
	b.text:SetText(text)
	b:SetSize(math.floor(b.text:GetStringWidth() + 18.5), height or 18)
	b:SetScript("OnClick", onClick)
	function b:On(on)
		if on then
			self.bg:SetColorTexture(0.95, 0.76, 0.31, 1)
			self.text:SetTextColor(0.09, 0.07, 0.04)
		else
			self.bg:SetColorTexture(0.11, 0.12, 0.15, 1)
			self.text:SetTextColor(0.72, 0.70, 0.64)
		end
	end
	b:On(false)
	return b
end

-- A word to click: dim, and light with a gold line under it when it is the chosen one.
local function Tab(parent, text, onClick)
	local b = CreateFrame("Button", nil, parent)
	b.text = Font(b, 10)
	b.text:SetPoint("CENTER", 0, 1)
	b.line = b:CreateTexture(nil, "ARTWORK")
	b.line:SetPoint("BOTTOMLEFT")
	b.line:SetPoint("BOTTOMRIGHT")
	b.line:SetHeight(2)
	b.line:SetColorTexture(0.95, 0.76, 0.31, 1)
	function b:Say(label)
		self.text:SetText(label)
		self:SetSize(math.floor(self.text:GetStringWidth() + 2.5), 18)
	end
	function b:On(on)
		self.on = on and true or false
		self.line:SetShown(self.on)
		if self.on then self.text:SetTextColor(1, 0.96, 0.90) else self.text:SetTextColor(0.62, 0.60, 0.55) end
	end
	b:SetScript("OnClick", onClick)
	b:SetScript("OnEnter", function(self)
		if not self.on then self.text:SetTextColor(0.90, 0.87, 0.80) end
	end)
	b:SetScript("OnLeave", function(self) self:On(self.on) end)
	b:Say(text)
	b:On(false)
	return b
end

local function First(name) return (name:match("^(%S+)") or name):upper() end

-- The LEVEL view's tabs are professions; the long names in fewer letters, so five fit.
local PROF_WORD = { Blacksmithing = "SMITHING", Leatherworking = "LEATHER", Engineering = "ENGINEER", Enchanting = "ENCHANT", Jewelcrafting = "JEWELS", Inscription = "INSCRIBE" }

-- ALL, then one word per character the addon knows, this one first; as many as fit.
local function WhoTabs()
	local level, watch = ML.DB.view == "level", ML.DB.view == "watch"
	local options, zone = {}, nil
	if ML.DB.view == "cool" then
		-- every character at once: no words to choose from
	elseif watch then
		-- the auction houses the watch has read, the one read last first
		local w = ML.Watch(ML.DB.watchZone)
		zone = w.zone
		for _, z in ipairs(w.zones) do options[#options + 1] = { key = z.name, label = z.name:upper() } end
	elseif level then
		-- this character's professions, the one read last first; a long name gets a shorter word
		for _, name in ipairs(ML.Level.Profs()) do options[#options + 1] = { key = name, label = PROF_WORD[name] or name:upper() } end
	else
		options[1] = { key = "all", label = "ALL" }
		for _, name in ipairs(ML.Names()) do options[#options + 1] = { key = name, label = First(name) } end
	end
	local x = frame.tabsAt
	for i, option in ipairs(options) do
		local tab = whoTabs[i]
		if not tab then
			tab = Tab(frame.head, option.label, function(self)
				if ML.DB.view == "watch" then
					ML.DB.watchZone = self.key
				elseif ML.DB.view == "level" then
					ML.DB.levelProf = self.key
					levelPicked = nil
				else
					ML.DB.who = self.key
				end
				offset = 0
				W.Refresh()
			end)
			whoTabs[i] = tab
		end
		tab.key = option.key
		tab:Say(option.label)
		tab:ClearAllPoints()
		if x + tab:GetWidth() > LEFT + RIGHT - (level and 150 or 200) then -- the right end is for the age of the prices
			tab:Hide()
		else
			tab:SetPoint("LEFT", frame.head, "LEFT", x, 0)
			tab:Show()
			x = x + tab:GetWidth() + 12
		end
		tab:On(option.key == (watch and zone or level and ML.DB.levelProf or ML.DB.who))
	end
	for i = #options + 1, #whoTabs do whoTabs[i]:Hide() end
end

local function Key(e) return e.who .. ":" .. e.id end

local function Count(n) return math.ceil(n - 0.0001) end

local function Duration(seconds)
	seconds = math.floor(seconds + 0.5)
	if seconds < 60 then return seconds .. " sec" end
	if seconds < 3600 then return ("%d min %d sec"):format(math.floor(seconds / 60), seconds % 60) end
	return ("%d h %d min"):format(math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

-- Shift-click, the game's own way: the item goes to whatever takes a link at that moment
-- (the chat line, the auction house's search box, Auctionator's Shopping tab, which
-- searches it at once). True when the click was a link click, so it does nothing else.
local function Insert(id)
	if not id then return false end
	local get = C_Item and C_Item.GetItemInfo or GetItemInfo
	local ok, _, link = pcall(get, id)
	if not (ok and type(link) == "string") then
		ML.Print("the game has not loaded that item yet; try again in a moment.")
		return true
	end
	-- one call only: Auctionator listens on this function, and a second call would search twice
	if ChatFrameUtil and ChatFrameUtil.InsertLink then
		pcall(ChatFrameUtil.InsertLink, link)
	elseif ChatEdit_InsertLink then
		pcall(ChatEdit_InsertLink, link)
	end
	return true
end

-- The amount to make walks over 1, 10, 20 and 50.
local function Step(by)
	-- the next step under or over where it stands, which after MAX can be any number
	if frame.detail then frame.detail.count:ClearFocus() frame.detail.goal:ClearFocus() end -- a number being typed is done
	local n, to = ML.DB.times, nil
	for _, step in ipairs(TIMES) do
		if by < 0 and step < n then to = step end
		if by > 0 and step > n and not to then to = step end
	end
	ML.DB.times = to or n
	frame.maxed = nil
	W.Refresh()
	W.Follow()
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------
local function NewRow(i)
	local r = CreateFrame("Button", nil, frame)
	r:SetSize(LEFT - 20, LINE)
	r:SetPoint("TOPLEFT", 10, -(LIST_TOP + (i - 1) * (LINE + GAP)))
	r.icon = r:CreateTexture(nil, "ARTWORK")
	r.icon:SetPoint("TOPLEFT")
	r.icon:SetSize(LINE, LINE)
	r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	r.bg = r:CreateTexture(nil, "BACKGROUND")
	r.bg:SetPoint("TOPLEFT", LINE + 1, 0)
	r.bg:SetPoint("BOTTOMRIGHT")
	r.value = Font(r, 11, true)
	r.value:SetPoint("RIGHT", -7, 0)
	r.value:SetJustifyH("RIGHT")
	r.who = Font(r, 9, true)
	r.who:SetPoint("RIGHT", r.value, "LEFT", -8, 0)
	r.who:SetTextColor(0.85, 0.81, 0.68)
	r.name = Font(r, 11, true)
	r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
	r.name:SetPoint("RIGHT", r.who, "LEFT", -6, 0)
	-- the COOLDOWNS view's small bar left of the time: how far the cooldown has run
	r.meter = CreateFrame("Frame", nil, r)
	r.meter:SetSize(64, 6)
	r.meter:SetPoint("RIGHT", r, "RIGHT", -64, 0)
	r.meter.back = r.meter:CreateTexture(nil, "ARTWORK")
	r.meter.back:SetAllPoints()
	r.meter.back:SetColorTexture(0.05, 0.055, 0.07, 1)
	r.meter.fill = r.meter:CreateTexture(nil, "OVERLAY")
	r.meter.fill:SetPoint("TOPLEFT")
	r.meter.fill:SetPoint("BOTTOMLEFT")
	r.meter:Hide()
	r.label = Font(r, 9)
	r.label:SetPoint("BOTTOMLEFT", 0, 3)
	r.label:SetTextColor(0.56, 0.54, 0.49)
	-- the picked row: a thin light edge around the bar
	r.edge = {}
	for n, p in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local t = r:CreateTexture(nil, "OVERLAY")
		t:SetColorTexture(1, 0.91, 0.66, 1)
		t:SetPoint(p[1], r.bg, p[1])
		t:SetPoint(p[2], r.bg, p[2])
		if n <= 2 then t:SetHeight(1) else t:SetWidth(1) end
		r.edge[n] = t
	end
	local hover = r:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints(r.bg)
	hover:SetColorTexture(1, 1, 1, 0.10)
	-- a blue line of the route (a trainer, a rank) with a place: a click puts it on the map
	r:SetScript("OnEnter", function(self)
		if self.tip then
			-- a grey line that says more on hover (0.20.0: the recipes a tool not carried left out)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine("Methox Ledger")
			for i, line in ipairs(self.tip) do GameTooltip:AddLine(line, i == 1 and 1 or 0.7, i == 1 and 1 or 0.7, i == 1 and 1 or 0.7, true) end
			GameTooltip:Show()
			return
		end
		if not self.mapTo then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Methox Ledger")
		GameTooltip:AddLine("Click: a map pin on " .. ML.Level.Spot(self.mapTo) .. ".", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	r:SetScript("OnLeave", function() GameTooltip:Hide() end)
	r:SetScript("OnClick", function(self)
		if self.mapTo then
			ML.Waypoint(self.mapTo)
		elseif self.back then
			-- an avoided recipe: back into the route
			ML.Level.Avoid(ML.Me(), self.back, false)
			W.Refresh()
		elseif self.pick then
			if IsModifiedClick("CHATLINK") and Insert(self.item) then return end
			levelPicked = self.pick
			W.Refresh()
		elseif self.entry then
			if IsModifiedClick("CHATLINK") and Insert(self.entry.item) then return end
			picked = Key(self.entry)
			W.Refresh()
		elseif self.watch then
			if IsModifiedClick("CHATLINK") and Insert(self.watch) then return end
			watchPicked = self.watch
			W.Refresh()
		elseif self.cool then
			if IsModifiedClick("CHATLINK") and Insert(self.item) then return end
			coolPicked = self.cool
			W.Refresh()
		end
	end)
	rows[i] = r
	return r
end

local function Build()
	local DB = ML.DB
	frame = CreateFrame("Frame", "MethoxLedgerWindow", UIParent)
	frame:SetSize(LEFT + RIGHT, HEIGHT)
	frame:SetFrameStrata("HIGH")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:EnableMouseWheel(true)
	frame:Hide()
	if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = "MethoxLedgerWindow" end -- Escape closes it

	local block = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
	block:SetAllPoints()
	block:SetColorTexture(0.05, 0.055, 0.07, 1)

	-- the round: real money, counted while the auction house or a merchant is open. One
	-- line; DETAILS opens a second one and the window grows by that much.
	local band = CreateFrame("Frame", nil, frame)
	band:SetPoint("BOTTOMLEFT")
	band:SetPoint("BOTTOMRIGHT")
	band:SetHeight(BAND)
	frame.band = band
	local ground = band:CreateTexture(nil, "BACKGROUND")
	ground:SetAllPoints()
	ground:SetColorTexture(0.03, 0.033, 0.045, 1)
	local cap = Font(band, 9)
	cap:SetPoint("TOPLEFT", 10, -8)
	cap:SetText("ROUND")
	cap:SetTextColor(0.56, 0.54, 0.49)
	frame.net = Font(band, 12, true)
	frame.net:SetPoint("LEFT", cap, "RIGHT", 8, 0)
	frame.since = Font(band, 10)
	frame.since:SetPoint("LEFT", frame.net, "RIGHT", 10, 0)
	frame.since:SetTextColor(0.62, 0.60, 0.55)
	frame.more = Tab(band, "DETAILS", function()
		DB.details = not DB.details
		W.Refresh()
	end)
	frame.more:SetPoint("TOPRIGHT", -24, -3)
	-- each part hangs on the one before it, so a long figure pushes the next one along
	frame.parts = {}
	for i = 1, 4 do
		local part = Font(band, 10)
		part:SetTextColor(0.79, 0.76, 0.68)
		if i == 1 then
			part:SetPoint("TOPLEFT", 10, -(BAND + 3))
		else
			part:SetPoint("LEFT", frame.parts[i - 1], "RIGHT", 16, 0)
		end
		frame.parts[i] = part
	end
	local again
	again = Tab(band, "NEW ROUND", function()
		-- a second click within three seconds, so a slip does not wipe the count
		if again.armed and GetTime() - again.armed < 3 then
			again.armed = nil
			again:Say("NEW ROUND")
			ML.NewRound()
		else
			again.armed = GetTime()
			again:Say("SURE?")
			C_Timer.After(3, function()
				if again.armed then
					again.armed = nil
					again:Say("NEW ROUND")
				end
			end)
		end
	end)
	again:SetPoint("TOPRIGHT", -24, -BAND)
	frame.again = again

	local right = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
	right:SetPoint("TOPLEFT", LEFT, -HEAD)
	right:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT")
	right:SetColorTexture(0.08, 0.085, 0.105, 1)

	-- header: drag it to move the list
	local head = CreateFrame("Frame", nil, frame)
	head:SetPoint("TOPLEFT")
	head:SetPoint("TOPRIGHT")
	head:SetHeight(HEAD)
	head:EnableMouse(true)
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnDragStart", function() frame:StartMoving() end)
	head:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		DB.point = { "TOPLEFT", "BOTTOMLEFT", math.floor(frame:GetLeft() + 0.5), math.floor(frame:GetTop() + 0.5) }
		W.Place()
	end)
	frame.head = head
	local title = Font(head, 12, true)
	title:SetPoint("LEFT", 10, 0)
	title:SetTextColor(0.95, 0.76, 0.31)
	title:SetText("LEDGER")
	-- what the block shows: what pays at a vendor, what would pay on the auction house,
	-- or the route to level a profession
	frame.modes = {}
	local at = math.floor(10 + title:GetStringWidth() + 16.5)
	for _, mode in ipairs({ { "profit", "VENDOR" }, { "ah", "AH" }, { "de", "DE" }, { "level", "LEVEL" }, { "watch", "WATCH" }, { "cool", "COOLDOWNS" } }) do
		local tab = Tab(head, mode[2], function()
			DB.view = mode[1]
			offset = 0
			W.Refresh()
		end)
		tab:SetPoint("LEFT", head, "LEFT", at, 0)
		at = at + tab:GetWidth() + 12
		frame.modes[mode[1]] = tab
	end
	local divide = head:CreateTexture(nil, "ARTWORK")
	divide:SetSize(1, 12)
	divide:SetPoint("LEFT", head, "LEFT", at, 0)
	divide:SetColorTexture(0.30, 0.30, 0.35, 1)
	frame.tabsAt = at + 13 -- the characters (or the professions) follow; see WhoTabs
	local close = CreateFrame("Button", nil, head)
	close:SetSize(HEAD, HEAD)
	close:SetPoint("RIGHT")
	local x = Font(close, 12, true)
	x:SetPoint("CENTER")
	x:SetText("x")
	x:SetTextColor(0.72, 0.70, 0.64)
	close:SetScript("OnClick", function() frame:Hide() end)
	frame.scan = Font(head, 10)
	frame.scan:SetPoint("RIGHT", close, "LEFT", -4, 0)
	frame.scan:SetTextColor(0.62, 0.60, 0.55)

	for i = 1, ROWS do NewRow(i) end
	frame:SetScript("OnMouseWheel", function(_, delta)
		local last = math.max(0, #items - ROWS)
		local to = math.max(0, math.min(last, offset - delta * 3))
		if to ~= offset then
			offset = to
			W.Refresh()
		end
	end)
	frame.empty = Font(frame, 11)
	frame.empty:SetPoint("TOPLEFT", 12, -(LIST_TOP + 30))
	frame.empty:SetWidth(LEFT - 24)
	frame.empty:SetWordWrap(true)
	frame.empty:SetSpacing(3)
	frame.empty:SetTextColor(0.72, 0.70, 0.64)
	frame.hint = Font(frame, 9)
	frame.hint:SetPoint("BOTTOMLEFT", band, "TOPLEFT", 10, 5)
	frame.hint:SetWidth(LEFT - 20)
	frame.hint:SetTextColor(0.56, 0.54, 0.49)
	-- the WATCH view: the list filled by the rule of /ledger watch best, without the chat
	frame.pick = Chip(frame, "PICK FOR ME", function()
		ML.WatchBest()
		W.Refresh()
	end, 20)
	frame.pick:Hide()
	frame.pick:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		GameTooltip:AddLine("Picks the items to watch from what this character can make: what a transmute you know makes, then what stacks and gives most back on its materials on the auction house.", 1, 1, 1, true)
		GameTooltip:AddLine("It goes by the last full scan, and says in the chat what it chose. What you added yourself stays; the list then stands until you click this again.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	frame.pick:SetScript("OnLeave", function() GameTooltip:Hide() end)
	-- an item shift-clicked while the WATCH view is on show goes onto the watch: the game
	-- hands every such link to this function, whoever takes it
	local function Linked(link)
		if not (frame:IsShown() and ML.DB.view == "watch" and type(link) == "string") then return end
		local id = tonumber(link:match("item:(%d+)"))
		if not id or (frame.linkedAt and GetTime() - frame.linkedAt < 0.3) then return end
		frame.linkedAt = GetTime()
		ML.WatchAdd(id)
		watchPicked = id
		W.Refresh()
	end
	if type(hooksecurefunc) == "function" then
		if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then pcall(hooksecurefunc, ChatFrameUtil, "InsertLink", Linked) end
		if type(ChatEdit_InsertLink) == "function" then pcall(hooksecurefunc, "ChatEdit_InsertLink", Linked) end
	end

	-- the bottom right corner: drag it to make the whole list bigger or smaller
	local grip = CreateFrame("Button", nil, frame)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT")
	grip:SetFrameLevel(frame:GetFrameLevel() + 10)
	local corner = grip:CreateTexture(nil, "ARTWORK")
	corner:SetSize(8, 8)
	corner:SetPoint("BOTTOMRIGHT", -2, 2)
	corner:SetColorTexture(0.56, 0.54, 0.49, 1)
	local lit = grip:CreateTexture(nil, "HIGHLIGHT")
	lit:SetAllPoints(corner)
	lit:SetColorTexture(0.95, 0.76, 0.31, 1)
	grip:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Drag to make the list bigger or smaller.", 1, 1, 1)
		GameTooltip:Show()
	end)
	grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
	grip:SetScript("OnMouseDown", function()
		local ui = UIParent:GetEffectiveScale()
		local cx0, cy0 = GetCursorPosition()
		local s = frame:GetScale()
		if not (frame:GetLeft() and frame:GetTop()) then return end
		-- the top left corner and the cursor, both in the screen's own units
		local at = { scale = s, left = frame:GetLeft() * s, top = frame:GetTop() * s, x = cx0 / ui, y = cy0 / ui }
		grip.at = at
		grip:SetScript("OnUpdate", function()
			local cx, cy = GetCursorPosition()
			cx, cy = cx / ui, cy / ui
			local ratio = math.max((cx - at.left) / (at.x - at.left), (at.top - cy) / (at.top - at.y))
			local to = math.max(0.6, math.min(2, at.scale * ratio))
			at.to = to
			frame:SetScale(to)
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", at.left / to, at.top / to)
		end)
	end)
	grip:SetScript("OnMouseUp", function()
		grip:SetScript("OnUpdate", nil)
		local at = grip.at
		grip.at = nil
		if at and at.to then
			DB.scale = at.to
			DB.point = { "TOPLEFT", "BOTTOMLEFT", at.left / at.to, at.top / at.to }
			W.Place()
		end
	end)

	-- the right side: one recipe, how many to make, what to buy, what it leaves
	local d = CreateFrame("Frame", nil, frame)
	d:SetPoint("TOPLEFT", LEFT + PAD, -(HEAD + 12))
	d:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT", -PAD, 10)
	frame.detail = d
	d.icon = d:CreateTexture(nil, "ARTWORK")
	d.icon:SetPoint("TOPLEFT")
	d.icon:SetSize(36, 36)
	d.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	-- The game's own tooltip of what the recipe makes, on the icon (asked 2026-11-26), and
	-- shift-click as on the lines. A recipe that makes no item shows its spell.
	local over = CreateFrame("Frame", nil, d)
	over:SetAllPoints(d.icon)
	over:EnableMouse(true)
	over:SetScript("OnEnter", function(self)
		local tip = d.tip
		if not tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if tip.item and pcall(GameTooltip.SetItemByID, GameTooltip, tip.item) then
			GameTooltip:AddLine("Shift-click: to the chat or the auction house search.", 0.7, 0.7, 0.7)
			GameTooltip:Show()
		elseif tip.spell and pcall(GameTooltip.SetSpellByID, GameTooltip, tip.spell) then
			GameTooltip:Show()
		else
			GameTooltip:Hide()
		end
	end)
	over:SetScript("OnLeave", function() GameTooltip:Hide() end)
	over:SetScript("OnMouseUp", function()
		if d.tip and d.tip.item and IsModifiedClick("CHATLINK") then Insert(d.tip.item) end
	end)
	d.title = Font(d, 15, true)
	d.title:SetPoint("LEFT", d.icon, "RIGHT", 10, 0)
	d.title:SetWidth(WIDE - 46)

	local bar = CreateFrame("Frame", nil, d)
	bar:SetPoint("TOPLEFT", 0, -48)
	bar:SetPoint("TOPRIGHT", 0, -48)
	bar:SetHeight(22)
	d.bar = bar
	local make = Font(bar, 9)
	d.make = make
	make:SetPoint("LEFT")
	make:SetText("MAKE")
	make:SetTextColor(0.56, 0.54, 0.49)
	local stepper = CreateFrame("Frame", nil, bar)
	d.stepper = stepper
	stepper:SetSize(22 + 34 + 22, 22)
	stepper:SetPoint("LEFT", make, "RIGHT", 8, 0)
	local under = stepper:CreateTexture(nil, "BACKGROUND")
	under:SetAllPoints()
	under:SetColorTexture(0.105, 0.11, 0.137, 1)
	-- The amount. The steps walk over 1, 10, 20 and 50; any other number is typed into it
	-- (the user asked to set it himself, to decide how many to buy; 2026-11-26). It counts
	-- while it is typed, since a box keeps the keyboard until Enter and a click on SHOP ON
	-- AH must not go by the old number. Escape puts back what stood there.
	local function Take(self)
		local typed = tonumber(self:GetText())
		if not typed or typed < 1 then return end
		typed = math.floor(typed)
		if typed == ML.DB.times then return end
		ML.DB.times = typed
		frame.maxed = nil
		W.Refresh()
		W.Follow()
	end
	local count = CreateFrame("EditBox", nil, stepper)
	count:SetSize(34, 22)
	count:SetPoint("CENTER")
	count:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
	count:SetTextColor(1, 0.96, 0.90)
	count:SetJustifyH("CENTER")
	count:SetAutoFocus(false)
	count:SetNumeric(true)
	count:SetMaxLetters(4)
	count:SetScript("OnEditFocusGained", function(self)
		self.before = ML.DB.times
		self:HighlightText()
	end)
	count:SetScript("OnTextChanged", function(self, user)
		if user then Take(self) end -- not when the list itself writes the number
	end)
	count:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	count:SetScript("OnEscapePressed", function(self)
		local before = self.before
		self:ClearFocus()
		if before and before ~= ML.DB.times then
			ML.DB.times = before
			frame.maxed = nil
			W.Refresh()
			W.Follow()
		end
	end)
	count:SetScript("OnEditFocusLost", function(self)
		self.before = nil
		self:HighlightText(0, 0)
		self:SetText(tostring(ML.DB.times)) -- an empty box or a 0 goes back to the amount
	end)
	count:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		GameTooltip:AddLine("Click and type any amount. Enter when done, Escape for what stood there.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	count:SetScript("OnLeave", function() GameTooltip:Hide() end)
	d.count = count
	for _, side in ipairs({ { "less", "LEFT", "-", -1 }, { "more", "RIGHT", "+", 1 } }) do
		local b = CreateFrame("Button", nil, stepper)
		b:SetSize(22, 22)
		b:SetPoint(side[2])
		b.text = Font(b, 13, true)
		b.text:SetPoint("CENTER", 0, 1)
		b.text:SetText(side[3])
		local hover = b:CreateTexture(nil, "HIGHLIGHT")
		hover:SetAllPoints()
		hover:SetColorTexture(1, 1, 1, 0.10)
		b:SetScript("OnClick", function() Step(side[4]) end)
		d[side[1]] = b
	end
	-- The most the gold in the purse buys, at what is listed now (0.8.0).
	d.max = Chip(bar, "MAX", function() W.Max() end, 22)
	d.max:SetPoint("LEFT", stepper, "RIGHT", 6, 0)
	d.max:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		if W.AuctionHouseOpen() then
			GameTooltip:AddLine("Sets the amount to the most crafts your gold buys the materials for, at the prices listed now.", 1, 1, 1, true)
			GameTooltip:AddLine("Every material is counted for the same number of crafts. It stops earlier where one more craft would not pay.", 0.7, 0.7, 0.7, true)
		else
			GameTooltip:AddLine("Open the auction house first.", 1, 1, 1, true)
		end
		GameTooltip:Show()
	end)
	d.max:SetScript("OnLeave", function() GameTooltip:Hide() end)
	d.time = Font(bar, 10)
	d.time:SetPoint("LEFT", d.max, "RIGHT", 10, 0)
	d.time:SetTextColor(0.62, 0.60, 0.55)
	-- Hands the shopping list to Auctionator; the buying itself stays in its window.
	d.shop = Chip(bar, "SHOP ON AH", function() W.Shop() end, 22)
	d.shop:SetPoint("RIGHT")
	d.shop:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		if W.AuctionHouseOpen() then
			GameTooltip:AddLine("Searches the auction materials for this amount in Auctionator's Shopping tab. Only what starts at or under its ceiling is listed.", 1, 1, 1, true)
			GameTooltip:AddLine("There: click the material, the amount is filled in. Click the last price row at or under the ceiling, then Buy.", 0.7, 0.7, 0.7, true)
			GameTooltip:AddLine("Change the amount here afterwards and the search follows.", 0.7, 0.7, 0.7, true)
		else
			GameTooltip:AddLine("Open the auction house first.", 1, 1, 1, true)
		end
		GameTooltip:Show()
	end)
	d.shop:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- the LEVEL view's own bar: the shopping list is for this step or for the whole route
	local lbar = CreateFrame("Frame", nil, d)
	lbar:SetPoint("TOPLEFT", 0, -48)
	lbar:SetPoint("TOPRIGHT", 0, -48)
	lbar:SetHeight(22)
	lbar:Hide()
	d.lbar = lbar
	d.scopes = {}
	for _, scope in ipairs({ "step", "all" }) do
		d.scopes[scope] = Tab(lbar, scope == "step" and "THIS STEP" or "TO 300", function()
			DB.levelScope = scope
			W.Refresh()
		end)
	end
	d.scopes.step:SetPoint("LEFT", lbar, "LEFT", 0, 0)
	d.scopes.all:SetPoint("LEFT", d.scopes.step, "RIGHT", 12, 0)
	-- The skill the route ends at, to type (0.25.0): he needed 230 and the list said TO 300.
	-- It counts while it is typed, as the amount does, once it is a skill ahead of his own;
	-- an empty box or Escape gives the usual end back.
	local goal = CreateFrame("EditBox", nil, lbar)
	goal:SetSize(30, 18)
	goal:SetPoint("LEFT", d.scopes.all, "RIGHT", 4, 0)
	goal.bg = goal:CreateTexture(nil, "BACKGROUND")
	goal.bg:SetAllPoints()
	goal.bg:SetColorTexture(0.105, 0.11, 0.137, 1)
	goal:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
	goal:SetTextColor(1, 0.96, 0.90)
	goal:SetJustifyH("CENTER")
	goal:SetAutoFocus(false)
	goal:SetNumeric(true)
	goal:SetMaxLetters(3)
	local function TakeGoal(self)
		local plan = frame.levelPlan
		if not plan then return end
		local typed = tonumber(self:GetText())
		if not typed then return end
		typed = math.floor(typed)
		if typed > 300 then typed = 300 end
		if typed <= plan.from or typed == plan.to then return end
		ML.Level.Goal(plan.who, plan.prof, typed)
		DB.levelScope = "all"
		W.Refresh()
	end
	goal:SetScript("OnEditFocusGained", function(self)
		local plan = frame.levelPlan
		self.before = plan and { plan.who, plan.prof, plan.goal, DB.levelScope }
		self:HighlightText()
	end)
	goal:SetScript("OnTextChanged", function(self, user)
		if user then TakeGoal(self) end
	end)
	goal:SetScript("OnEnterPressed", function(self)
		local plan = frame.levelPlan
		if plan and plan.goal and (self:GetText() or "") == "" then -- emptied: the usual end again
			ML.Level.Goal(plan.who, plan.prof, nil)
		end
		self:ClearFocus()
		W.Refresh()
	end)
	goal:SetScript("OnEscapePressed", function(self)
		local before = self.before
		self:ClearFocus()
		if before then
			ML.Level.Goal(before[1], before[2], before[3])
			DB.levelScope = before[4]
			W.Refresh()
		end
	end)
	goal:SetScript("OnEditFocusLost", function(self)
		self.before = nil
		self:HighlightText(0, 0)
		local plan = frame.levelPlan
		if plan then self:SetText(tostring(plan.goal or plan.blocked or plan.to)) end
	end)
	goal:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		GameTooltip:AddLine("The skill the route and its shopping end at. Click and type another, say 230.", 1, 1, 1, true)
		GameTooltip:AddLine("Empty it and press Enter for the usual end, the cap of your rank.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	goal:SetScript("OnLeave", function() GameTooltip:Hide() end)
	d.goal = goal
	d.lshop = Chip(lbar, "SHOP ON AH", function() W.LevelShop() end, 22)
	d.lshop:SetPoint("RIGHT")
	d.lshop:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		if W.AuctionHouseOpen() then
			GameTooltip:AddLine("Searches what is left to buy on the auction house in Auctionator's Shopping tab, with the amounts.", 1, 1, 1, true)
			GameTooltip:AddLine("What you already carry is taken off. The buying stays in Auctionator's window.", 0.7, 0.7, 0.7, true)
		else
			GameTooltip:AddLine("Open the auction house first.", 1, 1, 1, true)
		end
		GameTooltip:Show()
	end)
	d.lshop:SetScript("OnLeave", function() GameTooltip:Hide() end)
	d.open = Chip(lbar, "OPEN", function() W.OpenRecipe() end, 22)
	d.open:SetPoint("RIGHT", d.lshop, "LEFT", -6, 0)
	d.open:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		GameTooltip:AddLine("Opens this recipe in your profession window.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	d.open:SetScript("OnLeave", function() GameTooltip:Hide() end)
	-- AVOID (0.18.0): this recipe out of the route; it then stands at the bottom of the list
	d.avoid = Chip(lbar, "AVOID", function() W.Avoid() end, 22)
	d.avoid:SetPoint("RIGHT", d.open, "LEFT", -6, 0)
	-- MAP (0.19.0): a pin on the trainer of a recipe still to learn
	d.lmap = Chip(lbar, "MAP", function() if d.lmap.to then ML.Waypoint(d.lmap.to) end end, 22)
	d.lmap:SetPoint("RIGHT", d.avoid, "LEFT", -6, 0)
	d.lmap:On(true)
	d.lmap:Hide()
	d.avoid:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Methox Ledger")
		GameTooltip:AddLine("Leaves this recipe out of the route, which is then worked out again without it.", 1, 1, 1, true)
		GameTooltip:AddLine("It stands under AVOIDED at the bottom of the list: click it there to use it again.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	d.avoid:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- the WATCH view's own pieces: how long it was watched and STOP WATCHING, the readings
	-- as bars (what left at the front, oldest left), and two lines of what stands listed
	local wbar = CreateFrame("Frame", nil, d)
	wbar:SetPoint("TOPLEFT", 0, -48)
	wbar:SetPoint("TOPRIGHT", 0, -48)
	wbar:SetHeight(22)
	d.wbar = wbar
	d.wsaid = Font(wbar, 10)
	d.wsaid:SetPoint("LEFT")
	d.wsaid:SetTextColor(0.62, 0.60, 0.55)
	d.stop = Chip(wbar, "STOP WATCHING", function() W.StopWatching() end, 22)
	d.stop:SetPoint("RIGHT")
	local trail = CreateFrame("Frame", nil, d)
	trail:SetPoint("TOPLEFT", 0, -SHOP_TOP)
	trail:SetPoint("TOPRIGHT", 0, -SHOP_TOP)
	trail:SetHeight(TRAIL_TALL + 15)
	d.trail = trail
	local base = trail:CreateTexture(nil, "ARTWORK")
	base:SetPoint("BOTTOMLEFT", 0, 14)
	base:SetPoint("BOTTOMRIGHT", 0, 14)
	base:SetHeight(1)
	base:SetColorTexture(0.30, 0.30, 0.35, 1)
	trail.bars = {}
	trail.step = math.floor(WIDE / TRAIL_BARS)
	for i = 1, TRAIL_BARS do
		local bar = trail:CreateTexture(nil, "ARTWORK")
		bar:SetPoint("BOTTOMLEFT", (i - 1) * trail.step, 15)
		bar:SetWidth(trail.step - 2)
		trail.bars[i] = bar
	end
	trail.cap = Font(trail, 9)
	trail.cap:SetPoint("BOTTOMLEFT")
	trail.cap:SetTextColor(0.56, 0.54, 0.49)
	d.wl = {}
	for i = 1, 2 do
		local y = SHOP_TOP + TRAIL_TALL + 15 + 12 + (i - 1) * SHOP_STEP
		local what, where = Font(d, 11, true), Font(d, 10)
		what:SetPoint("TOPLEFT", 0, -y)
		where:SetPoint("TOPRIGHT", 0, -y)
		where:SetJustifyH("RIGHT")
		where:SetTextColor(0.79, 0.76, 0.68)
		d.wl[i] = { what = what, where = where }
	end

	-- the COOLDOWNS view's own pieces: whose it is, one long bar from the last craft to
	-- ready with the two moments under it, and three lines
	d.cwho = Font(d, 10)
	d.cwho:SetPoint("TOPLEFT", 0, -52)
	d.cwho:SetTextColor(0.62, 0.60, 0.55)
	local big = CreateFrame("Frame", nil, d)
	big:SetPoint("TOPLEFT", 0, -SHOP_TOP)
	big:SetPoint("TOPRIGHT", 0, -SHOP_TOP)
	big:SetHeight(10)
	big.back = big:CreateTexture(nil, "ARTWORK")
	big.back:SetAllPoints()
	big.back:SetColorTexture(0.105, 0.11, 0.137, 1)
	big.fill = big:CreateTexture(nil, "OVERLAY")
	big.fill:SetPoint("TOPLEFT")
	big.fill:SetPoint("BOTTOMLEFT")
	big.from = Font(big, 9)
	big.from:SetPoint("TOPLEFT", big, "BOTTOMLEFT", 0, -5)
	big.from:SetTextColor(0.56, 0.54, 0.49)
	big.to = Font(big, 9)
	big.to:SetPoint("TOPRIGHT", big, "BOTTOMRIGHT", 0, -5)
	big.to:SetJustifyH("RIGHT")
	big.to:SetTextColor(0.56, 0.54, 0.49)
	d.cbig = big
	d.cl = {}
	for i = 1, 3 do
		local y = SHOP_TOP + 10 + 5 + 12 + 14 + (i - 1) * SHOP_STEP
		local what, where = Font(d, 11, true), Font(d, 10)
		what:SetPoint("TOPLEFT", 0, -y)
		where:SetPoint("TOPRIGHT", 0, -y)
		where:SetJustifyH("RIGHT")
		where:SetTextColor(0.79, 0.76, 0.68)
		d.cl[i] = { what = what, where = where }
	end

	-- what to buy: one line each, the amount and the item left, where and up to what right
	for i = 1, LEVEL_SHOP do
		local s = CreateFrame("Frame", nil, d)
		s:SetPoint("TOPLEFT", 0, -(SHOP_TOP + (i - 1) * SHOP_STEP))
		s:SetPoint("TOPRIGHT", 0, -(SHOP_TOP + (i - 1) * SHOP_STEP))
		s:SetHeight(SHOP_STEP - 2)
		s.icon = s:CreateTexture(nil, "ARTWORK")
		s.icon:SetPoint("LEFT")
		s.icon:SetSize(18, 18)
		s.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		s.where = Font(s, 10)
		s.where:SetPoint("RIGHT")
		s.where:SetJustifyH("RIGHT")
		s.where:SetTextColor(0.79, 0.76, 0.68)
		s.what = Font(s, 11, true)
		s.what:SetPoint("LEFT", s.icon, "RIGHT", 8, 0)
		s.what:SetPoint("RIGHT", s.where, "LEFT", -8, 0)
		-- the item's own tooltip with what the line left out, and shift-click to link or search it
		s:EnableMouse(true)
		s:SetScript("OnEnter", function(self)
			if not self.id then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			if pcall(GameTooltip.SetItemByID, GameTooltip, self.id) then
				for _, tip in ipairs(self.tips or {}) do GameTooltip:AddLine(tip, 1, 1, 1, true) end
				-- what was paid for it: the stock in the bags, and the last purchase
				local each, known = ML.PaidEach(self.id)
				if each then GameTooltip:AddLine(("In your bags: %d bought for %s each on average."):format(known, Money(each)), 0.95, 0.76, 0.31) end
				local log = ML.Bought()
				for k = #log, 1, -1 do
					local r = log[k]
					if r.id == self.id then
						GameTooltip:AddLine(("Last bought: %d for %s, %s each, %s."):format(r.n, Money(r.paid), Money(r.paid / r.n), ML.Ago(time() - r.at)), 1, 1, 1)
						break
					end
				end
				GameTooltip:AddLine("Shift-click: to the chat or the auction house search.", 0.7, 0.7, 0.7)
				GameTooltip:Show()
			end
		end)
		s:SetScript("OnLeave", function() GameTooltip:Hide() end)
		s:SetScript("OnMouseUp", function(self)
			if self.id and IsModifiedClick("CHATLINK") then Insert(self.id) end
		end)
		shop[i] = s
	end

	-- three figures side by side; the last one is what it is all about
	d.sums = {}
	for i, label in ipairs({ "COST", "VENDOR PAYS", "PROFIT" }) do
		local l, v = Font(d, 9), Font(d, i == 3 and 16 or 12, true)
		l:SetText(label)
		l:SetTextColor(0.56, 0.54, 0.49)
		if i == 3 then v:SetTextColor(0.95, 0.76, 0.31) end
		d.sums[i] = { label = l, value = v, x = math.floor((i - 1) * WIDE / 3) }
	end
	d.note = Font(d, 10)
	d.note:SetPoint("BOTTOMLEFT")
	d.note:SetWidth(WIDE)
	d.note:SetWordWrap(true)
	d.note:SetSpacing(2)
	d.note:SetTextColor(0.72, 0.70, 0.64)
	-- a recipe that is not learned: what it would leave, and where Wowhead says it comes from
	d.later = Font(d, 11)
	d.later:SetPoint("TOPLEFT", 0, -50)
	d.later:SetWidth(WIDE)
	d.later:SetWordWrap(true)
	d.later:SetSpacing(3)
	d.later:SetTextColor(0.72, 0.70, 0.64)
	d.link = Chip(d, "WOWHEAD: HOW TO LEARN IT", function() W.Link() end, 22)
	d.link:SetPoint("TOPLEFT", d.later, "BOTTOMLEFT", 0, -12)
	d.link:On(true)
	-- SHOW ON MAP (0.19.0): the vendor of the plan, as a map pin
	d.map = Chip(d, "SHOW ON MAP", function() if d.mapTo then ML.Waypoint(d.mapTo) end end, 22)
	d.map:SetPoint("LEFT", d.link, "RIGHT", 8, 0)
	d.map:On(true)
	d.map:Hide()

	W.Place()
end

-- An addon cannot open a web page, so the address comes in a box to copy from.
local copy
function W.Link()
	local e = frame and frame.shown
	if not e then return end
	if not copy then
		copy = CreateFrame("Frame", "MethoxLedgerCopy", frame)
		copy:SetSize(360, 62)
		copy:SetPoint("CENTER")
		copy:SetFrameLevel(frame:GetFrameLevel() + 30)
		copy:EnableMouse(true)
		local edge = copy:CreateTexture(nil, "BACKGROUND", nil, -2)
		edge:SetPoint("TOPLEFT", -1, 1)
		edge:SetPoint("BOTTOMRIGHT", 1, -1)
		edge:SetColorTexture(0.95, 0.76, 0.31, 1)
		local block = copy:CreateTexture(nil, "BACKGROUND")
		block:SetAllPoints()
		block:SetColorTexture(0.05, 0.055, 0.07, 1)
		copy.title = Font(copy, 11, true)
		copy.title:SetPoint("TOPLEFT", 10, -8)
		copy.title:SetWidth(340)
		local hint = Font(copy, 9)
		hint:SetPoint("BOTTOMLEFT", 10, 7)
		hint:SetTextColor(0.65, 0.62, 0.56)
		hint:SetText("Ctrl+C copies it, then paste it in your browser. Escape closes.")
		local box = CreateFrame("EditBox", nil, copy)
		box:SetPoint("TOPLEFT", 10, -24)
		box:SetPoint("TOPRIGHT", -10, -24)
		box:SetHeight(18)
		box:SetFont(STANDARD_TEXT_FONT, 11, "")
		box:SetTextColor(1, 0.96, 0.90)
		box:SetAutoFocus(false)
		local under = box:CreateTexture(nil, "BACKGROUND")
		under:SetAllPoints()
		under:SetColorTexture(0.105, 0.11, 0.137, 1)
		box:SetScript("OnEscapePressed", function() copy:Hide() end)
		box:SetScript("OnEnterPressed", function() copy:Hide() end)
		-- the address is for copying, not for editing
		box:SetScript("OnTextChanged", function(self, typed)
			if typed then
				self:SetText(copy.url)
				self:HighlightText()
			end
		end)
		box:SetScript("OnKeyDown", function(_, key)
			if key == "C" and IsControlKeyDown() then C_Timer.After(0.3, function() copy:Hide() end) end
		end)
		copy.box = box
	end
	copy.url = "https://www.wowhead.com/forever/spell=" .. e.id
	copy.title:SetText(e.name)
	copy.box:SetText(copy.url)
	copy:Show()
	copy.box:SetFocus()
	copy.box:HighlightText()
end

function W.Place()
	if not frame then return end
	local p = ML.DB.point
	frame:ClearAllPoints()
	frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	frame:SetScale(ML.DB.scale)
end

-- Sets the size of the whole list and keeps its top left corner where it is.
function W.Scale(scale)
	local DB = ML.DB
	scale = math.max(0.6, math.min(2, scale))
	if frame and frame:GetLeft() and frame:GetTop() then
		local old = frame:GetScale()
		DB.point = { "TOPLEFT", "BOTTOMLEFT", frame:GetLeft() * old / scale, frame:GetTop() * old / scale }
	end
	DB.scale = scale
	W.Place()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
-- The list shows and sorts by "show" figures: counted on the price ladders read at the
-- auction house when there are any, else on the scan's lowest buyout (see Figures).
-- rank 0 pays, 1 is thin on the scan, 2 does not pay for the chosen amount.
-- Within a rank the order is the number shown: at a vendor what an hour of casting
-- leaves, on the auction house what one craft leaves (see Value).
local function Order(e)
	if e.market ~= "vendor" then return e.showProfit end
	return e.showMin
end
local function Sorter(a, b)
	if a.rank ~= b.rank then return a.rank < b.rank end
	local va, vb = Order(a), Order(b)
	if va ~= vb then return va > vb end
	return Key(a) < Key(b)
end

-- A cooldown in a word or two: "1 h", "47 h", "30 min".
local function Wait(seconds)
	if seconds < 3600 then return ("%d min"):format(math.floor(seconds / 60 + 0.5)) end
	return ("%d h"):format(math.floor(seconds / 3600 + 0.5))
end

-- The one number of a row. At a vendor: what an hour of casting leaves, also on a recipe
-- that is not learned yet, so the two can be held side by side (it showed "/craft" there
-- until 0.6.1, while the order already was by the hour). On the auction house: what one
-- craft leaves. The user asked for the profit there, not a figure that read as turnover
-- (2026-11-25): a vendor pays at once, so an hour of casting is an hour's money, but what
-- is listed still has to sell. It is also the figure Auctionator shows as "Profit" in the
-- profession window, so the two can be compared.
local function Value(e)
	if e.rank == 2 then
		if not e.worth or e.worth == 0 then return "not now" end
		return ("pays for %d"):format(e.worth)
	end
	-- 0.23.0 put "ready" or "in 31 h" here in place of how often; since 0.26.0 the
	-- COOLDOWNS view says when, and the row says how often again (the user's yes, 2026-12-15)
	-- a transmute, or another recipe with a cooldown of an hour or more (Mooncloth): how often
	if e.transmute or (e.wait and e.wait >= 3600 and e.market ~= "vendor") then
		return "+" .. Short(e.showProfit) .. " /" .. (e.wait and Wait(e.wait) or "craft")
	end
	if e.market ~= "vendor" then return "+" .. Short(e.showProfit) .. " /craft" end -- "ah" and "de"
	return Short(e.showMin * 60) .. " /hour"
end

-- The cheapest "need" units on a price ladder: what they cost, how many there were, and
-- how many units stand at or under the ceiling.
local function Climb(l, need, ceiling)
	local cost, got, under = 0, 0, 0
	for _, row in ipairs(l.rows) do
		local price, amount = row[1], row[2]
		if price <= ceiling then under = under + amount end
		if got < need then
			local take = math.min(amount, need - got)
			cost = cost + take * price
			got = got + take
		end
	end
	return cost, got, under
end

-- How many crafts still pay when every one buys the cheapest units left. The second
-- value is true when the ladders ran out before the profit did.
local function Worth(e, age)
	local before, crafts = 0, 0
	for k = 1, 300 do
		local total = 0
		for _, b in ipairs(e.buys) do
			if b.from == "AH" then
				local l = ML.Ladder(b.id, age)
				if not l then return crafts, true end
				local need = Count(b.n * k)
				local cost, got = Climb(l, need, b.ceiling)
				if got < need then return crafts, true end
				total = total + cost
			else
				total = total + b.unit * b.n * k
			end
		end
		if total - before >= e.income then return crafts, false end -- this craft would leave nothing
		crafts, before = k, total
	end
	return crafts, true
end

-- The most crafts the purse buys the materials for when every craft takes the cheapest
-- units left on the ladders, every material for the same number of crafts. It stops
-- before a craft that would leave nothing. Returns the number, what it costs, and why it
-- stopped: "gold", "pays" (one more would not pay), "listed" (the auction house has no
-- more), "prices" (a ladder is not read yet) or "most" (the counting's own end).
local MAX_CRAFTS = 1000
local function MaxCrafts(e, purse)
	local crafts, spent = 0, 0
	for k = 1, MAX_CRAFTS do
		local total = 0
		for _, b in ipairs(e.buys) do
			if b.from == "AH" then
				local l = ML.Ladder(b.id)
				if not l then return crafts, spent, "prices" end
				local need = Count(b.n * k)
				local cost, got = Climb(l, need, b.ceiling)
				if got < need then return crafts, spent, "listed" end
				total = total + cost
			else
				total = total + b.unit * b.n * k
			end
		end
		if total - spent >= e.income then return crafts, spent, "pays" end
		if total > purse then return crafts, spent, "gold" end
		crafts, spent = k, total
	end
	return crafts, spent, "most"
end

-- A ladder read at the auction house in the last half hour still says more about what an
-- amount costs than the scan's one lowest price; for buying, only a current one counts.
local LIST_AGE, LIST_RENEW = 1800, 600

-- The figures a row shows and sorts by, for n crafts. With a ladder for every auction
-- reagent they are real; else they are the scan's.
local function Figures(e, n, learned)
	e.rank, e.worth = e.thin and 1 or 0, nil
	e.showCraft, e.showMin, e.showProfit = e.perCraft, e.perMin, e.profit
	if not learned then return end
	local cost = 0
	for _, b in ipairs(e.buys) do
		if b.from == "AH" then
			local l = ML.Ladder(b.id, LIST_AGE)
			if not l then return end
			local need = Count(b.n * n)
			local c, got = Climb(l, need, b.ceiling)
			if got < need then cost = math.huge else cost = cost + c end
		else
			cost = cost + b.unit * b.n * n
		end
	end
	local real = e.income * n - cost
	if real > 0 then
		e.rank = 0
		e.showProfit, e.showCraft, e.showMin = real / n, real / (n * e.crafts), real / (n * e.seconds) * 60
	else
		e.rank, e.worth = 2, (Worth(e, LIST_AGE))
		e.showProfit, e.showCraft, e.showMin = 0, 0, 0
	end
end

-- The right side belongs to one view at a time: the COOLDOWNS view's pieces out of the way.
local function HideCool(d)
	d.cwho:Hide()
	d.cbig:Hide()
	for _, line in ipairs(d.cl) do
		line.what:Hide()
		line.where:Hide()
	end
end

-- ... and the WATCH view's (with the COOLDOWNS view's, for the views that draw neither).
local function HideWatch(d)
	HideCool(d)
	d.wbar:Hide()
	d.trail:Hide()
	for _, line in ipairs(d.wl) do
		line.what:Hide()
		line.where:Hide()
	end
end

-- Sets the note and says how many material lines fit above the three figures. The note
-- stands at the bottom of the right side and grows upward; with eight materials and a note
-- of four lines it ran over the figures (a capture of 2026-11-25, the user: "the text is
-- over the other text"). So the note comes first and the lines get what it leaves.
local function Fit(text, most)
	local note = frame.detail.note
	note:SetText(text)
	local tall = note:GetStringHeight()
	if type(tall) ~= "number" then tall = 0 end
	local free = DETAIL - SHOP_TOP - 12 - 34 - 10 - tall -- the figures take 34 and stand 12 under the lines
	return math.max(2, math.min(most, math.floor(free / SHOP_STEP)))
end

local function DrawDetail(e)
	local d, DB = frame.detail, ML.DB
	HideWatch(d)
	frame.shown = e
	if not e then
		d:Hide()
		return
	end
	d:Show()
	frame.level = nil
	d.lbar:Hide()
	local auction, de = e.market == "ah", e.market == "de"
	d.sums[2].label:SetText(auction and "AH PAYS, LESS 5%" or de and "DE PAYS, LESS 5%" or "VENDOR PAYS")
	d.sums[3].label:SetText("PROFIT")
	local n = e.transmute and 1 or DB.times -- a transmute is one at a time: it is on a cooldown
	d.icon:SetTexture(e.icon or ML.ItemIcon(e.item))
	d.tip = { item = e.item, spell = e.id }
	d.title:SetText(e.name .. (e.most and (" x" .. e.count .. "-" .. e.most) or (e.count > 1 and (" x" .. e.count) or "")))
	local learned = e.learned and true or false
	d.bar:SetShown(learned)
	d.later:SetShown(not learned)
	d.link:SetShown(not learned)
	d.map:Hide()
	d.mapTo = nil
	for _, t in ipairs(d.sums) do
		t.label:SetShown(learned)
		t.value:SetShown(learned)
	end
	if copy and copy:IsShown() and copy.url ~= "https://www.wowhead.com/forever/spell=" .. e.id then copy:Hide() end

	if not learned then
		for _, s in ipairs(shop) do
			s.id = nil
			s:Hide()
		end
		local text = ("Not learned yet on %s. It would leave about %s per craft."):format(e.who, Money(e.profit))
		if e.transmute then
			text = ("Not learned yet on %s. One transmute would leave about %s%s."):format(e.who, Money(e.profit),
				e.wait and (", and it can be done once per " .. Wait(e.wait)) or "; it is on a cooldown")
			text = text .. "\n" .. (e.tools and ("It needs: " .. e.tools .. ".") or "A transmute needs a Philosopher's Stone.")
		end
		-- who sells its plan, or how else it comes (LevelData's src), with a map pin to the vendor
		local from = ML.Level and ML.Level.Source(e.id)
		if from then
			text = text .. "\n\n" .. from.text
			if from.fdb then text = text .. " " .. ML.Level.CREDIT end
			if from.place and from.place.map > 0 then
				d.mapTo = from.place
				d.map:Show()
			end
		end
		-- the game's own word on where it comes from, when this client has one
		local source = C_TradeSkillUI and ML.Call(C_TradeSkillUI.GetRecipeSourceText, e.id)
		ML.DB.probe.sourceText = ML.DB.probe.sourceText or type(source)
		if type(source) == "string" and source ~= "" then
			source = source:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|n", " "):gsub("%s+", " ")
			if #source > 160 then source = source:sub(1, 157) .. "..." end
			text = text .. "\n\n" .. source
		end
		d.later:SetText(text)
		d.note:SetText("")
		return
	end

	if not d.count:HasFocus() then d.count:SetText(tostring(n)) end -- not while it is being typed in
	-- a step is lit when there is one to take from here, which a typed number decides
	local down, up = n > TIMES[1], n < TIMES[#TIMES]
	d.less.text:SetTextColor(down and 0.90 or 0.35, down and 0.87 or 0.35, down and 0.80 or 0.38)
	d.more.text:SetTextColor(up and 0.90 or 0.35, up and 0.87 or 0.35, up and 0.80 or 0.38)
	d.time:SetText(Duration(e.seconds * n))
	-- a transmute: no amount to choose, and when it can be done again in place of the time
	d.make:SetShown(not e.transmute)
	d.stepper:SetShown(not e.transmute)
	d.time:ClearAllPoints()
	if e.transmute then
		d.time:SetPoint("LEFT", d.bar, "LEFT", 0, 0)
		local left = e.learned and ML.Cooldown(e.who, e.id)
		d.time:SetText((e.wait and ("ONE TRANSMUTE, ONCE PER " .. Wait(e.wait):upper()) or "ONE TRANSMUTE, ON A COOLDOWN")
			.. (left and (": " .. (left == 0 and "READY" or ("AGAIN " .. ML.Until(left):upper()))) or ""))
	else
		d.time:SetPoint("LEFT", d.max, "RIGHT", 10, 0)
	end

	-- with the auction house open: what is really listed there, cheapest first
	local live = DB.live and W.AuctionHouseOpen()
	local liveCost, liveAll, waiting = 0, live, false
	if live then
		local ids = {}
		if auction then ids[#ids + 1] = e.item end -- how many of the result stand listed
		for _, b in ipairs(e.buys) do
			if b.from == "AH" then
				ids[#ids + 1] = b.id
				local need, l = Count(b.n * n), ML.Ladder(b.id)
				local cost, got = 0, 0
				if l then cost, got = Climb(l, need, b.ceiling) else waiting = true end
				if got < need then liveAll = false end
				liveCost = liveCost + cost
			else
				liveCost = liveCost + b.unit * b.n * n
			end
		end
		ML.WantLadder(ids)
	end
	local fromAuction = false
	for _, b in ipairs(e.buys) do fromAuction = fromAuction or b.from == "AH" end
	d.shop:SetShown(fromAuction)
	d.shop:On(W.AuctionHouseOpen())
	d.max:SetShown(fromAuction and not e.transmute)
	d.max:On(W.AuctionHouseOpen())

	-- what the bags hold of it, said beside a line as "(have n)". Since 0.18.1 the lines and
	-- SHOP ON AH go by the full amount of MAKE, not by what is left: the user crafts in
	-- rounds, and with the last round's materials in his bags SHOP ON AH found nothing to
	-- buy and did nothing (2026-11-29, Stonescale Eel). The LEVEL view still takes the bags off.
	local needs = e.who == ML.Me() and ML.Needs(e.who, e.id, n) or nil

	-- what to buy, then what to make of it before the recipe itself
	local list = {}
	for _, b in ipairs(e.buys) do list[#list + 1] = b end
	for _, m in ipairs(e.makes or {}) do list[#list + 1] = { id = m.id, n = m.n, made = true } end

	local note = {}
	-- what this character can make of it right now from its bags
	local have = e.who == ML.Me() and ML.FromBags(e.id)
	if auction then
		-- what the figure rests on: one price, of something that still has to find a buyer
		local line = ("The cheapest one listed is %s; less the auction house's 5%% that is %s each."):format(Money(e.listed), Money(e.sell))
		local l = live and ML.Ladder(e.item)
		if l then
			local up = 0
			for _, row in ipairs(l.rows) do up = up + row[2] end
			line = line .. (" %d are listed now."):format(up)
		end
		line = line .. " A listing is not a sale: this counts on yours selling at that price."
		local was = ML.SoldOf(e.item)
		if was then
			line = line .. (" Of the %d you put up before, %d sold%s."):format(was.up, was.sold, was.back > 0 and (" and %d came back"):format(was.back) or "")
		end
		note[#note + 1] = line
		if have then
			note[#note + 1] = ("|cfff2c14eIn your bags: enough for %d craft%s, %s of crafting.|r"):format(have.crafts, have.crafts > 1 and "s" or "", Duration(have.seconds))
		end
	elseif de then
		-- what the figure rests on: Auctionator's estimate, and who has to do the disenchanting
		local line = ("Disenchanted, one brings about %s in dust, essences and shards at their lowest prices; less the auction house's 5%% that is %s. Auctionator's estimate, with Classic's odds."):format(Money(e.listed), Money(e.sell))
		if e.de.bop then
			line = line .. (" It binds when picked up, so %s makes and disenchants it."):format(e.who)
		elseif e.de.by ~= e.who then
			line = line .. (" Send them to %s to disenchant."):format(e.de.by)
		end
		note[#note + 1] = line
		if have then
			note[#note + 1] = ("|cfff2c14eIn your bags: enough for %d craft%s, %s of crafting.|r"):format(have.crafts, have.crafts > 1 and "s" or "", Duration(have.seconds))
		end
	elseif have then
		local line = ("In your bags: enough for %d craft%s, %s of crafting"):format(have.crafts, have.crafts > 1 and "s" or "", Duration(have.seconds))
		if have.pays then line = line .. "; crafted, a vendor pays " .. Money(have.pays) end
		line = line .. "."
		if have.pays and have.paid > 0 then
			local left = have.pays - have.paid
			line = line .. (" You paid %s%s for what goes in, so that %s %s."):format(have.sure and "" or "over ", Money(have.paid),
				left < 0 and "loses" or "leaves", Money(math.abs(left)))
		end
		note[#note + 1] = "|cfff2c14e" .. line .. "|r"
	end
	local maxed = frame.maxed
	if maxed and not (maxed.id == e.id and maxed.who == e.who and maxed.n == n) then maxed = nil end
	if maxed then
		-- the amount is the most the gold buys: say what it takes and what stopped it
		local why = maxed.why == "gold" and (maxed.keep > 0 and ("Your gold stops it there, with %s kept back."):format(Money(maxed.keep)) or "Your gold stops it there.")
			or maxed.why == "pays" and "One more would not pay at the prices listed."
			or maxed.why == "listed" and "The auction house lists no more."
			or "That is as far as this counts."
		note[#note + 1] = ("The most now: %d craft%s, for %s of your %s. %s"):format(maxed.n, maxed.n > 1 and "s" or "", Money(maxed.spent), Money(maxed.purse + maxed.keep), why)
	elseif liveAll and not e.transmute then
		local crafts, more = Worth(e)
		if crafts == 0 then
			note[#note + 1] = "|cffff5c4dAt the prices listed now this does not pay.|r"
		else
			note[#note + 1] = ("At the prices listed now it pays for %s%d craft%s."):format(more and "at least " or "", crafts, crafts > 1 and "s" or "")
		end
	elseif live and waiting then
		note[#note + 1] = "Reading the auction house's prices..."
	elseif live and fromAuction then
		note[#note + 1] = "|cffff5c4dThe auction house does not list enough for this amount.|r The figures are the scan's."
	end
	if e.transmute then
		note[#note + 1] = e.tools and ("It needs: " .. e.tools .. ".") or "A transmute needs a Philosopher's Stone."
	elseif e.learned and e.wait then
		local left = ML.Cooldown(e.who, e.id)
		if left then note[#note + 1] = ("It is on a cooldown of %s: %s on %s."):format(Wait(e.wait), left == 0 and "ready now" or ("ready " .. ML.Until(left)), e.who) end
	end
	if e.most then
		note[#note + 1] = ("A craft makes %d to %d; this counts the average, %s."):format(e.count, e.most, (e.mean % 1 == 0) and ("%d"):format(e.mean) or ("%.1f"):format(e.mean))
	elseif e.varies then
		note[#note + 1] = "A craft makes a varying amount and this counts the lowest. Open this profession's window once more to read the range."
	end
	-- the note first: the lines get the room it leaves
	local fit = Fit(table.concat(note, "\n"), SHOP)
	local shown = math.min(#list, fit)
	if #list > fit then shown = fit - 1 end
	for i, s in ipairs(shop) do
		local b = list[i]
		s.id, s.tips = nil, nil
		if b and i <= shown then
			local all = Count(b.n * n)
			local need, have = all, 0
			if needs then have = math.floor((needs.have[b.id] or 0) + 0.5) end
			local where, tips = "", {}
			s.id = b.id
			s.icon:SetTexture(ML.ItemIcon(b.id))
			s.icon:Show()
			if need == 0 then
				s.what:SetText(("|cff8f8f96%d %s|r"):format(all, ML.ItemName(b.id)))
			else
				s.what:SetText(need .. " " .. ML.ItemName(b.id) .. (have > 0 and (" |cff8f8f96(have %d)|r"):format(have) or ""))
			end
			if need == 0 then
				where = have > 0 and "in your bags" or "covered by your bags"
				tips[1] = have > 0 and ("The crafts take %d and you carry them."):format(all)
					or ("The crafts take %d, and what you already made of them covers that."):format(all)
			elseif b.made then
				where = "|cfff2c14eyou make these first|r"
				tips[1] = "You make these yourself, from the materials above."
			elseif b.from == "AH" then
				local l = live and ML.Ladder(b.id)
				if l then
					local cost, got, under = Climb(l, need, b.ceiling)
					if got < need then
						where = ("|cffff5c4dAH has only %d|r"):format(got)
						tips[1] = ("The auction house lists %d of the %d you need."):format(got, need)
					elseif under >= need then
						where = "AH " .. Money(cost) .. ", up to " .. Money(b.ceiling)
						tips[1] = ("Listed now: these %d cost %s together. %d stand at or under the ceiling of %s each."):format(need, Money(cost), under, Money(b.ceiling))
					else
						where = "AH " .. Money(cost) .. (", |cffff5c4donly %d|r up to "):format(under) .. Money(b.ceiling)
						tips[1] = ("Listed now: these %d cost %s together, but only %d stand at or under the ceiling of %s each."):format(need, Money(cost), under, Money(b.ceiling))
					end
				else
					where = "AH, up to " .. Money(b.ceiling)
					tips[1] = ("Lowest price in the scan: %s each. It still pays up to %s each."):format(Money(b.unit), Money(b.ceiling))
				end
			else
				where = "vendor, " .. (b.guess and "about " or "") .. Money(b.unit)
				tips[1] = b.guess and "A vendor's list price. Open that vendor once and your own price counts." or ("A vendor sells it for %s each."):format(Money(b.unit))
			end
			local carried = e.who == ML.Me() and ML.Carried(b.id) or 0
			if carried > 0 then tips[#tips + 1] = ("You carry %d."):format(carried) end
			s.where:SetText(where)
			s.tips = tips
			s:Show()
		elseif i == shown + 1 and #list > shown then
			s.icon:Hide()
			s.what:SetText(("and %d more"):format(#list - shown))
			s.where:SetText("too many to list here")
			s:Show()
		else
			s:Hide()
		end
	end

	local y = SHOP_TOP + math.min(#list, fit) * SHOP_STEP + 12
	local materials, profit = e.cost * n, e.profit * n
	if liveAll then materials, profit = liveCost, e.income * n - liveCost end
	d.sums[1].label:SetText(liveAll and "COST, AS LISTED NOW" or "COST")
	local values = { Money(materials), Money(e.income * n), profit < 0 and ("|cffff5c4d" .. Money(profit) .. "|r") or Money(profit) }
	for i, t in ipairs(d.sums) do
		t.label:ClearAllPoints()
		t.label:SetPoint("TOPLEFT", t.x, -y)
		t.value:ClearAllPoints()
		t.value:SetPoint("BOTTOMLEFT", d, "TOPLEFT", t.x, -(y + 32)) -- on one base line, whatever the size
		t.value:SetText(values[i])
	end

end

-- Where the prices come from, once, in the header. real: how many rows count with the
-- auction house's own listings. Returns whether the scan is too old to count with, and
-- how many days that is.
local function Prices(real, times)
	local age, scan = ML.ScanAge(), "no full scan yet"
	-- a price older than MAX_AGE is not counted, so after that long without a full scan most
	-- recipes drop out of the list: say so (0.8.1), in red here and in words under the list
	local days = ML.MAX_AGE or 2
	local stale = ML.HasPrices() and (not age or age > days * 86400)
	if not ML.HasPrices() then
		scan = "|cffff5555Auctionator is not loaded|r"
	elseif real > 0 then
		scan = ("x%d at the auction house's prices"):format(times)
	elseif age then
		local ago = ML.Ago(age)
		scan = ago == "just now" and "prices just scanned" or ("prices " .. (ago:gsub(" ago$", " old")))
	end
	if stale and real == 0 then scan = "|cffff5c4d" .. scan .. "|r" end
	frame.scan:SetText(scan)
	return stale, days
end

-- The list of what pays, at a vendor or (market "ah") on the auction house; returns the
-- recipe to show on the right.
local function ProfitView(market)
	local DB = ML.DB
	local known, later = {}, {}
	for _, e in ipairs(ML.Entries(market)) do
		if DB.who == "all" or e.who == DB.who then
			local t = e.learned and known or later
			t[#t + 1] = e
		end
	end
	-- with the auction house open, read the ladders of what the list shows, so it can count
	-- with what an amount really costs there
	local times, real = DB.times, 0
	if DB.live and W.AuctionHouseOpen() then
		local ids = {}
		for _, e in ipairs(known) do
			for _, b in ipairs(e.buys) do
				if b.from == "AH" then ids[#ids + 1] = b.id end
			end
		end
		ML.WantLadder(ids, LIST_RENEW)
	end
	for _, e in ipairs(known) do
		Figures(e, e.transmute and 1 or times, true)
		if e.showProfit ~= e.profit then real = real + 1 end
	end
	for _, e in ipairs(later) do Figures(e, times, false) end
	table.sort(known, Sorter)
	table.sort(later, Sorter)
	items = {}
	local headed = 0
	for _, e in ipairs(known) do
		-- the sorter puts these last; say why they stand apart
		if e.rank > headed then
			headed = e.rank
			if e.rank == 1 then
				items[#items + 1] = { label = ("THIN: LESS THAN %d%% UNDER THE CEILING"):format(math.floor(ML.THIN * 100 + 0.5)) }
			else
				items[#items + 1] = { label = ("NOT FOR x%d AT THE PRICES LISTED"):format(times) }
			end
		end
		items[#items + 1] = { entry = e }
	end
	if #later > 0 then
		items[#items + 1] = { label = "NOT LEARNED YET" }
		for _, e in ipairs(later) do items[#items + 1] = { entry = e, later = true } end
	end

	local stale, days = Prices(real, times)

	local chosen
	for _, item in ipairs(items) do
		if item.entry and Key(item.entry) == picked then chosen = item.entry end
	end
	if not chosen then
		for _, item in ipairs(items) do
			if item.entry then
				chosen = item.entry
				break
			end
		end
		picked = chosen and Key(chosen) or nil
	end

	offset = math.max(0, math.min(offset, #items - ROWS))
	for i, r in ipairs(rows) do
		local item = items[i + offset]
		local e = item and item.entry
		r.entry, r.pick, r.item, r.watch, r.back, r.mapTo, r.tip = e, nil, nil, nil, nil, nil, nil
		r.label:SetTextColor(0.56, 0.54, 0.49)
		if e then
			r.icon:SetTexture(e.icon or ML.ItemIcon(e.item))
			r.icon:Show()
			r.bg:Show()
			Shade(r.bg, "HORIZONTAL", item.later and DIM or (e.rank > 0 and GREY or GOLD))
			r.name:SetText(e.name)
			r.who:SetText(DB.who == "all" and First(e.who) or "")
			r.value:SetText(Value(e))
			local dim = item.later or e.rank > 0
			r.name:SetTextColor(dim and 0.74 or 1, dim and 0.74 or 0.96, dim and 0.79 or 0.90)
			r.label:SetText("")
			for _, t in ipairs(r.edge) do t:SetShown(Key(e) == picked) end
			r:Show()
		elseif item then
			r.icon:Hide()
			r.bg:Hide()
			r.name:SetText("")
			r.who:SetText("")
			r.value:SetText("")
			r.label:SetText(item.label)
			for _, t in ipairs(r.edge) do t:Hide() end
			r:Show()
		else
			r:Hide()
		end
	end

	local message = ""
	if #items == 0 then
		if not ML.HasPrices() then
			message = "Auctionator is not loaded, so there are no prices to count with."
		elseif not next(DB.chars) then
			message = "Nothing read yet.\nOpen each of your profession windows once; the recipes are read from it."
		elseif stale then
			message = ("The prices are too old to count with.\nA price older than %d days is left out. Do a full scan with Auctionator at the auction house."):format(days)
		else
			message = market == "de" and #ML.Enchanters() == 0 and "Nobody can disenchant.\nNone of your characters the addon has read has Enchanting."
				or market == "de" and "Nothing pays right now.\nOn these prices nothing you can make is worth more disenchanted than its materials."
				or market == "ah" and "Nothing pays right now.\nOn these prices no recipe you have would leave a copper on the auction house."
				or "Nothing pays right now.\nOn these prices no recipe you have leaves a copper at the vendor."
		end
	end
	frame.empty:SetText(message)

	-- under the list: only what the list itself cannot say
	local hint = ""
	if #items == 0 then
		hint = "" -- the list itself says what is missing
	elseif not DB.chars[ML.Me()] then
		hint = "This character is not read yet: open its profession windows once."
	elseif stale then
		hint = ("|cffff5c4dPrices over %d days old are not counted: do a full scan.|r"):format(days)
	elseif #items > ROWS then
		hint = ("%d-%d of %d, scroll for more"):format(offset + 1, math.min(offset + ROWS, #items), #items)
	end
	frame.hint:SetText(hint)
	return chosen
end

local LevelView, WatchView, CoolView

function W.Refresh()
	if not (frame and frame:IsShown()) then return end
	local DB = ML.DB
	if DB.view == "level" and not ML.Level then DB.view = "profit" end
	if DB.view == "watch" and not ML.Watch then DB.view = "profit" end
	local view = (DB.view == "level" or DB.view == "ah" or DB.view == "de" or DB.view == "watch" or DB.view == "cool") and DB.view or "profit"
	local level, watch, cool = view == "level", view == "watch", view == "cool"
	for key, tab in pairs(frame.modes) do tab:On(key == view) end
	frame.pick:Hide()
	-- what a row of the COOLDOWNS view carries, gone before any view draws
	for _, r in ipairs(rows) do
		r.cool = nil
		r.meter:Hide()
	end
	if level then
		-- the profession on show: the chosen one, else the one whose window was open last
		local names, found, last = ML.Level.Profs(), false, nil
		local char = DB.chars[ML.Me()]
		for _, name in ipairs(names) do
			if name == DB.levelProf then found = true end
			if not last or (char.profs[name].at or 0) > (char.profs[last].at or 0) then last = name end
		end
		if not found then DB.levelProf, levelPicked = last, nil end
	end
	WhoTabs()
	local chosen
	if cool then
		CoolView()
	elseif watch then
		WatchView()
	elseif level then
		LevelView()
	else
		chosen = ProfitView(view ~= "profit" and view or nil)
	end

	-- the round: the net on one line, the three streams behind DETAILS
	local r = ML.Round()
	local net = r.sold - r.bought - r.ah
	local today = date("%d %b", r.since) == date("%d %b")
	frame.net:SetText((net >= 0 and "+" or "") .. Money(net))
	if net >= 0 then frame.net:SetTextColor(0.95, 0.76, 0.31) else frame.net:SetTextColor(1, 0.36, 0.30) end
	frame.since:SetText("since " .. date(today and "%H:%M" or "%d %b", r.since))
	local open = DB.details and true or false
	frame:SetHeight(HEIGHT + (open and MORE or 0))
	frame.band:SetHeight(BAND + (open and MORE or 0))
	frame.more:Say(open and "LESS" or "DETAILS")
	frame.again:SetShown(open)
	local parts = { "auction house " .. Money(-r.ah), "merchants " .. Money(-r.bought), "vendor sales +" .. Money(r.sold), "in bags to sell " .. Money(ML.Stock()) }
	for i, part in ipairs(frame.parts) do
		part:SetText(parts[i])
		part:SetShown(open)
	end

	if not level and not watch and not cool then DrawDetail(chosen) end
end

---------------------------------------------------------------------------
-- The WATCH view
---------------------------------------------------------------------------
-- What the watch wrote down (DB.flow, see the core), so the chat does not have to be
-- read: the user asked for it in the list and picked variant A of three places
-- (claude.ai/artifact/56JAA7awrVFw7mFziPz98W, 2026-11-26). Left the watched items with
-- one number, what left at the cheap end per hour watched; gold once an item was watched
-- for half an hour, grey with how long under that. The header's words are the auction
-- houses read. Right the picked item: its readings as bars, what stands listed, three
-- figures and a note. PICK FOR ME and STOP WATCHING stand in for the commands. It says
-- nothing about the user's own pace: it is the market's.
local function Long(seconds)
	if seconds < 3600 then return ("%d min"):format(math.floor(seconds / 60)) end
	local hours, minutes = math.floor(seconds / 3600), math.floor(seconds % 3600 / 60)
	if minutes == 0 then return hours .. " h" end
	return ("%d h %d min"):format(hours, minutes)
end

local function Rate(perHour)
	if perHour >= 10 then return ("%d"):format(math.floor(perHour + 0.5)) end
	return (("%.1f"):format(perHour):gsub("%.0$", ""))
end

local function DrawWatch(w, item)
	local d = frame.detail
	HideCool(d)
	frame.shown, frame.level = nil, nil -- SHOP ON AH and MAX of the profit view have nothing to act on
	if not item then
		d:Hide()
		return
	end
	d:Show()
	d.bar:Hide()
	d.lbar:Hide()
	d.later:Hide()
	d.map:Hide()
	d.link:Hide()
	if copy then copy:Hide() end
	for _, s in ipairs(shop) do s:Hide() end

	local f = item.f
	d.icon:SetTexture(ML.ItemIcon(item.id))
	d.tip = { item = item.id }
	d.title:SetText(ML.ItemName(item.id))
	d.wbar:Show()
	if not f then
		d.wsaid:SetText(w.zone and ("Not read yet in " .. w.zone) or "Not read yet")
	elseif f.n == 0 then
		d.wsaid:SetText("Read once: nothing to compare yet")
	else
		d.wsaid:SetText(("Watched %s in %d readings"):format(Long(f.secs), f.n))
	end

	-- the readings that had one before them, the newest on the right
	local steps = {}
	for _, t in ipairs(f and f.trail or {}) do
		if t.gap then steps[#steps + 1] = t end
	end
	local trail = d.trail
	trail:Show()
	local from, most = math.max(0, #steps - TRAIL_BARS), 1
	for i = from + 1, #steps do most = math.max(most, steps[i].front or 0) end
	for i, bar in ipairs(trail.bars) do
		local t = steps[from + i]
		if t then
			local n = t.front or 0
			if n > 0 then
				bar:SetHeight(math.max(2, math.floor(n / most * TRAIL_TALL + 0.5)))
				bar:SetColorTexture(0.95, 0.76, 0.31, 1)
			else
				bar:SetHeight(1)
				bar:SetColorTexture(0.30, 0.30, 0.35, 1)
			end
			bar:Show()
		else
			bar:Hide()
		end
	end
	trail.cap:SetText(#steps > 0 and ("LEFT AT THE FRONT PER READING, THE NEWEST RIGHT (THE TALLEST IS %d)"):format(most) or "NO TWO READINGS TO COMPARE YET")

	local low, high
	for _, t in ipairs(f and f.trail or {}) do
		if type(t.low) == "number" then
			low, high = math.min(low or t.low, t.low), math.max(high or t.low, t.low)
		end
	end
	local lines = {}
	if f then
		lines[1] = { "Listed, read " .. ML.Ago(time() - f.at), ("%d from %s"):format(f.total, Money(f.low)) }
		if low then lines[2] = { "Lowest price while watched", low == high and Money(low) or (Money(low) .. " to " .. Money(high)) } end
	end
	for i, line in ipairs(d.wl) do
		line.what:SetText(lines[i] and lines[i][1] or "")
		line.where:SetText(lines[i] and lines[i][2] or "")
		line.what:SetShown(lines[i] ~= nil)
		line.where:SetShown(lines[i] ~= nil)
	end

	-- three figures, the last the one it is about
	local counted = (f and f.n > 0) and true or false
	local y = SHOP_TOP + TRAIL_TALL + 15 + 12 + 2 * SHOP_STEP + 12
	local labels = { "TAKEN DOWN", "NEW", "LEFT AT THE FRONT" }
	local values = counted and { tostring(f.pulled), tostring(f.added), tostring(f.front) } or {}
	for i, t in ipairs(d.sums) do
		t.label:SetText(labels[i])
		t.label:ClearAllPoints()
		t.label:SetPoint("TOPLEFT", t.x, -y)
		t.value:ClearAllPoints()
		t.value:SetPoint("BOTTOMLEFT", d, "TOPLEFT", t.x, -(y + 32))
		t.value:SetText(values[i] or "")
		t.label:SetShown(counted)
		t.value:SetShown(counted)
	end

	local note = {}
	if item.deaf then
		note[#note + 1] = "|cffff5c4dThe auction house does not answer for this item: only items that stack can be watched.|r"
	end
	if not w.on then
		note[#note + 1] = "|cffff5c4dWatching is switched off: /ledger watch on (and /ledger live on).|r"
	end
	if counted then
		note[#note + 1] = "Left at the front is bought, or taken down by the cheapest seller: the game does not say which."
		if f.front > 0 then note[#note + 1] = ("They stood at %s each on average."):format(Money(f.money / f.front)) end
		if f.secs < WATCH_LONG then note[#note + 1] = "Watched under half an hour: too little to go by yet." end
	else
		note[#note + 1] = "It is read every minute or two while the auction house is open, also with this list closed."
	end
	-- what making it would leave, by the AH view's own sum
	local best
	for _, e in ipairs(ML.Entries("ah")) do
		if e.item == item.id and (not best or e.profit > best.profit) then best = e end
	end
	if best then
		note[#note + 1] = ("%s would leave +%s %s%s."):format(best.name, Money(best.profit),
			best.wait and best.wait > 0 and ("once per " .. Long(best.wait)) or "a craft", best.learned and "" or " (not learned)")
	end
	d.note:SetText(table.concat(note, "\n"))
end

WatchView = function()
	local DB = ML.DB
	local w = ML.Watch(DB.watchZone)
	local long, short = {}, {}
	for _, item in ipairs(w.items) do
		local f = item.f
		if f and f.n > 0 and f.secs >= WATCH_LONG then
			item.rate = f.front / f.secs * 3600
			long[#long + 1] = item
		else
			short[#short + 1] = item
		end
	end
	table.sort(long, function(a, b)
		if a.rate ~= b.rate then return a.rate > b.rate end
		return a.id < b.id
	end)
	table.sort(short, function(a, b)
		local x, y = a.f and a.f.secs or -1, b.f and b.f.secs or -1
		if x ~= y then return x > y end
		return a.id < b.id
	end)
	items = {}
	for _, item in ipairs(long) do items[#items + 1] = { watch = item } end
	if #short > 0 then
		items[#items + 1] = { label = "WATCHED UNDER HALF AN HOUR" }
		for _, item in ipairs(short) do items[#items + 1] = { watch = item } end
	end

	local chosen
	for _, item in ipairs(w.items) do
		if item.id == watchPicked then chosen = item end
	end
	if not chosen then
		chosen = long[1] or short[1]
		watchPicked = chosen and chosen.id or nil
	end

	local open = W.AuctionHouseOpen()
	if not w.on then
		frame.scan:SetText("|cffff5c4dwatching is switched off|r")
	elseif #w.items == 0 then
		frame.scan:SetText("")
	elseif open then
		frame.scan:SetText(("%d items, read every %d sec"):format(#w.items, w.every))
	else
		frame.scan:SetText(("%d items, read while the auction house is open"):format(#w.items))
	end

	offset = math.max(0, math.min(offset, #items - ROWS))
	for i, r in ipairs(rows) do
		local item = items[i + offset]
		local it = item and item.watch
		r.entry, r.pick, r.item, r.watch, r.back, r.mapTo, r.tip = nil, nil, nil, nil, nil, nil, nil
		r.label:SetTextColor(0.56, 0.54, 0.49)
		if it then
			local f, gold = it.f, it.rate ~= nil
			r.watch, r.item = it.id, it.id
			r.icon:SetTexture(ML.ItemIcon(it.id))
			r.icon:Show()
			r.bg:Show()
			Shade(r.bg, "HORIZONTAL", gold and GOLD or GREY)
			r.name:SetText(ML.ItemName(it.id))
			r.who:SetText("")
			local value
			if gold then
				value = Rate(it.rate) .. " /h"
			elseif it.deaf then
				value = "cannot be read"
			elseif not f then
				value = "not read yet"
			elseif f.n == 0 then
				value = "read once"
			else
				value = Long(f.secs)
			end
			r.value:SetText(value)
			r.name:SetTextColor(gold and 1 or 0.74, gold and 0.96 or 0.74, gold and 0.90 or 0.79)
			r.label:SetText("")
			for _, t in ipairs(r.edge) do t:SetShown(it.id == watchPicked) end
			r:Show()
		elseif item then
			r.icon:Hide()
			r.bg:Hide()
			r.name:SetText("")
			r.who:SetText("")
			r.value:SetText("")
			r.label:SetText(item.label)
			for _, t in ipairs(r.edge) do t:Hide() end
			r:Show()
		else
			r:Hide()
		end
	end

	frame.empty:SetText(#items == 0 and "Nothing is watched yet.\nPICK FOR ME chooses the items from what this character can make. Or shift-click an item, in your bags or anywhere, while this view is on show.\nWhat you put up on the auction house yourself is watched by itself." or "")
	-- PICK FOR ME under the last row, where there is room for it
	local slot = #items == 0 and 6 or (#items - offset)
	if slot < ROWS then
		frame.pick:ClearAllPoints()
		frame.pick:SetPoint("TOPLEFT", 10, -(LIST_TOP + slot * (LINE + GAP) + 8))
		frame.pick:Show()
	end
	local hint = ""
	if #items > ROWS then
		hint = ("%d-%d of %d, scroll for more"):format(offset + 1, math.min(offset + ROWS, #items), #items)
	elseif #items > 0 then
		hint = "Shift-click any item to add it. /h: left at the front per hour watched."
	end
	frame.hint:SetText(hint)

	DrawWatch(w, chosen)
end

-- STOP WATCHING: the item on the right goes off the watch; what was read of it is kept.
---------------------------------------------------------------------------
-- The COOLDOWNS view
---------------------------------------------------------------------------
-- Every recipe with a cooldown of all characters in one place (0.26.0). The user did not
-- like finding them as "in 31 h" behind a profit in the AH view and picked variant A of
-- two (claude.ai/artifact/WceigTguZBSKyRBP1wpF6v, 2026-12-15): a view of its own. Left per
-- character the long ones (20 h and more), the ready ones first, with a small bar of how
-- far each has run; the short ones under a line of their own. Right the picked one: a long
-- bar from the last craft to ready, the two moments, and what it leaves on the auction
-- house. Two states, as everywhere: gold is ready, grey is waiting.
local function CoolKey(c) return c.who .. ":" .. c.id end

-- "23 h", "1 d 18 h", "40 min": ML.Until without its "in"
local function Left(left) return (ML.Until(left):gsub("^in ", "")) end

-- a moment on the bar: the day's name within the week, else the date
local function Moment(t)
	if math.abs(t - time()) < 6 * 86400 then return date("%A %H:%M", t):upper() end
	return date("%d %b %H:%M", t):upper()
end

local function DrawCool(c)
	local d = frame.detail
	frame.shown, frame.level = nil, nil -- SHOP ON AH and MAX of the profit view have nothing to act on
	HideWatch(d)
	if not c then
		d:Hide()
		return
	end
	d:Show()
	d.bar:Hide()
	d.lbar:Hide()
	d.later:Hide()
	d.map:Hide()
	d.link:Hide()
	if copy then copy:Hide() end
	for _, s in ipairs(shop) do s:Hide() end

	local now = time()
	d.icon:SetTexture(c.icon or ML.ItemIcon(c.item))
	d.tip = { item = c.item, spell = c.id }
	d.title:SetText(c.name)
	d.cwho:SetText(c.who .. " · " .. c.prof)
	d.cwho:Show()

	-- the long bar: from when it was made to when it can be made again
	local big = d.cbig
	big:Show()
	local done, from, to = 0, "NOT SEEN RUNNING YET", ""
	if c.left == 0 then
		done = 1
		to = (c.ready and c.ready > 0) and ("READY SINCE " .. Moment(c.ready)) or "READY"
		from = (c.ready and c.ready > 0) and ("MADE " .. Moment(c.ready - c.wait)) or ""
	elseif c.left then
		done = math.max(0, math.min(1, 1 - c.left / c.wait))
		from = "MADE " .. Moment(c.ready - c.wait)
		to = "READY " .. Moment(c.ready)
	end
	big.fill:SetWidth(math.max(1, math.floor(WIDE * done + 0.5)))
	if c.left == 0 then big.fill:SetColorTexture(0.95, 0.76, 0.31, 1) else big.fill:SetColorTexture(0.45, 0.46, 0.52, 1) end
	big.fill:SetShown(c.left ~= nil)
	big.from:SetText(from)
	big.to:SetText(to)

	local known = c.by == "cast" and ("your craft, " .. ML.Ago(now - (c.at or now)))
		or c.by == "client" and ("the profession window, " .. ML.Ago(now - (c.at or now))) or "nothing yet"
	local lines = {
		{ "Again", c.left == nil and "not known" or c.left == 0 and "ready now" or ML.Until(c.left) },
		{ "Once per", Long(c.wait) },
		{ "Known from", known },
	}
	for i, line in ipairs(d.cl) do
		line.what:SetText(lines[i][1])
		line.where:SetText(lines[i][2])
		line.what:Show()
		line.where:Show()
	end

	-- what one leaves, by the AH view's own sum
	local e
	for _, x in ipairs(ML.Entries("ah")) do
		if x.who == c.who and x.id == c.id then e = x end
	end
	local y = SHOP_TOP + 10 + 5 + 12 + 14 + 3 * SHOP_STEP + 12
	local labels = { "COST", "AH PAYS, LESS 5%", "PROFIT" }
	local values = e and { Money(e.cost), Money(e.income), "+" .. Money(e.profit) } or {}
	for i, t in ipairs(d.sums) do
		t.label:SetText(labels[i])
		t.label:ClearAllPoints()
		t.label:SetPoint("TOPLEFT", t.x, -y)
		t.value:ClearAllPoints()
		t.value:SetPoint("BOTTOMLEFT", d, "TOPLEFT", t.x, -(y + 32))
		t.value:SetText(values[i] or "")
		t.label:SetShown(e ~= nil)
		t.value:SetShown(e ~= nil)
	end

	local note = {}
	if c.left == nil then
		note[#note + 1] = "Open its profession window on " .. c.who .. ", or make it once, and its cooldown shows here."
	elseif c.left == 0 and c.who ~= ML.Me() then
		note[#note + 1] = "|cfff2c24fReady: log on to " .. c.who .. " to make it.|r"
	end
	if not e then
		note[#note + 1] = "It does not pay on the auction house at the last scan's prices, or nothing of it was listed."
	end
	note[#note + 1] = "The game shows a cooldown only in that character's own profession window. This list keeps the last one seen, of every character."
	d.note:SetText(table.concat(note, "\n"))
end

CoolView = function()
	local me = ML.Me()
	local long, short, whoOrder = {}, {}, {}
	for _, c in ipairs(ML.CooldownBook()) do
		if c.wait >= ML.COOL_SAY then
			if not long[c.who] then
				long[c.who] = {}
				whoOrder[#whoOrder + 1] = c.who
			end
			table.insert(long[c.who], c)
		else
			short[#short + 1] = c
		end
	end
	-- ready first, then what is left, never seen last
	local function Sooner(a, b)
		local x, y = a.left or math.huge, b.left or math.huge
		if x ~= y then return x < y end
		if a.who ~= b.who then return a.who < b.who end
		return a.name < b.name
	end
	table.sort(whoOrder, function(a, b)
		if (a == me) ~= (b == me) then return a == me end
		return a < b
	end)
	items = {}
	local all, ready, soon = {}, 0, nil
	for _, who in ipairs(whoOrder) do
		table.sort(long[who], Sooner)
		items[#items + 1] = { label = who:upper() }
		for _, c in ipairs(long[who]) do
			items[#items + 1] = { cool = c }
			all[#all + 1] = c
			if c.left == 0 then ready = ready + 1 elseif c.left and (not soon or c.left < soon) then soon = c.left end
		end
	end
	if #short > 0 then
		table.sort(short, Sooner)
		items[#items + 1] = { label = "SHORTER THAN 20 H" }
		for _, c in ipairs(short) do
			items[#items + 1] = { cool = c, short = true }
			all[#all + 1] = c
		end
	end

	local chosen
	for _, c in ipairs(all) do
		if CoolKey(c) == coolPicked then chosen = c end
	end
	if not chosen then
		chosen = all[1]
		coolPicked = chosen and CoolKey(chosen) or nil
	end

	if #all == 0 then
		frame.scan:SetText("")
	elseif soon then
		frame.scan:SetText(("%d ready, the next in %s"):format(ready, Left(soon)))
	else
		frame.scan:SetText(("%d ready"):format(ready))
	end

	offset = math.max(0, math.min(offset, #items - ROWS))
	for i, r in ipairs(rows) do
		local item = items[i + offset]
		local c = item and item.cool
		r.entry, r.pick, r.item, r.watch, r.back, r.mapTo, r.tip = nil, nil, nil, nil, nil, nil, nil
		r.label:SetTextColor(0.56, 0.54, 0.49)
		if c then
			local isReady = c.left == 0
			r.cool, r.item = CoolKey(c), c.item
			r.icon:SetTexture(c.icon or ML.ItemIcon(c.item))
			r.icon:Show()
			r.bg:Show()
			Shade(r.bg, "HORIZONTAL", isReady and GOLD or c.left and GREY or DIM)
			-- "Transmute: " is said by the icon and the right side; the list keeps the rest
			r.name:SetText((c.name:gsub("^Transmute: ", "")))
			r.name:SetTextColor(isReady and 1 or 0.74, isReady and 0.96 or 0.74, isReady and 0.90 or 0.79)
			r.who:SetText(item.short and First(c.who) or "")
			r.value:SetText(c.left == nil and "not seen" or isReady and "ready" or Left(c.left))
			r.label:SetText("")
			if not item.short and c.left then
				local done = isReady and 1 or math.max(0, math.min(1, 1 - c.left / c.wait))
				r.meter.fill:SetWidth(math.max(1, math.floor(64 * done + 0.5)))
				if isReady then r.meter.fill:SetColorTexture(0.95, 0.76, 0.31, 1) else r.meter.fill:SetColorTexture(0.45, 0.46, 0.52, 1) end
				r.meter:Show()
			end
			for _, t in ipairs(r.edge) do t:SetShown(r.cool == coolPicked) end
			r:Show()
		elseif item then
			r.icon:Hide()
			r.bg:Hide()
			r.name:SetText("")
			r.who:SetText("")
			r.value:SetText("")
			r.label:SetText(item.label)
			for _, t in ipairs(r.edge) do t:Hide() end
			r:Show()
		else
			r:Hide()
		end
	end

	frame.empty:SetText(#items == 0 and "No cooldowns yet.\nA recipe with a cooldown of an hour or more shows here once it is learned and its profession window was open on that character: transmutes, Mooncloth and the like." or "")
	if #items > ROWS then
		frame.hint:SetText(("%d-%d of %d, scroll for more"):format(offset + 1, math.min(offset + ROWS, #items), #items))
	elseif #all > 0 then
		frame.hint:SetText("Kept per character, also while you play another.")
	else
		frame.hint:SetText("")
	end

	DrawCool(chosen)
end

function W.StopWatching()
	if not (frame and watchPicked and ML.WatchDrop) then return end
	ML.WatchDrop(watchPicked)
	watchPicked = nil
	W.Refresh()
end

---------------------------------------------------------------------------
-- The LEVEL view
---------------------------------------------------------------------------
-- The step on the right: what to buy for it, or for the whole route.
local function DrawLevel(plan, index)
	local d, DB, Lv = frame.detail, ML.DB, ML.Level
	HideWatch(d)
	frame.shown, frame.level = nil, nil -- SHOP ON AH and MAX of the profit view have nothing to act on
	local step = plan and index and plan.steps[index]
	if not (step and step.row) then
		d:Hide()
		return
	end
	d:Show()
	d.bar:Hide()
	d.later:Hide()
	d.map:Hide()
	d.link:Hide()
	d.lbar:Show()
	if copy then copy:Hide() end
	for _, t in ipairs(d.sums) do
		t.label:Show()
		t.value:Show()
	end

	local row = step.row
	local n = step.buy
	d.icon:SetTexture(row.icon or ML.ItemIcon(row.item))
	d.tip = { item = row.item, spell = row.id }
	d.title:SetText(("%s  %sx%d"):format(row.name, step.sure and "" or "about ", n))
	local all = DB.levelScope == "all"
	d.scopes.step:Say("THIS STEP")
	d.scopes.all:Say("TO")
	frame.levelPlan = plan
	if not d.goal:HasFocus() then d.goal:SetText(tostring(plan.goal or plan.blocked or plan.to)) end -- not while it is typed in
	d.scopes.step:On(not all)
	d.scopes.all:On(all)

	local list, _, back, crafts = Lv.Shopping(plan, (not all) and index or nil)
	frame.level = { list = list, id = row.id }
	local fromAuction = false
	for _, line in ipairs(list) do fromAuction = fromAuction or (line.from == "AH" and line.buy > 0) end
	d.lshop:SetShown(fromAuction)
	d.lshop:On(W.AuctionHouseOpen())
	d.open:SetShown(C_TradeSkillUI ~= nil and type(C_TradeSkillUI.OpenRecipe) == "function")
	-- a recipe still to learn: the trainer who teaches it, as a map pin (0.19.0)
	local trainer = not row.known and not (row.far and not row.rank) and Lv.Trainer(plan.prof, row.rank or Lv.RankFor(row.learn), row.npc) or nil
	d.lmap.to = trainer
	d.lmap:SetShown(trainer ~= nil)

	-- with the auction house open: what these amounts really cost there, cheapest first
	local live = DB.live and W.AuctionHouseOpen()
	local liveAll, waiting = live, false
	if live then
		local ids = {}
		for _, line in ipairs(list) do
			if line.from == "AH" and line.buy > 0 then ids[#ids + 1] = line.id end
		end
		ML.WantLadder(ids)
	end

	local total = 0
	for _, line in ipairs(list) do
		-- the sum counts every line, also the ones the block has no room to list
		local price = line.buy * line.unit
		if line.from == "AH" and line.buy > 0 then
			local l = live and ML.Ladder(line.id)
			if l then
				local c, got = Climb(l, line.buy, math.huge)
				line.listed, line.got = c, got
				if got >= line.buy then price = c else liveAll = false end
			else
				liveAll = false
				if live then waiting = true end
			end
		end
		total = total + price
		line.price = price
	end
	local note = {}
	if not row.known then
		local at = math.max(row.learn, 1)
		if row.kind == 0 then
			note[#note + 1] = ("|cff6fa8dcNot learned yet: %s teaches it at skill %d%s.|r"):format(row.npc or "a trainer", at, row.fee and (" for " .. Money(row.fee)) or "")
		elseif row.far then
			-- not on the list of the trainer that was read (0.24.0)
			note[#note + 1] = (row.rank and "|cff6fa8dcNot learned yet, and %s does not teach it. The %s trainer may, around skill %d (a guess).|r"
				or "|cff6fa8dcNot learned yet, and %s does not teach it%s. Another trainer may, around skill %d (a guess): who is not known.|r"):format(row.notAt or "the trainer read", row.rank or "", at)
		else
			note[#note + 1] = ("|cff6fa8dcNot learned yet: a trainer should teach it around skill %d (a guess: check at the trainer).|r"):format(at)
		end
		if trainer then note[#note + 1] = ("Trainer: %s (MAP puts a pin on it)."):format(Lv.Spot(trainer)) end
	end
	if all then
		note[#note + 1] = ("The route from %d to %d: about %d crafts, counted on the safe side."):format(plan.from, plan.blocked or plan.to, crafts)
	elseif step.green then
		note[#note + 1] = ("|cffff5c4dGreen here: few crafts give a point, and nothing else you know or a trainer teaches does.|r Counted on the safe side: about %d crafts."):format(n)
	elseif not step.sure then
		note[#note + 1] = ("It is yellow from %d: not every craft gives a point. Counted on the safe side: about %d crafts, often a few less."):format(row.y, n)
	end
	if row.enchant and not all then
		note[#note + 1] = "An enchant: cast it on an item of your own that fits, the same one again and again."
	end
	local makes = {}
	for id in pairs(row.makes or {}) do makes[#makes + 1] = ML.ItemName(id) end
	if #makes > 0 and not all then
		table.sort(makes)
		note[#note + 1] = "You make part of it yourself first: " .. table.concat(makes, ", ") .. "."
	end
	if waiting then note[#note + 1] = "Reading the auction house's prices..." end
	-- the note first: the lines get the room it leaves
	local fit = Fit(table.concat(note, "\n"), LEVEL_SHOP)
	local shown = math.min(#list, fit)
	if #list > fit then shown = fit - 1 end
	for i, s in ipairs(shop) do
		local line = list[i]
		s.id, s.tips = nil, nil
		if line and i <= shown then
			local name, tips, where = ML.ItemName(line.id), {}, ""
			s.id = line.id
			s.icon:SetTexture(ML.ItemIcon(line.id))
			s.icon:Show()
			if line.buy == 0 then
				s.what:SetText(("|cff8f8f96%d %s|r"):format(line.n, name))
				where = "in your bags"
				tips[1] = ("The crafts take %d and you carry them."):format(line.n)
			else
				s.what:SetText(line.buy .. " " .. name .. (line.have > 0 and (" |cff8f8f96(have %d)|r"):format(line.have) or ""))
				if line.have > 0 then tips[#tips + 1] = ("The crafts take %d; you carry %d of them."):format(line.n, line.have) end
				if line.from == "AH" then
					if line.got and line.got < line.buy then
						where = ("|cffff5c4dAH has only %d|r"):format(line.got)
						tips[#tips + 1] = ("The auction house lists %d of the %d you need."):format(line.got, line.buy)
					elseif line.listed then
						where = "AH " .. Money(line.listed)
						tips[#tips + 1] = ("Listed now: these %d cost %s together."):format(line.buy, Money(line.listed))
					else
						where = "AH " .. Money(line.price)
						tips[#tips + 1] = ("Lowest price in the scan: %s each. A large amount costs more than that."):format(Money(line.unit))
					end
				else
					where = "vendor, " .. (line.guess and "about " or "") .. Money(line.price)
					tips[#tips + 1] = line.guess and "A vendor's list price. Open that vendor once and your own price counts." or ("A vendor sells it for %s each."):format(Money(line.unit))
				end
			end
			s.where:SetText(where)
			s.tips = tips
			s:Show()
		elseif i == shown + 1 and #list > shown then
			s.icon:Hide()
			s.what:SetText(("and %d more"):format(#list - shown))
			s.where:SetText("SHOP ON AH takes them all")
			s:Show()
		else
			s:Hide()
		end
	end

	local y = SHOP_TOP + math.min(#list, fit) * SHOP_STEP + 12
	local net = total - back
	d.sums[1].label:SetText((liveAll and fromAuction) and "COST, AS LISTED NOW" or "COST")
	d.sums[2].label:SetText("VENDOR PAYS")
	d.sums[3].label:SetText(net < 0 and "LEAVES" or "NET COST")
	local values = { Money(total), Money(back), Money(math.abs(net)) }
	for i, t in ipairs(d.sums) do
		t.label:ClearAllPoints()
		t.label:SetPoint("TOPLEFT", t.x, -y)
		t.value:ClearAllPoints()
		t.value:SetPoint("BOTTOMLEFT", d, "TOPLEFT", t.x, -(y + 32))
		t.value:SetText(values[i])
	end

end

-- The route as the list on the left, and the step that is picked on the right.
LevelView = function()
	local DB, Lv = ML.DB, ML.Level
	local me = ML.Me()
	local stale, days = Prices(0, 0)
	local plan = DB.levelProf and Lv.Plan(me, DB.levelProf) or nil
	items = {}
	local first, firstIndex
	if plan then
		first, firstIndex = Lv.First(plan)
		local said = {}
		if plan.visit then
			items[#items + 1] = { blue = true, label = ("NOW: VISIT THE %s TRAINER (LIST NOT READ YET)"):format(plan.visit.rank:upper()),
				place = Lv.Trainer(plan.prof, plan.visit.rank) }
		end
		for i, step in ipairs(plan.steps) do
			if step.cap then
				-- a click puts the rank's trainer on the map (0.19.0)
				items[#items + 1] = { blue = true, label = ("AT %d: TRAIN %s (FROM SKILL %d, LEVEL %d)"):format(step.at, step.cap.rank:upper(), step.cap.skill, step.cap.level),
					place = Lv.Trainer(plan.prof, step.cap.rank) }
			else
				local row = step.row
				if not row.known and not said[row.id] then
					said[row.id] = true
					local at = math.max(row.learn, 1)
					local when = at <= plan.from and "NOW" or ((row.kind == 0 and "AT " or "AT ABOUT ") .. at)
					local who = row.far and ((row.rank or "another"):upper() .. " TRAINER (A GUESS)") or "TRAINER"
					items[#items + 1] = { blue = true, label = ("%s: %s, %s%s"):format(when, who, row.name:upper(), row.fee and ("  " .. Short(row.fee)) or ""),
						place = not (row.far and not row.rank) and Lv.Trainer(plan.prof, row.rank or Lv.RankFor(row.learn), row.npc) or nil }
				end
				items[#items + 1] = { step = step, index = i }
			end
		end
		if plan.blocked then
			items[#items + 1] = { label = ("FROM %d: NOTHING YOU KNOW OR A TRAINER TEACHES GIVES A POINT"):format(plan.blocked) }
		end
		-- what a tool not in the bags left out (0.20.0): one grey line per tool, the
		-- recipes in its tooltip; it comes back by itself when the tool is in the bags
		for _, t in ipairs(plan.lacking or {}) do
			local tip = { ("Left out of the route: %d recipe%s that ask%s a %s, which is not in your bags."):format(#t.names, #t.names == 1 and "" or "s", #t.names == 1 and "s" or "", t.tool) }
			for _, name in ipairs(t.names) do tip[#tip + 1] = name end
			tip[#tip + 1] = ("With the %s in your bags %s again."):format(t.tool, #t.names == 1 and "it counts" or "they count")
			items[#items + 1] = { label = ("NO %s IN YOUR BAGS: %d LEFT OUT"):format(t.tool:upper(), #t.names), tip = tip }
		end
		-- what he told the route to leave out, last: a click brings one back
		if #(plan.avoided or {}) > 0 then
			items[#items + 1] = { label = "AVOIDED: CLICK ONE TO USE IT AGAIN" }
			for _, row in ipairs(plan.avoided) do items[#items + 1] = { avoided = row } end
		end
	end

	-- the step on the right: the one clicked while it is still in the route, else the first
	local chosen
	if plan and levelPicked then
		for i, step in ipairs(plan.steps) do
			if not chosen and step.row and step.row.id == levelPicked then chosen = i end
		end
	end
	if not chosen then chosen, levelPicked = firstIndex, nil end

	offset = math.max(0, math.min(offset, #items - ROWS))
	for i, r in ipairs(rows) do
		local item = items[i + offset]
		r.entry, r.pick, r.item, r.watch, r.back = nil, nil, nil, nil, nil
		r.mapTo = item and item.place or nil
		r.tip = item and item.tip or nil
		if item and item.avoided then
			local row = item.avoided
			r.back = row.id
			r.icon:SetTexture(row.icon or ML.ItemIcon(row.item))
			r.icon:Show()
			r.bg:Show()
			Shade(r.bg, "HORIZONTAL", DIM)
			r.name:SetText(row.name)
			r.name:SetTextColor(0.56, 0.54, 0.49)
			r.who:SetText("")
			r.value:SetText("")
			r.label:SetText("")
			for _, t in ipairs(r.edge) do t:Hide() end
			r:Show()
		elseif item and item.step then
			local step, row = item.step, item.step.row
			local now = item.index == firstIndex
			r.pick, r.item = row.id, row.item
			r.icon:SetTexture(row.icon or ML.ItemIcon(row.item))
			r.icon:Show()
			r.bg:Show()
			Shade(r.bg, "HORIZONTAL", now and GOLD or (row.known and GREY or DIM))
			r.name:SetText(row.name)
			r.who:SetText(step.a .. "-" .. step.b)
			r.value:SetText((step.sure and "x" or "~") .. step.buy)
			r.name:SetTextColor(now and 1 or 0.74, now and 0.96 or 0.74, now and 0.90 or 0.79)
			r.label:SetText("")
			for _, t in ipairs(r.edge) do t:SetShown(item.index == chosen) end
			r:Show()
		elseif item then
			r.icon:Hide()
			r.bg:Hide()
			r.name:SetText("")
			r.who:SetText("")
			r.value:SetText("")
			r.label:SetText(item.label)
			if item.blue then r.label:SetTextColor(0.44, 0.66, 0.86) else r.label:SetTextColor(0.56, 0.54, 0.49) end
			for _, t in ipairs(r.edge) do t:Hide() end
			r:Show()
		else
			r:Hide()
		end
	end

	local message = ""
	if not plan then
		if not ML.HasPrices() then
			message = "Auctionator is not loaded, so there are no prices to count with."
		elseif not DB.chars[me] then
			message = "Nothing read yet on this character.\nOpen each of its profession windows once; the recipes are read from it."
		else
			message = "No route to show.\nNone of this character's professions has recipes the list can count with."
		end
	elseif not first and #(plan.avoided or {}) == 0 and #(plan.lacking or {}) == 0 then -- with recipes listed as left out, the list itself says it
		if plan.blocked then
			message = ("%s is at %d and nothing you know or a trainer teaches gives a point from there.\nA recipe from a plan you buy or find is not in the route."):format(plan.prof, plan.from)
		else
			message = ("%s is at %d: nothing left to level."):format(plan.prof, plan.from)
		end
	end
	frame.empty:SetText(message)

	local hint = ""
	if stale and plan then
		hint = ("|cffff5c4dPrices over %d days old are not counted: do a full scan.|r"):format(days)
	elseif plan and first then
		hint = ("%s %d/%d, the route to %d"):format(plan.prof, plan.from, plan.max, plan.blocked or plan.to)
		if #items > ROWS then hint = hint .. (", %d-%d of %d, scroll for more"):format(offset + 1, math.min(offset + ROWS, #items), #items) end
	end
	frame.hint:SetText(hint)

	DrawLevel(plan, chosen)
end

-- SHOP ON AH of the LEVEL view: what is left to buy for the step or the route on show.
function W.LevelShop()
	local lv = frame and frame.level
	if lv then ML.Level.Shop(lv.list) end
end

-- AVOID: the recipe of the step on show out of this character's route.
function W.Avoid()
	local lv = frame and frame.level
	if not lv then return end
	ML.Level.Avoid(ML.Me(), lv.id, true)
	levelPicked = nil
	W.Refresh()
end

-- OPEN: the game's profession window on the recipe of the step on show.
function W.OpenRecipe()
	local lv = frame and frame.level
	if not lv then return end
	local T = C_TradeSkillUI
	if not (T and type(T.OpenRecipe) == "function") then
		ML.Print("this client cannot open a recipe from here.")
		return
	end
	local ok, err = pcall(T.OpenRecipe, lv.id)
	if not ML.DB.probe.openRecipe then
		ML.DB.probe.openRecipe = ok and "called" or tostring(err)
		ML.Log("open recipe: " .. ML.DB.probe.openRecipe)
	end
	if not ok then ML.Print("the game did not open that recipe.") end
end

-- Shows the list, whatever it was (for /ledger level).
function W.Open()
	if not frame then Build() end
	frame:Show()
	W.Refresh()
end

-- The recipe on the right while the list is open, or nil.
function W.Shown()
	return frame and frame:IsShown() and frame.shown or nil
end

function W.AuctionHouseOpen()
	return (AuctionHouseFrame and AuctionHouseFrame:IsShown()) and true or false
end

-- The auction materials of the recipe on the right, for the chosen amount, as a search in
-- Auctionator's Shopping tab: exact name, the amount to buy, and the ceiling as the
-- highest price. Auctionator only checks an item's cheapest listing against that price,
-- so the rows above the ceiling still show in its buy window; the user picks where to stop.
-- "again" is true when it goes out by itself because the amount changed (W.Follow).
function W.Shop(again)
	local e = frame and frame.shown
	if not e then return end
	if not W.AuctionHouseOpen() then
		frame.shopped = nil
		if not again then ML.Print("open the auction house first.") end
		return
	end
	local A = Auctionator and Auctionator.API and Auctionator.API.v1
	if not (A and A.MultiSearchAdvanced) then
		ML.Print("this Auctionator has no search to hand the list to.")
		return
	end
	-- the full amount of MAKE, whatever the bags hold (0.18.1, see DrawDetail)
	local times = e.transmute and 1 or ML.DB.times
	local terms, said = {}, {}
	for _, b in ipairs(e.buys) do
		local name = ML.ItemName(b.id)
		if b.from == "AH" and not name:find("^item %d+$") then
			local amount = Count(b.n * times)
			if amount > 0 then
				terms[#terms + 1] = { searchString = name, isExact = true, quantity = amount, maxPrice = b.ceiling }
				said[#said + 1] = ("%d %s up to %s"):format(amount, name, Money(b.ceiling))
			end
		end
	end
	if #terms == 0 then
		ML.Log("shop: nothing of this recipe comes from the auction house")
		ML.Print("nothing of this recipe comes from the auction house.")
		return
	end
	local ok, err = pcall(A.MultiSearchAdvanced, "MethoxLedger", terms)
	if ok then
		frame.shopped = { id = e.id, who = e.who, n = times }
		ML.Log((again and "shop, amount changed: " or "shop: ") .. table.concat(said, ", "))
		ML.Print("shopping for " .. table.concat(said, ", ") .. ".")
	else
		frame.shopped = nil
		ML.Log("shop failed: " .. tostring(err))
		ML.Print("Auctionator did not take the search (see /ledger status).")
	end
end

-- After SHOP ON AH the search in Auctionator follows the amount: change it here (the
-- stepper, MAX) and the same search goes out again with the new amounts, once the
-- clicking has stopped. Only for the recipe that was shopped for, and only while the
-- auction house stays open. The user asked for it (2026-11-22): the amount in
-- Auctionator's buy window was the one from the moment SHOP ON AH was clicked.
function W.Follow()
	local e, was = frame and frame.shown, frame and frame.shopped
	if not (e and was and was.id == e.id and was.who == e.who and W.AuctionHouseOpen()) then return end
	if was.n == ML.DB.times then return end
	local turn = (frame.follow or 0) + 1
	frame.follow = turn
	C_Timer.After(0.6, function()
		if frame.follow == turn and frame:IsShown() then W.Shop(true) end
	end)
end

-- The auction house closed: a search handed over there is over.
function W.AuctionClosed()
	if frame then frame.shopped, frame.maxed = nil, nil end
end

-- MAX: the amount becomes the most crafts the gold in the purse buys the materials for.
function W.Max()
	local e = frame and frame.shown
	if not (e and e.learned) or e.transmute then return end
	if frame.detail then frame.detail.count:ClearFocus() frame.detail.goal:ClearFocus() end
	if not W.AuctionHouseOpen() then
		ML.Print("open the auction house first: the most you can make is counted on what is listed there.")
		return
	end
	local keep = ML.DB.keep or 0 -- room to move: for a repair, a flight, the next thing
	local purse = math.max(0, (ML.Call(GetMoney) or 0) - keep)
	local crafts, spent, why = MaxCrafts(e, purse)
	if why == "prices" then
		ML.Print("still reading the auction house's prices: try MAX again in a moment.")
		return
	end
	if crafts == 0 then
		ML.Print(why == "gold" and "your gold does not buy the materials for one craft."
			or why == "pays" and "at the prices listed now this does not pay."
			or "the auction house does not list the materials for one craft.")
		return
	end
	ML.DB.times = crafts
	frame.maxed = { id = e.id, who = e.who, n = crafts, spent = spent, purse = purse, keep = keep, why = why }
	ML.Log(("max: %d %s for %s of %s (%s)"):format(crafts, e.name, Money(spent), Money(purse), why))
	W.Refresh()
	W.Follow()
end

function W.Toggle()
	if not frame then Build() end
	if frame:IsShown() then
		frame:Hide()
	else
		frame:Show()
		W.Refresh()
	end
end

---------------------------------------------------------------------------
-- The button on the minimap
---------------------------------------------------------------------------
-- Built the way LibDBIcon builds the other addons' buttons on this client (same sizes,
-- same border), so it sits among them and looks like them. One button needs no library.
local mini

local function MiniPlace()
	local angle = math.rad(ML.DB.minimap.angle or 200)
	local x, y = math.cos(angle), math.sin(angle)
	local w, h = Minimap:GetWidth() / 2 + 5, Minimap:GetHeight() / 2 + 5
	local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
	if shape == "ROUND" then
		x, y = x * w, y * h
	else -- a map with corners: keep to its edge
		local dw, dh = math.sqrt(2 * w ^ 2) - 10, math.sqrt(2 * h ^ 2) - 10
		x = math.max(-w, math.min(x * dw, w))
		y = math.max(-h, math.min(y * dh, h))
	end
	mini:ClearAllPoints()
	mini:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

function W.Mini()
	local DB = ML.DB
	if type(DB.minimap) ~= "table" then DB.minimap = { angle = 200, show = true } end
	if not DB.minimap.show then
		if mini then mini:Hide() end
		return
	end
	if not Minimap then return end
	if not mini then
		mini = CreateFrame("Button", "MethoxLedgerMinimapButton", Minimap)
		mini:SetFrameStrata("MEDIUM")
		mini:SetFrameLevel(8)
		mini:SetSize(31, 31)
		mini:RegisterForClicks("AnyUp")
		mini:RegisterForDrag("LeftButton")
		mini:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
		local overlay = mini:CreateTexture(nil, "OVERLAY")
		overlay:SetSize(53, 53)
		overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
		overlay:SetPoint("TOPLEFT")
		local background = mini:CreateTexture(nil, "BACKGROUND")
		background:SetSize(20, 20)
		background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
		background:SetPoint("TOPLEFT", 7, -5)
		local icon = mini:CreateTexture(nil, "ARTWORK")
		icon:SetSize(17, 17)
		icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
		icon:SetPoint("TOPLEFT", 7, -6)
		mini:SetScript("OnClick", function() W.Toggle() end)
		mini:SetScript("OnDragStart", function(self)
			GameTooltip:Hide()
			self:SetScript("OnUpdate", function()
				local mx, my = Minimap:GetCenter()
				local px, py = GetCursorPosition()
				local scale = Minimap:GetEffectiveScale()
				ML.DB.minimap.angle = math.deg(math.atan2(py / scale - my, px / scale - mx)) % 360
				MiniPlace()
			end)
		end)
		mini:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
		mini:SetScript("OnEnter", function(self)
			local r = ML.Round()
			local net = r.sold - r.bought - r.ah
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			GameTooltip:AddLine("Methox Ledger")
			GameTooltip:AddLine("Click: open or close the list.", 1, 1, 1)
			GameTooltip:AddLine("This round: " .. (net >= 0 and "+" or "") .. Money(net), 1, 1, 1)
			-- the cooldowns of every character, the ready ones first and light
			local cools = ML.Cooldowns()
			for i = 1, math.min(#cools, 8) do
				local c = cools[i]
				local v = c.left == 0 and 1 or 0.7
				GameTooltip:AddDoubleLine(c.name .. " (" .. c.who .. ")", ML.Until(c.left), v, v, v, v, v, v)
			end
			if #cools > 8 then GameTooltip:AddLine(("and %d more cooldowns"):format(#cools - 8), 0.7, 0.7, 0.7) end
			GameTooltip:AddLine("Drag: move this button around the map.", 0.7, 0.7, 0.7)
			GameTooltip:Show()
		end)
		mini:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	MiniPlace()
	mini:Show()
end

-- The game's own list of addons by the minimap opens the list too.
function MethoxLedger_OnAddonCompartmentClick()
	if ML.DB and ML.Me() then W.Toggle() end
end
