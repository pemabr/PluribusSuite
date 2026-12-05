-- ============================================================================
-- Pluribus Self-Contained Error Logger & Copy-Paste Diagnostics Console
-- Captures Lua runtime errors (chaining Blizzard/BugSack safely without taint),
-- LUA_WARNING events, and PluribusUtils:Error calls into SavedVariables
-- (`PluribusCoreDB.errorLog`) and renders a clean Copy-Paste report window.
-- Slash commands: /plberrors, /errors, /pluribus errors
-- Strict Lua 5.1, 100% Blizzard-taint-free.
-- ============================================================================

PluribusErrorLogger = PluribusErrorLogger or {
	initialized = false,
	hookedHandler = false,
	prevHandler = nil,
	frame = nil,
	entries = {},       -- runtime cache synced with PluribusCoreDB.errorLog
	maxEntries = 100,
	captureAllAddons = false,
	compactMode = false,
	sessionCount = 0,
	_inCapture = false,
	_listeners = {},
}
_G.PluribusErrorLogger = PluribusErrorLogger

local function SafeStr(v)
	if v == nil then return "" end
	return tostring(v)
end

local function StripColorCodes(s)
	s = SafeStr(s)
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return s
end

local function IsPluribusRelated(msg, stack)
	local m = string.lower(SafeStr(msg))
	local st = string.lower(SafeStr(stack))
	if m:find("pluribus", 1, true) or st:find("pluribus", 1, true) then
		return true
	end
	return false
end

local function ExtractModuleName(msg, stack)
	local combined = SafeStr(msg) .. "\n" .. SafeStr(stack)
	local mod = combined:match("AddOns[/\\](Pluribus[^/\\:]+[/\\][^:%s]+)")
		or combined:match("(Pluribus[^/\\:%s]+)")
	return mod or "External/WoW"
end

function PluribusErrorLogger:GetStore()
	if type(_G.PluribusCoreDB) == "table" then
		if type(_G.PluribusCoreDB.errorLog) ~= "table" then
			_G.PluribusCoreDB.errorLog = {}
		end
		return _G.PluribusCoreDB.errorLog
	end
	return self.entries
end

function PluribusErrorLogger:SyncPendingToSavedVars()
	if type(_G.PluribusCoreDB) ~= "table" then return end
	if type(_G.PluribusCoreDB.errorLog) ~= "table" then
		_G.PluribusCoreDB.errorLog = {}
	end
	if self.entries and #self.entries > 0 and self.entries ~= _G.PluribusCoreDB.errorLog then
		local dst = _G.PluribusCoreDB.errorLog
		for _, e in ipairs(self.entries) do
			table.insert(dst, 1, e)
		end
		while #dst > self.maxEntries do
			table.remove(dst)
		end
		self.entries = dst
	else
		self.entries = _G.PluribusCoreDB.errorLog
	end
end

function PluribusErrorLogger:NotifyListeners()
	local total = self:GetCount()
	for _, fn in ipairs(self._listeners) do
		pcall(fn, total, self.sessionCount)
	end
end

function PluribusErrorLogger:OnChanged(fn)
	if type(fn) == "function" then
		table.insert(self._listeners, fn)
	end
end

function PluribusErrorLogger:GetCount()
	local list = self:GetStore()
	return type(list) == "table" and #list or 0
end

function PluribusErrorLogger:Record(kind, rawMessage, rawStack, forceKeep)
	if self._inCapture then return end
	self._inCapture = true

	local ok = pcall(function()
		local msg = StripColorCodes(rawMessage or "Unknown Lua Error")
		local stack = StripColorCodes(rawStack or (debugstack and debugstack(3, 14, 6)) or "")
		local isPlb = IsPluribusRelated(msg, stack)
		if not isPlb and not self.captureAllAddons and not forceKeep then
			return
		end

		local store = self:GetStore()
		local now = time and time() or 0
		local tsStr = date and date("%Y-%m-%d %H:%M:%S", now) or tostring(now)
		local topLine = stack:match("([^\r\n]+)") or ""
		local sig = SafeStr(kind) .. "|" .. msg:sub(1, 160) .. "|" .. topLine:sub(1, 120)

		for idx, existing in ipairs(store) do
			if existing.sig == sig then
				existing.count = (existing.count or 1) + 1
				existing.lastSeen = tsStr
				existing.lastTs = now
				table.remove(store, idx)
				table.insert(store, 1, existing)
				self.sessionCount = (self.sessionCount or 0) + 1
				return
			end
		end

		local wowVer, wowBuild, _, wowToc = "", "", "", 0
		if GetBuildInfo then
			local okB, v, b, _, toc = pcall(GetBuildInfo)
			if okB then wowVer, wowBuild, wowToc = SafeStr(v), SafeStr(b), tonumber(toc) or 0 end
		end
		local zone = (GetRealZoneText and GetRealZoneText()) or "Unknown"
		local inCombat = (InCombatLockdown and InCombatLockdown()) and true or false

		local entry = {
			sig = sig,
			kind = kind or "LUA_ERROR",
			module = ExtractModuleName(msg, stack),
			message = msg,
			stack = stack,
			count = 1,
			firstSeen = tsStr,
			lastSeen = tsStr,
			lastTs = now,
			wowVersion = wowVer .. " (" .. wowBuild .. ", toc " .. tostring(wowToc) .. ")",
			suiteVersion = SafeStr(_G.PLURIBUS_SUITE_VERSION or "2.2.0"),
			zone = zone,
			inCombat = inCombat,
			isPluribus = isPlb,
		}
		table.insert(store, 1, entry)
		while #store > self.maxEntries do
			table.remove(store)
		end
		self.sessionCount = (self.sessionCount or 0) + 1
	end)

	self._inCapture = false
	if ok then
		self:NotifyListeners()
		if self.frame and self.frame:IsVisible() then
			self:RefreshWindow()
		end
	end
end

function PluribusErrorLogger:Clear()
	local store = self:GetStore()
	for i = #store, 1, -1 do
		store[i] = nil
	end
	self.sessionCount = 0
	self:NotifyListeners()
	if self.frame and self.frame:IsVisible() then
		self:RefreshWindow()
	end
end

function PluribusErrorLogger:BuildCopyPasteReport(compact)
	local store = self:GetStore()
	local wowVer, wowBuild, _, wowToc = "?", "?", "", 0
	if GetBuildInfo then
		local okB, v, b, _, toc = pcall(GetBuildInfo)
		if okB then wowVer, wowBuild, wowToc = SafeStr(v), SafeStr(b), tonumber(toc) or 0 end
	end
	local locale = (GetLocale and GetLocale()) or "?"
	local playerClass = (UnitClass and select(2, UnitClass("player"))) or "?"
	local zone = (GetRealZoneText and GetRealZoneText()) or "?"
	local hiveState = (_G.PluribusHive and _G.PluribusHive.GetNetworkHealth and _G.PluribusHive:GetNetworkHealth().summary) or "n/a"

	local out = {}
	table.insert(out, "=== Pluribus Suite Error & Diagnostics Report ===")
	table.insert(out, string.format("Suite: v%s | WoW: %s (build %s, toc %d) | Locale: %s",
		SafeStr(_G.PLURIBUS_SUITE_VERSION or "2.2.0"), wowVer, wowBuild, wowToc, locale))
	table.insert(out, string.format("Context: Class=%s | Zone=%s | %s", SafeStr(playerClass), SafeStr(zone), SafeStr(hiveState)))
	table.insert(out, string.format("Logged Errors: %d (Session: %d) | Mode: %s",
		#store, self.sessionCount or 0, self.captureAllAddons and "All Addons" or "Pluribus Only"))
	table.insert(out, "=================================================")

	if #store == 0 then
		table.insert(out, "")
		table.insert(out, "Keine Fehler protokolliert! Alles läuft sauber ohne Lua-Fehler.")
		return table.concat(out, "\n")
	end

	local limit = compact and math.min(25, #store) or math.min(50, #store)
	for i = 1, limit do
		local e = store[i]
		table.insert(out, "")
		table.insert(out, string.format("#%d [%s] (x%d) %s — %s",
			i, SafeStr(e.kind), e.count or 1, SafeStr(e.lastSeen), SafeStr(e.module)))
		table.insert(out, string.format("Zone: %s | Combat: %s", SafeStr(e.zone), e.inCombat and "YES" or "NO"))
		table.insert(out, "Error: " .. SafeStr(e.message))
		if not compact and e.stack and e.stack ~= "" then
			table.insert(out, "Stack:")
			table.insert(out, e.stack)
		end
	end

	return table.concat(out, "\n")
end

-- ============================================================================
-- Copy-Paste Obsidian Diagnostics Window
-- ============================================================================
function PluribusErrorLogger:CreateWindow()
	if self.frame then return self.frame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local f = UI:CreateFrame("PluribusErrorLogWindow", UIParent, 720, 480, "Pluribus Error Log", "Copy-Paste Fehlerbericht & Diagnose (/plberrors)")
	f:SetPoint("CENTER")
	if f.feedbackBtn and UI.OpenIssueReporter then
		f.feedbackBtn:SetScript("OnClick", function()
			UI:OpenIssueReporter("Pluribus Error Log", "bug")
		end)
	end

	local body = f.content or f
	local yTop = f.content and -8 or -48

	-- Top toolbar (total width: 14 + 164 + 6 + 114 + 6 + 104 + 6 + 98 + 6 + 92 = 610px <= 720px)
	local selBtn = UI:CreateButton(body, "Alles markieren (Strg+C)", 164, 24, function()
		if f.editBox then
			f.editBox:SetFocus()
			f.editBox:HighlightText()
			if UI.ShowNotification then
				UI:ShowNotification("|cff4ade80Bericht markiert! Jetzt Strg+C (Ctrl+C) zum Kopieren drücken.|r", 2.8)
			end
		end
	end, true)
	selBtn:SetPoint("TOPLEFT", body, "TOPLEFT", 14, yTop)

	local scopeBtn = UI:CreateButton(body, "Nur Pluribus", 114, 24, function()
		PluribusErrorLogger.captureAllAddons = not PluribusErrorLogger.captureAllAddons
		PluribusErrorLogger:RefreshWindow()
	end)
	scopeBtn:SetPoint("LEFT", selBtn, "RIGHT", 6, 0)
	f.scopeBtn = scopeBtn

	local modeBtn = UI:CreateButton(body, "Vollständig", 104, 24, function()
		PluribusErrorLogger.compactMode = not PluribusErrorLogger.compactMode
		PluribusErrorLogger:RefreshWindow()
	end)
	modeBtn:SetPoint("LEFT", scopeBtn, "RIGHT", 6, 0)
	f.modeBtn = modeBtn

	local testBtn = UI:CreateButton(body, "Test-Eintrag", 98, 24, function()
		PluribusErrorLogger:Record("DIAGNOSTIC_TEST", "PluribusErrorLogger: Manueller Diagnose-Test erfolgreich protokolliert.", "PluribusCore/Core/ErrorLogger.lua:Test", true)
		PluribusErrorLogger:RefreshWindow()
	end)
	testBtn:SetPoint("LEFT", modeBtn, "RIGHT", 6, 0)

	local clearBtn = UI:CreateButton(body, "Log leeren", 92, 24, function()
		PluribusErrorLogger:Clear()
		PluribusErrorLogger:RefreshWindow()
	end)
	clearBtn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -14, yTop)

	local statusLbl = UI:CreateLabel(body, "", 0.72, 0.84, 0.96, "GameFontHighlightSmall")
	statusLbl:SetPoint("TOPLEFT", selBtn, "BOTTOMLEFT", 2, -6)
	statusLbl:SetWidth(688)
	statusLbl:SetJustifyH("LEFT")
	f.statusLbl = statusLbl

	-- Scrollable Copy-Paste EditBox (stretches cleanly on resize)
	local boxCard = UI:CreateCard(body, 692, 362)
	boxCard:SetPoint("TOPLEFT", statusLbl, "BOTTOMLEFT", -2, -6)
	boxCard:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -14, 14)

	local scroll = UI:CreateScrollFrame(boxCard, "PluribusErrorLogScroll", 676, 346)
	scroll:SetPoint("TOPLEFT", boxCard, "TOPLEFT", 8, -8)
	scroll:SetPoint("BOTTOMRIGHT", boxCard, "BOTTOMRIGHT", -24, 8)

	local eb = CreateFrame("EditBox", "PluribusErrorLogEditBox", scroll.content)
	eb:SetMultiLine(true)
	eb:SetAutoFocus(false)
	eb:SetFontObject("ChatFontNormal")
	eb:SetWidth(644)
	eb:SetPoint("TOPLEFT", scroll.content, "TOPLEFT", 4, -4)
	eb:SetTextInsets(4, 4, 4, 4)
	eb:SetScript("OnEscapePressed", function(selfE) selfE:ClearFocus() end)
	eb:SetScript("OnTextChanged", function(selfE)
		local txt = selfE:GetText() or ""
		local _, lines = txt:gsub("\n", "")
		local h = math.max(330, (lines + 3) * 15)
		selfE:SetHeight(h)
		scroll.content:SetHeight(h + 16)
	end)
	f.editBox = eb
	f.scroll = scroll

	if UI.MakeResizable then
		UI:MakeResizable(f, {
			storageKey = "PluribusErrorLogWindow",
			minWidth = 560,
			minHeight = 280,
			maxWidth = 1360,
			maxHeight = 900,
			defaultWidth = 720,
			defaultHeight = 480,
			onResize = function(nw)
				local ew = math.max(480, nw - 76)
				if f.statusLbl then f.statusLbl:SetWidth(math.max(500, nw - 32)) end
				if f.scroll and f.scroll.content then f.scroll.content:SetWidth(ew + 12) end
				if f.editBox then f.editBox:SetWidth(ew) end
			end,
		})
	end

	f:Hide()
	self.frame = f
	return f
end

function PluribusErrorLogger:RefreshWindow()
	local f = self.frame
	if not f then return end
	if f.scopeBtn then
		f.scopeBtn:SetText(self.captureAllAddons and "Alle Addons" or "Nur Pluribus")
		if f.scopeBtn.SetActiveState then f.scopeBtn:SetActiveState(self.captureAllAddons) end
	end
	if f.modeBtn then
		f.modeBtn:SetText(self.compactMode and "Kompakt" or "Vollständig")
	end
	local report = self:BuildCopyPasteReport(self.compactMode)
	if f.statusLbl then
		local cnt = self:GetCount()
		local col = cnt > 0 and "|cfff87171" or "|cff4ade80"
		f.statusLbl:SetText(string.format("Gespeicherte Fehler: %s%d|r (Session: %d)  ·  Klicke 'Alles markieren' und drücke Strg+C zum Kopieren.", col, cnt, self.sessionCount or 0))
	end
	if f.editBox then
		f.editBox:SetText(report)
		f.editBox:SetCursorPosition(0)
	end
end

function PluribusErrorLogger:Open()
	self:SyncPendingToSavedVars()
	local f = self:CreateWindow()
	if not f then return end
	f:Show()
	self:RefreshWindow()
end

function PluribusErrorLogger:Toggle()
	local f = self:CreateWindow()
	if not f then return end
	if f:IsVisible() then
		f:Hide()
	else
		self:Open()
	end
end

function PluribusErrorLogger:InstallErrorHook()
	if self.hookedHandler then return end
	self.hookedHandler = true

	-- Safely chain existing Lua error handler (Blizzard / BugSack / Swatter) without replacing or breaking it
	if geterrorhandler and seterrorhandler then
		local okG, prev = pcall(geterrorhandler)
		if okG and type(prev) == "function" then
			self.prevHandler = prev
			pcall(seterrorhandler, function(err)
				local stack = debugstack and debugstack(2, 16, 8) or ""
				PluribusErrorLogger:Record("LUA_ERROR", err, stack, false)
				return prev(err)
			end)
		end
	end

	-- Listen for WoW LUA_WARNING and Blizzard ADDON_ACTION_BLOCKED/FORBIDDEN events
	local ev = CreateFrame("Frame")
	pcall(ev.RegisterEvent, ev, "LUA_WARNING")
	pcall(ev.RegisterEvent, ev, "ADDON_ACTION_BLOCKED")
	pcall(ev.RegisterEvent, ev, "ADDON_ACTION_FORBIDDEN")
	pcall(ev.RegisterEvent, ev, "ADDON_LOADED")
	ev:SetScript("OnEvent", function(_, event, arg1, arg2)
		if event == "LUA_WARNING" then
			local warnMsg = arg2 or arg1 or "Lua Warning"
			PluribusErrorLogger:Record("LUA_WARNING", warnMsg, debugstack and debugstack(2, 10, 4) or "", false)
		elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
			local addonName = SafeStr(arg1 ~= nil and arg1 or "UnknownAddon")
			local funcName = SafeStr(arg2 ~= nil and arg2 or "UnknownFunction")
			local msg = string.format("[%s] AddOn '%s' tried to call protected function '%s'", event, addonName, funcName)
			local isPlb = string.lower(addonName):find("pluribus", 1, true) ~= nil
			PluribusErrorLogger:Record(event, msg, debugstack and debugstack(2, 14, 6) or "", isPlb)
		elseif event == "ADDON_LOADED" and arg1 == "PluribusCore" then
			PluribusErrorLogger:SyncPendingToSavedVars()
			PluribusErrorLogger:NotifyListeners()
		end
	end)
	self.eventFrame = ev
end

-- Install immediately at file load so startup errors are captured from line 1
PluribusErrorLogger:InstallErrorHook()

return PluribusErrorLogger
