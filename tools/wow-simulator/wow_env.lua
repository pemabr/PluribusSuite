-- ============================================================================
-- Pluribus Headless WoW 1.60.1 (Warcraft Forever) API Simulator & Stress Engine
-- Runs inside Fengari (Lua 5.3 VM) with full Lua 5.1 WoW compatibility shim,
-- strict InCombatLockdown() taint enforcement, frame-leak & OnUpdate budget
-- watchdogs, and AddonMessage throttle/flood detection.
-- ============================================================================

local SIM = {
	now = 1000.0,
	inCombat = false,
	frames = {},
	namedFrames = {},
	eventListeners = {},
	onUpdateFrames = {},
	timers = {},
	errors = {},
	combatViolations = {},
	taintWarnings = {},
	commsLog = {},
	commsWindowCount = 0,
	commsPeakPerSec = 0,
	totalFramesCreated = 0,
	totalWidgetsCreated = 0,
	onUpdateTicksRun = 0,
	onUpdateSlowTicks = 0,
	maxOnUpdateMs = 0,
	hookedBlizzMapChildMouse = false,
	blizzFrameSetScriptViolations = {},
	strictCombat = true,
	affectingCombatOnly = false,
	activeAddon = "",
	chatLog = {},
	apiCalls = { GetItemInfo = 0, GetNumQuestLogEntries = 0, EditMacro = 0, UseContainerItem = 0 },
}
_G.__WOW_SIM = SIM

-- ----------------------------------------------------------------------------
-- 1. Lua 5.1 & WoW Standard Library Compatibility Shim
-- ----------------------------------------------------------------------------
unpack = unpack or table.unpack
loadstring = loadstring or load
math.mod = math.mod or math.fmod
math.atan2 = math.atan2 or math.atan
math.pow = math.pow or function(a, b) return a ^ b end
math.log10 = math.log10 or function(x) return math.log(x, 10) end
table.getn = table.getn or function(t) return type(t) == "table" and #t or 0 end
string.gfind = string.gfind or string.gmatch

-- Lua 5.1 string.format coerces floats to integers for %d/%i/%u/%x/%X/%o
local _raw_format = string.format
local function _compat_format(fmt, ...)
	if type(fmt) ~= "string" then return _raw_format(fmt, ...) end
	local args = { ... }
	local n = select("#", ...)
	local idx = 0
	-- Walk format specifiers skipping %%
	local pos = 1
	local len = #fmt
	while pos <= len do
		local pct = fmt:find("%%", pos)
		if not pct then break end
		if fmt:sub(pct + 1, pct + 1) == "%" then
			pos = pct + 2
		else
			local specEnd, specChar = fmt:match("^%%[-+ #0-9%.]*([a-zA-Z])", pct)
			if not specChar then
				local _, e, ch = fmt:find("^%%[-+ #0-9%.]*([a-zA-Z])", pct)
				specEnd, specChar = e, ch
			end
			if specChar then
				idx = idx + 1
				if idx <= n and type(args[idx]) == "number" then
					if specChar == "d" or specChar == "i" or specChar == "u" or specChar == "x" or specChar == "X" or specChar == "o" then
						local v = args[idx]
						if v ~= v or v == math.huge or v == -math.huge then
							args[idx] = 0
						else
							args[idx] = (v >= 0) and math.floor(v) or math.ceil(v)
						end
					end
				end
				pos = (specEnd or pct) + 1
			else
				pos = pct + 1
			end
		end
	end
	return _raw_format(fmt, table.unpack(args, 1, n))
end
string.format = _compat_format
format = _compat_format

-- Bitwise library (WoW Lua 5.1 `bit.*`)
bit = {
	band = function(a, b) return math.floor(tonumber(a) or 0) & math.floor(tonumber(b) or 0) end,
	bor  = function(a, b) return math.floor(tonumber(a) or 0) | math.floor(tonumber(b) or 0) end,
	bxor = function(a, b) return math.floor(tonumber(a) or 0) ~ math.floor(tonumber(b) or 0) end,
	bnot = function(a) return (~math.floor(tonumber(a) or 0)) & 0xFFFFFFFF end,
	lshift = function(a, n) return (math.floor(tonumber(a) or 0) << (tonumber(n) or 0)) & 0xFFFFFFFF end,
	rshift = function(a, n) return (math.floor(tonumber(a) or 0) & 0xFFFFFFFF) >> (tonumber(n) or 0) end,
	arshift = function(a, n) return math.floor(tonumber(a) or 0) >> (tonumber(n) or 0) end,
}

-- WoW global string & table aliases
tinsert = table.insert
tremove = table.remove
tContains = function(tbl, item)
	if type(tbl) ~= "table" then return false end
	for _, v in pairs(tbl) do if v == item then return true end end
	return false
end
wipe = function(t)
	if type(t) ~= "table" then return t end
	for k in pairs(t) do t[k] = nil end
	return t
end
CopyTable = function(src)
	if type(src) ~= "table" then return src end
	local dst = {}
	for k, v in pairs(src) do
		dst[k] = (type(v) == "table") and CopyTable(v) or v
	end
	return dst
end
Mixin = function(object, ...)
	for i = 1, select("#", ...) do
		local mixin = select(i, ...)
		if type(mixin) == "table" then
			for k, v in pairs(mixin) do object[k] = v end
		end
	end
	return object
end
CreateFromMixins = function(...) return Mixin({}, ...) end

-- Enforce strict Lua 5.1 pattern rules inside Fengari (Lua 5.3 VM):
-- '%f[...]' frontier patterns are Lua 5.2+ only and throw runtime errors in WoW 1.60.1 Lua 5.1!
local _raw_str_find = string.find
local _raw_str_match = string.match
local _raw_str_gmatch = string.gmatch
local _raw_str_gsub = string.gsub

local function _check_lua51_pattern(pat, fnName)
	if type(pat) == "string" and _raw_str_find(pat, "%f[", 1, true) then
		local msg = "Lua 5.1 pattern error in " .. fnName .. ": frontier pattern '%f[...]' is unsupported in WoW 1.60.1"
		SIM:RecordError("lua51_pattern", msg)
		error(msg, 3)
	end
end

string.find = function(s, pat, init, plain)
	if not plain then _check_lua51_pattern(pat, "string.find") end
	return _raw_str_find(s, pat, init, plain)
end
string.match = function(s, pat, init)
	_check_lua51_pattern(pat, "string.match")
	return _raw_str_match(s, pat, init)
end
string.gmatch = function(s, pat)
	_check_lua51_pattern(pat, "string.gmatch")
	return _raw_str_gmatch(s, pat)
end
string.gsub = function(s, pat, repl, n)
	_check_lua51_pattern(pat, "string.gsub")
	return _raw_str_gsub(s, pat, repl, n)
end
string.gfind = string.gmatch

strfind = string.find
strmatch = string.match
gsub = string.gsub
strlower = string.lower
strupper = string.upper
strsub = string.sub
strlen = string.len
strbyte = string.byte
strchar = string.char
strrep = string.rep
strtrim = function(s, chars)
	if type(s) ~= "string" then return "" end
	chars = chars or "%s"
	return (s:gsub("^[" .. chars .. "]*(.-)[" .. chars .. "]*$", "%1"))
end
strsplit = function(delim, str, pieces)
	if type(str) ~= "string" then return "" end
	delim = delim or " "
	local out = {}
	local start = 1
	local count = 0
	while true do
		if pieces and count >= pieces - 1 then
			table.insert(out, str:sub(start))
			break
		end
		local s, e = str:find(delim, start, true)
		if not s then
			table.insert(out, str:sub(start))
			break
		end
		table.insert(out, str:sub(start, s - 1))
		start = e + 1
		count = count + 1
	end
	return table.unpack(out)
end
strjoin = function(delim, ...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring(select(i, ...))
	end
	return table.concat(parts, delim or "")
end
strconcat = function(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring(select(i, ...))
	end
	return table.concat(parts, "")
end

-- Math/time helpers
date = os.date
time = os.time
difftime = os.difftime
GetTime = function() return SIM.now end
GetServerTime = function() return math.floor(os.time()) end
debugprofilestart = function() SIM._profStart = os.clock() end
debugprofilestop = function() return (os.clock() - (SIM._profStart or 0)) * 1000.0 end
debugstack = function(start, c1, c2) return debug.traceback("", (start or 1) + 1) end
geterrorhandler = function() return SIM.errorHandler end
seterrorhandler = function(fn) if type(fn) == "function" then SIM.userErrorHandler = fn end end

function SIM:RecordError(context, msg)
	local entry = {
		context = tostring(context or "runtime"),
		addon = SIM.activeAddon,
		inCombat = SIM.inCombat,
		message = tostring(msg),
	}
	table.insert(SIM.errors, entry)
end

function SIM:RecordCombatViolation(frameName, method, kind)
	local trace = debug.traceback("", 3)
	local tag = kind or "ADDON_ACTION_BLOCKED"
	local msg = string.format(
		"%s: '%s:%s()' called during protected restriction!%s",
		tag,
		tostring(frameName or "ProtectedFrame"),
		tostring(method),
		trace and ("\n" .. trace) or ""
	)
	table.insert(SIM.combatViolations, {
		frame = tostring(frameName or "ProtectedFrame"),
		method = tostring(method),
		addon = SIM.activeAddon,
		message = msg,
	})
	if SIM.strictCombat then
		error(msg, 3)
	end
end

SIM.errorHandler = function(err)
	SIM:RecordError("errorhandler", err)
end

-- Secure hooks
hooksecurefunc = function(tblOrName, fnName, hookFn)
	local tbl, name, fn
	if type(tblOrName) == "string" then
		tbl = _G
		name = tblOrName
		fn = fnName
	else
		tbl = tblOrName
		name = fnName
		fn = hookFn
	end
	if type(tbl) ~= "table" or type(name) ~= "string" or type(fn) ~= "function" then return end
	local orig = tbl[name]
	if type(orig) ~= "function" then
		tbl[name] = function(...)
			return fn(...)
		end
		return
	end
	tbl[name] = function(...)
		local r1, r2, r3, r4 = orig(...)
		fn(...)
		return r1, r2, r3, r4
	end
end
securecall = function(fn, ...)
	if type(fn) == "string" then fn = _G[fn] end
	if type(fn) ~= "function" then return nil end
	local ok, r1, r2, r3 = pcall(fn, ...)
	if not ok then SIM:RecordError("securecall", r1); return nil end
	return r1, r2, r3
end
issecurevariable = function() return true end
forceinsecure = function() end

-- ----------------------------------------------------------------------------
-- 2. WoW Widget / Frame Engine with Strict Combat Lockdown & Taint Guards
-- ----------------------------------------------------------------------------
local PROTECTED_TEMPLATES = {
	SecureActionButtonTemplate = true,
	SecureUnitButtonTemplate = true,
	SecureHandlerClickTemplate = true,
	SecureHandlerStateTemplate = true,
	SecureHandlerShowHideTemplate = true,
	SecureGroupHeaderTemplate = true,
	SecureGroupPetHeaderTemplate = true,
}

local function IsTemplateProtected(template)
	if type(template) ~= "string" then return false end
	for part in template:gmatch("[^,%s]+") do
		if PROTECTED_TEMPLATES[part] or part:find("Secure", 1, true) then
			return true
		end
	end
	return false
end

local WidgetMT = {}
WidgetMT.__index = WidgetMT

local function CheckCombatGuard(self, method)
	if SIM.inCombat and self._protected then
		SIM:RecordCombatViolation(self._name or self._type, method)
	end
end

function WidgetMT:GetObjectType() return self._type or "Frame" end
function WidgetMT:IsObjectType(t) return self._type == t or t == "Region" or t == "UIObject" or t == "Frame" end
function WidgetMT:GetName() return self._name end
function WidgetMT:GetParent() return self._parent end
function WidgetMT:SetParent(p) CheckCombatGuard(self, "SetParent"); self._parent = p end
function WidgetMT:GetID() return self._id or 0 end
function WidgetMT:SetID(id) self._id = tonumber(id) or 0 end
function WidgetMT:Show() CheckCombatGuard(self, "Show"); self._shown = true; if self._scripts.OnShow then self:_FireScript("OnShow") end end
function WidgetMT:Hide() CheckCombatGuard(self, "Hide"); self._shown = false; if self._scripts.OnHide then self:_FireScript("OnHide") end end
function WidgetMT:SetShown(v) if v then self:Show() else self:Hide() end end
function WidgetMT:IsShown() return self._shown == true end
function WidgetMT:IsVisible()
	if not self._shown then return false end
	local p = self._parent
	local depth = 0
	while p and depth < 32 do
		if p._shown == false then return false end
		p = p._parent
		depth = depth + 1
	end
	return true
end
function WidgetMT:SetPoint(pt, relTo, relPt, x, y)
	CheckCombatGuard(self, "SetPoint")
	if type(relTo) == "number" then x, y, relTo, relPt = relTo, relPt, self._parent, pt end
	table.insert(self._points, { pt or "CENTER", relTo or self._parent, relPt or pt or "CENTER", tonumber(x) or 0, tonumber(y) or 0 })
end
function WidgetMT:SetAllPoints(relTo)
	CheckCombatGuard(self, "SetAllPoints")
	self._points = { { "TOPLEFT", relTo or self._parent, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", relTo or self._parent, "BOTTOMRIGHT", 0, 0 } }
end
function WidgetMT:ClearAllPoints() CheckCombatGuard(self, "ClearAllPoints"); self._points = {} end
function WidgetMT:GetNumPoints() return #self._points end
function WidgetMT:GetPoint(i)
	local p = self._points[i or 1]
	if not p then return "CENTER", self._parent, "CENTER", 0, 0 end
	return p[1], p[2], p[3], p[4], p[5]
end
function WidgetMT:SetSize(w, h) CheckCombatGuard(self, "SetSize"); self._w = tonumber(w) or self._w; self._h = tonumber(h) or self._h end
function WidgetMT:SetWidth(w) CheckCombatGuard(self, "SetWidth"); self._w = tonumber(w) or self._w end
function WidgetMT:SetHeight(h) CheckCombatGuard(self, "SetHeight"); self._h = tonumber(h) or self._h end
function WidgetMT:GetWidth() return self._w or 100 end
function WidgetMT:GetHeight() return self._h or 30 end
function WidgetMT:GetSize() return self:GetWidth(), self:GetHeight() end
function WidgetMT:GetLeft() return 100 end
function WidgetMT:GetRight() return 100 + self:GetWidth() end
function WidgetMT:GetTop() return 700 end
function WidgetMT:GetBottom() return 700 - self:GetHeight() end
function WidgetMT:GetCenter() return 100 + self:GetWidth() / 2, 700 - self:GetHeight() / 2 end
function WidgetMT:GetRect() return 100, 700 - self:GetHeight(), self:GetWidth(), self:GetHeight() end
function WidgetMT:SetScale(s) CheckCombatGuard(self, "SetScale"); self._scale = tonumber(s) or 1 end
function WidgetMT:GetScale() return self._scale or 1 end
function WidgetMT:GetEffectiveScale() return self._scale or 1 end
function WidgetMT:SetAlpha(a) self._alpha = tonumber(a) or 1 end
function WidgetMT:GetAlpha() return self._alpha or 1 end
function WidgetMT:SetFrameStrata(s) self._strata = s end
function WidgetMT:GetFrameStrata() return self._strata or "MEDIUM" end
function WidgetMT:SetFrameLevel(l) self._level = tonumber(l) or 1 end
function WidgetMT:GetFrameLevel() return self._level or 1 end
function WidgetMT:SetToplevel(v) self._toplevel = v end
function WidgetMT:SetClampedToScreen(v) self._clamped = v end
function WidgetMT:SetMovable(v) self._movable = v end
function WidgetMT:IsMovable() return self._movable == true end
function WidgetMT:SetResizable(v) self._resizable = v end
function WidgetMT:SetResizeBounds(minW, minH, maxW, maxH) self._minW, self._minH, self._maxW, self._maxH = minW, minH, maxW, maxH end
function WidgetMT:SetMinResize(minW, minH) self._minW, self._minH = minW, minH end
function WidgetMT:SetMaxResize(maxW, maxH) self._maxW, self._maxH = maxW, maxH end
function WidgetMT:StartMoving() end
function WidgetMT:StopMovingOrSizing() end
function WidgetMT:StartSizing() end
function WidgetMT:EnableMouse(v) self._mouse = v end
function WidgetMT:EnableMouseWheel(v) self._mouseWheel = v end
function WidgetMT:EnableKeyboard(v) self._keyboard = v end
function WidgetMT:SetPropagateKeyboardInput() end
function WidgetMT:RegisterForDrag(...) self._drag = { ... } end
function WidgetMT:RegisterForClicks(...) self._clicks = { ... } end
function WidgetMT:IsMouseOver() return false end
function WidgetMT:SetHitRectInsets() end
function WidgetMT:SetClipsChildren(v) self._clips = v end
function WidgetMT:SetBackdrop(bd) self._backdrop = bd end
function WidgetMT:SetBackdropColor(r, g, b, a) self._bgColor = { r, g, b, a } end
function WidgetMT:SetBackdropBorderColor(r, g, b, a) self._borderColor = { r, g, b, a } end
function WidgetMT:SetAttribute(k, v) CheckCombatGuard(self, "SetAttribute"); self._attrs[k] = v end
function WidgetMT:GetAttribute(k) return self._attrs[k] end
function WidgetMT:IsProtected() return self._protected == true end
function WidgetMT:Enable() CheckCombatGuard(self, "Enable"); self._enabled = true end
function WidgetMT:Disable() CheckCombatGuard(self, "Disable"); self._enabled = false end
function WidgetMT:SetEnabled(v) if v then self:Enable() else self:Disable() end end
function WidgetMT:IsEnabled() return self._enabled ~= false end
function WidgetMT:Click(btn)
	if self._scripts.PreClick then self:_FireScript("PreClick", btn or "LeftButton") end
	if self._scripts.OnClick then self:_FireScript("OnClick", btn or "LeftButton") end
	if self._scripts.PostClick then self:_FireScript("PostClick", btn or "LeftButton") end
end
function WidgetMT:GetChildren() return table.unpack(self._children) end
function WidgetMT:GetNumChildren() return #self._children end
function WidgetMT:GetRegions() return table.unpack(self._regions) end
function WidgetMT:GetNumRegions() return #self._regions end

-- Event registration
function WidgetMT:RegisterEvent(ev)
	if type(ev) ~= "string" then return end
	self._events[ev] = true
	SIM.eventListeners[ev] = SIM.eventListeners[ev] or {}
	SIM.eventListeners[ev][self] = true
end
function WidgetMT:UnregisterEvent(ev)
	self._events[ev] = nil
	if SIM.eventListeners[ev] then SIM.eventListeners[ev][self] = nil end
end
function WidgetMT:UnregisterAllEvents()
	for ev in pairs(self._events) do
		if SIM.eventListeners[ev] then SIM.eventListeners[ev][self] = nil end
	end
	self._events = {}
end
function WidgetMT:IsEventRegistered(ev) return self._events[ev] == true end
function WidgetMT:RegisterUnitEvent(ev) self:RegisterEvent(ev) end

-- Script handlers + Taint/Blizzard safety checks
function WidgetMT:SetScript(handler, fn)
	if self._isBlizzardMapChild and (handler == "OnMouseDown" or handler == "OnMouseUp") then
		SIM.hookedBlizzMapChildMouse = true
		SIM:RecordError("taint_map_child", "Forbidden SetScript('" .. handler .. "') on WorldMapFrame.ScrollContainer.Child!")
	end
	if self._isBlizzardFrame and fn ~= nil and (handler == "OnClick" or handler == "OnEvent" or handler == "OnUpdate") then
		table.insert(SIM.blizzFrameSetScriptViolations, (self._name or "BlizzardFrame") .. ":" .. handler)
	end
	self._scripts[handler] = fn
	if handler == "OnUpdate" then
		SIM.onUpdateFrames[self] = fn ~= nil or nil
	end
end
function WidgetMT:GetScript(handler) return self._scripts[handler] end
function WidgetMT:HasScript(handler) return true end
function WidgetMT:HookScript(handler, fn)
	if type(fn) ~= "function" then return end
	if self._isBlizzardMapChild and (handler == "OnMouseDown" or handler == "OnMouseUp") then
		SIM.hookedBlizzMapChildMouse = true
		SIM:RecordError("taint_map_child", "Forbidden HookScript('" .. handler .. "') on WorldMapFrame.ScrollContainer.Child!")
	end
	local orig = self._scripts[handler]
	if orig then
		self._scripts[handler] = function(...)
			orig(...)
			fn(...)
		end
	else
		self._scripts[handler] = fn
	end
	if handler == "OnUpdate" then
		SIM.onUpdateFrames[self] = true
	end
end
function WidgetMT:_FireScript(handler, ...)
	local fn = self._scripts[handler]
	if type(fn) ~= "function" then return end
	local ok, err = pcall(fn, self, ...)
	if not ok then
		SIM:RecordError("script:" .. tostring(self._name or self._type) .. ":" .. handler, err)
	end
end

-- Texture / FontString / Button / EditBox / ScrollFrame / Slider / StatusBar / Tooltip methods
function WidgetMT:SetTexture(t) self._texture = t end
function WidgetMT:GetTexture() return self._texture end
function WidgetMT:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
function WidgetMT:SetVertexColor(r, g, b, a) self._vertexColor = { r, g, b, a } end
function WidgetMT:SetTexCoord(...) self._texCoord = { ... } end
function WidgetMT:SetBlendMode(m) self._blendMode = m end
function WidgetMT:SetRotation(r) self._rotation = r end
function WidgetMT:SetDesaturated(v) self._desat = v end
function WidgetMT:SetMask() end
function WidgetMT:SetDrawLayer() end
function WidgetMT:SetGradient() end
function WidgetMT:SetGradientAlpha() end
function WidgetMT:SetAtlas() end

function WidgetMT:SetText(t) self._text = (t == nil) and "" or tostring(t) end
function WidgetMT:GetText() return self._text or "" end
function WidgetMT:SetFormattedText(fmt, ...) self._text = _compat_format(fmt, ...) end
function WidgetMT:SetTextColor(r, g, b, a) self._textColor = { r, g, b, a } end
function WidgetMT:GetTextColor() return 1, 1, 1, 1 end
function WidgetMT:SetFont(font, size, flags) self._font = { font, size, flags } end
function WidgetMT:GetFont() return "Fonts\\FRIZQT__.TTF", 12, "" end
function WidgetMT:SetFontObject(f) self._fontObj = f end
function WidgetMT:GetFontObject() return self._fontObj end
function WidgetMT:GetFontString()
	if not self._fs then self._fs = self:CreateFontString(nil, "OVERLAY", "GameFontNormal") end
	return self._fs
end
function WidgetMT:SetNormalFontObject(f) self._normalFont = f end
function WidgetMT:SetHighlightFontObject(f) self._hlFont = f end
function WidgetMT:SetDisabledFontObject(f) self._disFont = f end
function WidgetMT:SetJustifyH(j) self._justifyH = j end
function WidgetMT:SetJustifyV(j) self._justifyV = j end
function WidgetMT:SetWordWrap(w) self._wordWrap = w end
function WidgetMT:SetNonSpaceWrap(w) self._nonSpaceWrap = w end
function WidgetMT:SetMaxLines(n) self._maxLines = n end
function WidgetMT:SetShadowOffset() end
function WidgetMT:SetShadowColor() end
function WidgetMT:GetStringWidth() return math.max(10, #(self._text or "") * 6) end
function WidgetMT:GetStringHeight() return 14 end
function WidgetMT:GetTextWidth() return self:GetStringWidth() end
function WidgetMT:GetTextHeight() return self:GetStringHeight() end

function WidgetMT:SetNormalTexture(t) self._normalTex = t end
function WidgetMT:GetNormalTexture()
	if not self._normalTexObj then self._normalTexObj = self:CreateTexture() end
	return self._normalTexObj
end
function WidgetMT:SetPushedTexture(t) self._pushedTex = t end
function WidgetMT:SetHighlightTexture(t) self._hlTex = t end
function WidgetMT:SetDisabledTexture(t) self._disTex = t end
function WidgetMT:SetCheckedTexture(t) self._checkedTex = t end
function WidgetMT:SetChecked(v) self._checked = v and true or false end
function WidgetMT:GetChecked() return self._checked == true end
function WidgetMT:LockHighlight() self._hlLocked = true end
function WidgetMT:UnlockHighlight() self._hlLocked = false end
function WidgetMT:SetButtonState() end

function WidgetMT:SetAutoFocus(v) self._autoFocus = v end
function WidgetMT:SetMultiLine(v) self._multiLine = v end
function WidgetMT:SetNumeric(v) self._numeric = v end
function WidgetMT:SetMaxLetters(n) self._maxLetters = n end
function WidgetMT:SetCursorPosition(p) self._cursorPos = p end
function WidgetMT:GetCursorPosition() return self._cursorPos or 0 end
function WidgetMT:HighlightText() end
function WidgetMT:ClearFocus() self._focused = false end
function WidgetMT:SetFocus() self._focused = true end
function WidgetMT:HasFocus() return self._focused == true end
function WidgetMT:Insert(txt) self._text = (self._text or "") .. tostring(txt or "") end
function WidgetMT:SetTextInsets() end
function WidgetMT:GetNumber() return tonumber(self._text) or 0 end
function WidgetMT:SetNumber(n) self._text = tostring(tonumber(n) or 0) end

function WidgetMT:SetScrollChild(child) self._scrollChild = child end
function WidgetMT:GetScrollChild() return self._scrollChild end
function WidgetMT:SetVerticalScroll(v) self._vScroll = tonumber(v) or 0 end
function WidgetMT:GetVerticalScroll() return self._vScroll or 0 end
function WidgetMT:GetVerticalScrollRange() return 200 end
function WidgetMT:SetHorizontalScroll(v) self._hScroll = tonumber(v) or 0 end
function WidgetMT:GetHorizontalScroll() return self._hScroll or 0 end
function WidgetMT:UpdateScrollChildRect() end

function WidgetMT:SetMinMaxValues(lo, hi) self._minVal, self._maxVal = lo or 0, hi or 100 end
function WidgetMT:GetMinMaxValues() return self._minVal or 0, self._maxVal or 100 end
function WidgetMT:SetValue(v) self._val = tonumber(v) or 0 end
function WidgetMT:GetValue() return self._val or 0 end
function WidgetMT:SetValueStep(s) self._step = s end
function WidgetMT:SetObeyStepOnDrag() end
function WidgetMT:SetOrientation(o) self._orientation = o end
function WidgetMT:SetStatusBarTexture(t) self._barTex = t end
function WidgetMT:GetStatusBarTexture()
	if not self._barTexObj then self._barTexObj = self:CreateTexture() end
	return self._barTexObj
end
function WidgetMT:SetStatusBarColor(r, g, b, a) self._barColor = { r, g, b, a } end
function WidgetMT:SetReverseFill() end
function WidgetMT:SetThumbTexture() end

function WidgetMT:SetCooldown(start, dur) self._cdStart, self._cdDur = start, dur end
function WidgetMT:SetDrawSwipe() end
function WidgetMT:SetDrawEdge() end
function WidgetMT:SetHideCountdownNumbers() end
function WidgetMT:Clear() self._lines = {} end
function WidgetMT:AddMessage(msg, r, g, b)
	table.insert(SIM.chatLog, tostring(msg or ""))
end
function WidgetMT:SetFading() end
function WidgetMT:SetTimeVisible() end
function WidgetMT:SetInsertMode() end

-- Tooltip API
function WidgetMT:SetOwner(owner, anchor) self._owner = owner; self._anchor = anchor; self._lines = {}; self._shown = true end
function WidgetMT:GetOwner() return self._owner end
function WidgetMT:ClearLines() self._lines = {} end
function WidgetMT:AddLine(txt, r, g, b, wrap) table.insert(self._lines, { left = tostring(txt or "") }) end
function WidgetMT:AddDoubleLine(l, r) table.insert(self._lines, { left = tostring(l or ""), right = tostring(r or "") }) end
function WidgetMT:NumLines() return #self._lines end
function WidgetMT:SetText(t)
	if self._type == "GameTooltip" then
		self._lines = { { left = tostring(t or "") } }
	end
	self._text = (t == nil) and "" or tostring(t)
end
function WidgetMT:SetHyperlink(link)
	self._itemLink = link
	self._lines = { { left = tostring(link or "") } }
	self:_FireScript("OnTooltipSetItem")
end
function WidgetMT:SetItemByID(id)
	self._itemID = tonumber(id)
	self._itemLink = "|cff1eff00|Hitem:" .. tostring(id or 0) .. "::::::::60:::::::|h[Test Item]|h|r"
	self:_FireScript("OnTooltipSetItem")
end
function WidgetMT:SetBagItem(b, s)
	self._itemLink = "|cff1eff00|Hitem:19019::::::::60:::::::|h[Thunderfury]|h|r"
	self:_FireScript("OnTooltipSetItem")
end
function WidgetMT:SetInventoryItem() self:_FireScript("OnTooltipSetItem") end
function WidgetMT:SetSpellByID(id) self._spellID = id; self:_FireScript("OnTooltipSetSpell") end
function WidgetMT:SetUnit(u) self._unit = u; self:_FireScript("OnTooltipSetUnit") end
function WidgetMT:GetItem()
	if self._itemLink then
		local name = self._itemLink:match("%[(.-)%]") or "Test Item"
		return name, self._itemLink
	end
	return nil, nil
end
function WidgetMT:GetUnit()
	if self._unit then return "Ragnaros", self._unit end
	return nil, nil
end
function WidgetMT:GetSpell()
	if self._spellID then return "Fireball", self._spellID end
	return nil, nil
end

-- Model & Animation stubs
function WidgetMT:SetUnit() end
function WidgetMT:SetDisplayInfo() end
function WidgetMT:SetCreature() end
function WidgetMT:SetFacing() end
function WidgetMT:SetModel() end
function WidgetMT:CreateAnimationGroup()
	local ag = {
		_anims = {},
		CreateAnimation = function(s)
			local a = { SetDuration=function() end, SetFromAlpha=function() end, SetToAlpha=function() end, SetOrder=function() end, SetOffset=function() end, SetScale=function() end, SetSmoothing=function() end }
			table.insert(s._anims, a); return a
		end,
		SetLooping = function() end,
		Play = function() end,
		Stop = function() end,
		IsPlaying = function() return false end,
		SetScript = function() end,
	}
	return ag
end

local function NewWidget(objType, name, parent, template, opts)
	opts = opts or {}
	local w = setmetatable({
		_type = objType or "Frame",
		_name = name,
		_parent = parent,
		_template = template,
		_protected = opts.protected or IsTemplateProtected(template),
		_isBlizzardFrame = opts.isBlizzardFrame or false,
		_isBlizzardMapChild = opts.isBlizzardMapChild or false,
		_shown = (objType ~= "GameTooltip"),
		_w = 120,
		_h = 30,
		_scale = 1,
		_alpha = 1,
		_level = 1,
		_points = {},
		_events = {},
		_scripts = {},
		_attrs = {},
		_children = {},
		_regions = {},
		_lines = {},
		_text = "",
	}, WidgetMT)

	if name and type(name) == "string" and name ~= "" then
		_G[name] = w
		SIM.namedFrames[name] = w
	end
	if parent and type(parent) == "table" and parent._children then
		table.insert(parent._children, w)
	end
	if objType == "ScrollFrame" then
		w.ScrollBar = NewWidget("Slider", name and (name .. "ScrollBar") or nil, w)
	end
	if objType == "GameTooltip" and name then
		for i = 1, 8 do
			_G[name .. "TextLeft" .. i] = NewWidget("FontString", name .. "TextLeft" .. i, w)
			_G[name .. "TextRight" .. i] = NewWidget("FontString", name .. "TextRight" .. i, w)
		end
	end
	table.insert(SIM.frames, w)
	return w
end

function WidgetMT:CreateTexture(name, layer)
	SIM.totalWidgetsCreated = SIM.totalWidgetsCreated + 1
	local t = NewWidget("Texture", name, self)
	table.insert(self._regions, t)
	return t
end
function WidgetMT:CreateFontString(name, layer, inherits)
	SIM.totalWidgetsCreated = SIM.totalWidgetsCreated + 1
	local fs = NewWidget("FontString", name, self)
	table.insert(self._regions, fs)
	return fs
end
function WidgetMT:CreateMaskTexture(name) return self:CreateTexture(name) end
function WidgetMT:CreateLine(name) return self:CreateTexture(name) end

function CreateFrame(frameType, name, parent, template)
	SIM.totalFramesCreated = SIM.totalFramesCreated + 1
	SIM.totalWidgetsCreated = SIM.totalWidgetsCreated + 1
	if type(template) == "string" and IsTemplateProtected(template) and _raw_str_find(template, "BackdropTemplate", 1, true) then
		SIM:RecordCombatViolation(name or frameType or "SecureFrame", "CreateFrame(BackdropTemplate)", "ADDON_ACTION_FORBIDDEN")
	end
	return NewWidget(frameType or "Frame", name, parent or _G.UIParent, template)
end
function CreateFont(name)
	return NewWidget("Font", name, nil)
end
function EnumerateFrames(prev)
	if not prev then return SIM.frames[1] end
	for i, f in ipairs(SIM.frames) do
		if f == prev then return SIM.frames[i + 1] end
	end
	return nil
end

-- ----------------------------------------------------------------------------
-- 3. Native Blizzard Frames & Globals
-- ----------------------------------------------------------------------------
UIParent = NewWidget("Frame", "UIParent", nil, nil, { isBlizzardFrame = true })
UIParent:SetSize(1920, 1080)
WorldFrame = NewWidget("Frame", "WorldFrame", nil, nil, { isBlizzardFrame = true })
Minimap = NewWidget("Frame", "Minimap", UIParent, nil, { isBlizzardFrame = true })
Minimap:SetSize(140, 140)
MinimapCluster = NewWidget("Frame", "MinimapCluster", UIParent, nil, { isBlizzardFrame = true })
GameTooltip = NewWidget("GameTooltip", "GameTooltip", UIParent, nil, { isBlizzardFrame = true })
ItemRefTooltip = NewWidget("GameTooltip", "ItemRefTooltip", UIParent, nil, { isBlizzardFrame = true })
ShoppingTooltip1 = NewWidget("GameTooltip", "ShoppingTooltip1", UIParent, nil, { isBlizzardFrame = true })
ShoppingTooltip2 = NewWidget("GameTooltip", "ShoppingTooltip2", UIParent, nil, { isBlizzardFrame = true })
DEFAULT_CHAT_FRAME = NewWidget("ScrollingMessageFrame", "ChatFrame1", UIParent, nil, { isBlizzardFrame = true })
for i = 2, 7 do
	NewWidget("ScrollingMessageFrame", "ChatFrame" .. i, UIParent, nil, { isBlizzardFrame = true })
end
RaidWarningFrame = NewWidget("MessageFrame", "RaidWarningFrame", UIParent, nil, { isBlizzardFrame = true })
RaidNotice_AddMessage = function() end
UIErrorsFrame = NewWidget("MessageFrame", "UIErrorsFrame", UIParent, nil, { isBlizzardFrame = true })

-- WorldMapFrame with ScrollContainer.Child (taint trap monitored!)
WorldMapFrame = NewWidget("Frame", "WorldMapFrame", UIParent, nil, { isBlizzardFrame = true })
WorldMapFrame.ScrollContainer = NewWidget("Frame", "WorldMapScrollContainer", WorldMapFrame, nil, { isBlizzardFrame = true })
WorldMapFrame.ScrollContainer.Child = NewWidget("Frame", "WorldMapScrollChild", WorldMapFrame.ScrollContainer, nil, { isBlizzardFrame = true, isBlizzardMapChild = true })
WorldMapFrame.ScrollContainer.Child:SetSize(1002, 668)
WorldMapFrame.GetMapID = function() return 1429 end -- Elwynn Forest
WorldMapFrame:Hide()

-- Blizzard UI windows
GameMenuFrame = NewWidget("Frame", "GameMenuFrame", UIParent, nil, { isBlizzardFrame = true })
GuildFrame = NewWidget("Frame", "GuildFrame", UIParent, nil, { isBlizzardFrame = true }); GuildFrame:Hide()
FriendsFrame = NewWidget("Frame", "FriendsFrame", UIParent, nil, { isBlizzardFrame = true }); FriendsFrame:Hide()
AuctionFrame = NewWidget("Frame", "AuctionFrame", UIParent, nil, { isBlizzardFrame = true }); AuctionFrame:Hide()
AuctionFrameBrowse = NewWidget("Frame", "AuctionFrameBrowse", AuctionFrame, nil, { isBlizzardFrame = true })
BrowseName = NewWidget("EditBox", "BrowseName", AuctionFrameBrowse, nil, { isBlizzardFrame = true })
BrowseSearchButton = NewWidget("Button", "BrowseSearchButton", AuctionFrameBrowse, nil, { isBlizzardFrame = true })
TradeSkillFrame = NewWidget("Frame", "TradeSkillFrame", UIParent, nil, { isBlizzardFrame = true }); TradeSkillFrame:Hide()
TradeSkillDetailScrollChildFrame = NewWidget("Frame", "TradeSkillDetailScrollChildFrame", TradeSkillFrame, nil, { isBlizzardFrame = true })
CraftFrame = NewWidget("Frame", "CraftFrame", UIParent, nil, { isBlizzardFrame = true }); CraftFrame:Hide()
MailFrame = NewWidget("Frame", "MailFrame", UIParent, nil, { isBlizzardFrame = true }); MailFrame:Hide()
SendMailFrame = NewWidget("Frame", "SendMailFrame", MailFrame, nil, { isBlizzardFrame = true })
InboxFrame = NewWidget("Frame", "InboxFrame", MailFrame, nil, { isBlizzardFrame = true })
MerchantFrame = NewWidget("Frame", "MerchantFrame", UIParent, nil, { isBlizzardFrame = true }); MerchantFrame:Hide()
BankFrame = NewWidget("Frame", "BankFrame", UIParent, nil, { isBlizzardFrame = true }); BankFrame:Hide()
GuildBankFrame = NewWidget("Frame", "GuildBankFrame", UIParent, nil, { isBlizzardFrame = true }); GuildBankFrame:Hide()
QuestLogFrame = NewWidget("Frame", "QuestLogFrame", UIParent, nil, { isBlizzardFrame = true }); QuestLogFrame:Hide()
CharacterFrame = NewWidget("Frame", "CharacterFrame", UIParent, nil, { isBlizzardFrame = true }); CharacterFrame:Hide()
LootFrame = NewWidget("Frame", "LootFrame", UIParent, nil, { isBlizzardFrame = true }); LootFrame:Hide()
PlayerFrame = NewWidget("Button", "PlayerFrame", UIParent, "SecureUnitButtonTemplate", { isBlizzardFrame = true, protected = true })
TargetFrame = NewWidget("Button", "TargetFrame", UIParent, "SecureUnitButtonTemplate", { isBlizzardFrame = true, protected = true })
CompactRaidFrameContainer = NewWidget("Frame", "CompactRaidFrameContainer", UIParent, nil, { isBlizzardFrame = true, protected = true })
for b = 1, 5 do
	local cf = NewWidget("Frame", "ContainerFrame" .. b, UIParent, nil, { isBlizzardFrame = true })
	cf:SetID(b - 1)
	cf:Hide()
	for s = 1, 16 do
		local slot = NewWidget("Button", "ContainerFrame" .. b .. "Item" .. s, cf, nil, { isBlizzardFrame = true })
		slot:SetID(s)
	end
end

UISpecialFrames = {}
SlashCmdList = {}
StaticPopupDialogs = {}
StaticPopup_Show = function() return NewWidget("Frame") end
StaticPopup_Hide = function() end
PanelTemplates_SetTab = function() end
ChatFrame_AddMessageEventFilter = function() end
ChatFrame_RemoveMessageEventFilter = function() end
PlaySound = function() end
PlaySoundFile = function() end
SOUNDKIT = setmetatable({}, { __index = function(_, k) return 1 end })
UIPanelWindows = {}
ShowUIPanel = function(f) if f and f.Show then f:Show() end end
HideUIPanel = function(f) if f and f.Hide then f:Hide() end end
CloseWindows = function() end
CloseMenus = function() end
UIDropDownMenu_Initialize = function() end
UIDropDownMenu_CreateInfo = function() return {} end
UIDropDownMenu_AddButton = function() end
UIDropDownMenu_SetWidth = function() end
UIDropDownMenu_SetText = function() end
ToggleDropDownMenu = function() end
EasyMenu = function() end
GameFontNormal = CreateFont("GameFontNormal")
GameFontNormalSmall = CreateFont("GameFontNormalSmall")
GameFontNormalLarge = CreateFont("GameFontNormalLarge")
GameFontHighlight = CreateFont("GameFontHighlight")
GameFontHighlightSmall = CreateFont("GameFontHighlightSmall")
GameFontHighlightLarge = CreateFont("GameFontHighlightLarge")
GameFontDisable = CreateFont("GameFontDisable")
GameFontDisableSmall = CreateFont("GameFontDisableSmall")
NumberFontNormal = CreateFont("NumberFontNormal")
NumberFontNormalSmall = CreateFont("NumberFontNormalSmall")
ChatFontNormal = CreateFont("ChatFontNormal")

-- Modern Blizzard Settings API
Settings = {
	_cats = {},
	RegisterCanvasLayoutCategory = function(panel, name)
		local cat = { ID = #Settings._cats + 1, name = name, panel = panel, GetID = function(s) return s.ID end }
		table.insert(Settings._cats, cat)
		return cat
	end,
	RegisterCanvasLayoutSubcategory = function(parent, panel, name)
		local cat = { ID = #Settings._cats + 1, name = name, panel = panel, parent = parent, GetID = function(s) return s.ID end }
		table.insert(Settings._cats, cat)
		return cat
	end,
	RegisterAddOnCategory = function() end,
	OpenToCategory = function() end,
}
InterfaceOptions_AddCategory = function() end
InterfaceOptionsFrame_OpenToCategory = function() end

-- ----------------------------------------------------------------------------
-- 4. WoW Game World & Warcraft Forever 1.60.1 API Mocks
-- ----------------------------------------------------------------------------
InCombatLockdown = function() return SIM.inCombat end
UnitAffectingCombat = function(u) return SIM.inCombat or (SIM.affectingCombatOnly and u == "player") end
GetLocale = function() return "deDE" end
GetBuildInfo = function() return "1.60.1", "71139", "Dec 01 2026", 16001 end
GetRealmName = function() return "ForeverEU" end
GetNormalizedRealmName = function() return "ForeverEU" end
GetCurrentRegion = function() return 3 end
GetScreenWidth = function() return 1920 end
GetScreenHeight = function() return 1080 end
GetCursorPosition = function() return 960, 540 end
IsShiftKeyDown = function() return false end
IsControlKeyDown = function() return false end
IsAltKeyDown = function() return false end
IsModifiedClick = function() return false end
CursorHasItem = function() return false end
ClearCursor = function() end
GetFramerate = function() return 60.0 end
GetNetStats = function() return 0, 0, 18, 22 end
UpdateAddOnMemoryUsage = function() end
UpdateAddOnCPUUsage = function() end
GetAddOnMemoryUsage = function() return 512 end
GetAddOnCPUUsage = function() return 2.5 end
collectgarbage = collectgarbage or function() return 1024 end

-- Addon info API
local LOADED_ADDONS = {
	"PluribusDB", "PluribusCore", "PluribusEconomy", "PluribusGear",
	"PluribusGuild", "PluribusHealer", "PluribusInventory", "PluribusLoot",
	"PluribusNavigation", "PluribusRaid", "PluribusTooltips",
}
local LOADED_SET = {}
for _, a in ipairs(LOADED_ADDONS) do LOADED_SET[a] = true end

GetNumAddOns = function() return #LOADED_ADDONS end
GetAddOnInfo = function(idxOrName)
	local name = type(idxOrName) == "number" and LOADED_ADDONS[idxOrName] or tostring(idxOrName or "")
	if not LOADED_SET[name] then return name, name, "", false, "MISSING" end
	return name, name, "Pluribus Module", true, nil, "INSECURE", false
end
IsAddOnLoaded = function(name) return LOADED_SET[name] == true, LOADED_SET[name] == true end
GetAddOnMetadata = function(name, field)
	if field == "Version" then return _G.PLURIBUS_SUITE_VERSION or "2.2.0" end
	if field == "Title" then return tostring(name) end
	return nil
end
C_AddOns = {
	GetNumAddOns = GetNumAddOns,
	GetAddOnInfo = GetAddOnInfo,
	IsAddOnLoaded = IsAddOnLoaded,
	GetAddOnMetadata = GetAddOnMetadata,
	EnableAddOn = function() end,
	DisableAddOn = function() end,
	GetAddOnEnableState = function() return 2 end,
}

-- Player / Unit / Group / Guild APIs
UnitName = function(u)
	if u == "player" then return "Testpaladin", "ForeverEU" end
	if u == "target" then return "Ragnaros", nil end
	if u == "raid1" or u == "party1" then return "Guildtank", "ForeverEU" end
	if u == "raid2" or u == "party2" then return "Guildhealer", "ForeverEU" end
	return nil
end
UnitFullName = UnitName
UnitGUID = function(u)
	if u == "player" then return "Player-1001-00000001" end
	if u == "target" then return "Creature-0-1001-409-1-11502-00000001" end
	if u == "raid1" or u == "party1" then return "Player-1001-00000002" end
	if u == "raid2" or u == "party2" then return "Player-1001-00000003" end
	return nil
end
UnitClass = function(u)
	if u == "player" then return "Paladin", "PALADIN", 2 end
	if u == "raid1" or u == "party1" then return "Warrior", "WARRIOR", 1 end
	if u == "raid2" or u == "party2" then return "Priest", "PRIEST", 5 end
	return "Warrior", "WARRIOR", 1
end
UnitRace = function() return "Human", "Human", 1 end
UnitFactionGroup = function() return "Alliance", "Alliance" end
UnitLevel = function(u) return (u == "target") and 63 or 60 end
UnitHealth = function(u) return (u == "raid1") and 4200 or 5000 end
UnitHealthMax = function() return 5000 end
UnitPower = function() return 3200 end
UnitPowerMax = function() return 4000 end
UnitPowerType = function() return 0, "MANA" end
UnitIsDead = function() return false end
UnitIsGhost = function() return false end
UnitIsDeadOrGhost = function() return false end
UnitIsConnected = function() return true end
UnitExists = function(u) return u == "player" or u == "target" or u == "raid1" or u == "raid2" or u == "party1" end
UnitIsPlayer = function(u) return u ~= "target" end
UnitIsFriend = function(a, b) return b ~= "target" end
UnitIsEnemy = function(a, b) return b == "target" end
UnitCanAttack = function(a, b) return b == "target" end
UnitInRange = function() return true, true end
CheckInteractDistance = function(unit, distIndex)
	if SIM.inCombat then
		SIM:RecordCombatViolation("BlizzardAPI", "CheckInteractDistance", "ADDON_ACTION_BLOCKED")
		return nil
	end
	return true
end
UnitClassification = function(u) return (u == "target") and "worldboss" or "normal" end
UnitCreatureType = function() return "Elemental" end
UnitReaction = function(a, b) return (b == "target") and 2 or 5 end
UnitIsUnit = function(a, b) return a == b end
UnitGroupRolesAssigned = function(u) return (u == "raid1") and "TANK" or "HEALER" end
UnitXP = function() return 42000 end
UnitXPMax = function() return 100000 end
GetXPExhaustion = function() return 25000 end
GetMoney = function() return 1234567 end
UnitAura = function(u, idx, filter)
	if idx == 1 and filter == "HARMFUL" and u == "raid1" then
		return "Living Bomb", "Interface\\Icons\\INV_Enchant_EssenceAstralSmall", 1, "Magic", 8, SIM.now + 6, "target", false, false, 20475
	end
	return nil
end
UnitBuff = function(u, idx) return UnitAura(u, idx, "HELPFUL") end
UnitDebuff = function(u, idx) return UnitAura(u, idx, "HARMFUL") end
C_UnitAuras = { GetAuraDataByIndex = function() return nil end }
GetRaidTargetIndex = function() return nil end
SetRaidTarget = function(unit, index)
	SIM:RecordCombatViolation("BlizzardAPI", "SetRaidTarget", "ADDON_ACTION_FORBIDDEN")
end
GetReadyCheckStatus = function() return "ready" end
DoReadyCheck = function() end
GetMasterLootCandidate = function() return "Testpaladin" end
RAID_CLASS_COLORS = {
	WARRIOR = { r=0.78, g=0.61, b=0.43, colorStr="ffc79c6e" },
	PALADIN = { r=0.96, g=0.55, b=0.73, colorStr="fff58cba" },
	HUNTER  = { r=0.67, g=0.83, b=0.45, colorStr="ffabd473" },
	ROGUE   = { r=1.00, g=0.96, b=0.41, colorStr="fffff569" },
	PRIEST  = { r=1.00, g=1.00, b=1.00, colorStr="ffffffff" },
	SHAMAN  = { r=0.00, g=0.44, b=0.87, colorStr="ff0070de" },
	MAGE    = { r=0.41, g=0.80, b=0.94, colorStr="ff69ccf0" },
	WARLOCK = { r=0.58, g=0.51, b=0.79, colorStr="ff9482c9" },
	DRUID   = { r=1.00, g=0.49, b=0.04, colorStr="ffff7d0a" },
}
CUSTOM_CLASS_COLORS = RAID_CLASS_COLORS
ITEM_QUALITY_COLORS = {}
for q = 0, 7 do ITEM_QUALITY_COLORS[q] = { r=1, g=1, b=1, hex="|cffffffff" } end
NORMAL_FONT_COLOR = { r=1, g=0.82, b=0 }
HIGHLIGHT_FONT_COLOR = { r=1, g=1, b=1 }

IsInGuild = function() return true end
IsInGroup = function() return true end
IsInRaid = function() return true end
GetNumGroupMembers = function() return 3 end
GetNumSubgroupMembers = function() return 2 end
GetRaidRosterInfo = function(i)
	if i == 1 then return "Testpaladin", 2, 1, 60, "Paladin", "PALADIN", "Molten Core", true, false, "HEALER", false end
	if i == 2 then return "Guildtank", 1, 1, 60, "Warrior", "WARRIOR", "Molten Core", true, false, "MAINTANK", false end
	if i == 3 then return "Guildhealer", 0, 1, 60, "Priest", "PRIEST", "Molten Core", true, false, "HEALER", false end
	return nil
end
UnitIsGroupLeader = function(u) return u == "player" end
UnitIsGroupAssistant = function(u) return u == "player" or u == "raid1" end
GetGuildInfo = function() return "Pluribus Guild", "Officer", 1 end
GetNumGuildMembers = function() return 3, 2, 2 end
GetGuildRosterInfo = function(i)
	if i == 1 then return "Testpaladin-ForeverEU", "Officer", 1, 60, "Paladin", "Stormwind", "Main", "Offi", true, 0, "PALADIN" end
	if i == 2 then return "Guildtank-ForeverEU", "Raider", 2, 60, "Warrior", "Molten Core", "MT", "", true, 0, "WARRIOR" end
	if i == 3 then return "Guildalt-ForeverEU", "Member", 3, 45, "Mage", "Ironforge", "Alt of Testpaladin", "", false, 0, "MAGE" end
	return nil
end
GetGuildRosterLastOnline = function(i) return 0, 0, (i == 3) and 5 or 0, 0 end
GuildRoster = function() end
C_GuildInfo = { GuildRoster = GuildRoster, CanEditOfficerNote = function() return true end }
GetGuildBankMoney = function() return 5000000 end
DepositGuildBankMoney = function() end

-- Zone & Map API
GetZoneText = function() return "Elwynn Forest" end
GetRealZoneText = function() return "Elwynn Forest" end
GetSubZoneText = function() return "Goldshire" end
GetMinimapZoneText = function() return "Goldshire" end
IsInInstance = function() return false, "none" end
GetInstanceInfo = function() return "Azeroth", "none", 0, "", 5, 0, false, 0 end
GetPlayerFacing = function() return 1.57 end
C_Map = {
	GetBestMapForUnit = function() return 1429 end,
	GetPlayerMapPosition = function() return { x = 0.42, y = 0.65, GetXY = function(s) return s.x, s.y end } end,
	GetMapInfo = function(id) return { mapID = id or 1429, name = "Elwynn Forest", parentMapID = 1415, mapType = 3 } end,
	GetMapWorldSize = function() return 3470, 2314 end,
	GetWorldPosFromMapPos = function(_, pos) return 0, { x = -9460, y = 64 } end,
	GetMapPosFromWorldPos = function() return 1429, { x = 0.42, y = 0.65, GetXY = function(s) return s.x, s.y end } end,
	GetMapChildrenInfo = function() return {} end,
}

-- Items, Bags, Inventory, Spells, Professions, AH, Quests
local MOCK_ITEMS = {
	[19019] = { "Thunderfury, Blessed Blade of the Windseeker", "|cffff8000|Hitem:19019::::::::60:::::::|h[Thunderfury, Blessed Blade of the Windseeker]|h|r", 5, 80, 60, "Weapon", "One-Handed Swords", 1, "INVTYPE_WEAPON", "Interface\\Icons\\INV_Sword_39", 250000, 2, 7 },
	[13468] = { "Black Lotus", "|cff1eff00|Hitem:13468::::::::60:::::::|h[Black Lotus]|h|r", 2, 60, 0, "Trade Goods", "Herb", 20, "", "Interface\\Icons\\INV_Misc_Herb_BlackLotus", 5000, 7, 9 },
	[13512] = { "Flask of Supreme Power", "|cffffffff|Hitem:13512::::::::60:::::::|h[Flask of Supreme Power]|h|r", 1, 60, 50, "Consumable", "Flask", 5, "", "Interface\\Icons\\INV_Potion_41", 10000, 0, 3 },
	[6948]  = { "Hearthstone", "|cffffffff|Hitem:6948::::::::60:::::::|h[Hearthstone]|h|r", 1, 1, 0, "Miscellaneous", "Other", 1, "", "Interface\\Icons\\INV_Misc_Rune_01", 0, 15, 0 },
	[12808] = { "Essence of Undeath", "|cff1eff00|Hitem:12808::::::::60:::::::|h[Essence of Undeath]|h|r", 2, 55, 0, "Trade Goods", "Elemental", 10, "", "Interface\\Icons\\Spell_Shadow_ShadeTrueSight", 2000, 7, 10 },
}
GetItemInfo = function(idOrLink)
	SIM.apiCalls.GetItemInfo = (SIM.apiCalls.GetItemInfo or 0) + 1
	local id = tonumber(idOrLink) or (type(idOrLink) == "string" and tonumber(idOrLink:match("item:(%d+)")))
	local row = id and MOCK_ITEMS[id]
	if row then return table.unpack(row) end
	if id and id > 0 then
		return "Item #" .. id, "|cff1eff00|Hitem:" .. id .. "::::::::60:::::::|h[Item #" .. id .. "]|h|r", 2, 55, 50, "Armor", "Plate", 1, "INVTYPE_CHEST", "Interface\\Icons\\INV_Misc_QuestionMark", 12500, 4, 4
	end
	return nil
end
GetItemInfoInstant = function(idOrLink)
	local id = tonumber(idOrLink) or (type(idOrLink) == "string" and tonumber(idOrLink:match("item:(%d+)"))) or 0
	return id, "Weapon", "One-Handed Swords", "INVTYPE_WEAPON", "Interface\\Icons\\INV_Sword_39", 2, 7
end
GetItemIcon = function() return "Interface\\Icons\\INV_Misc_QuestionMark" end
GetItemCount = function(id) return (tonumber(id) == 13468) and 4 or 1 end
GetItemStats = function() return { ITEM_MOD_INTELLECT_SHORT = 20, ITEM_MOD_STAMINA_SHORT = 15 } end
GetInventoryItemLink = function(u, slot) return (slot == 16) and MOCK_ITEMS[19019][2] or nil end
GetInventoryItemID = function(u, slot) return (slot == 16) and 19019 or nil end
GetInventorySlotInfo = function(name) return 16, "Interface\\Icons\\INV_Sword_39" end
C_Item = { GetItemInfo = GetItemInfo, GetItemInfoInstant = GetItemInfoInstant, GetItemCount = GetItemCount, GetItemIconByID = GetItemIcon }

GetContainerNumSlots = function(b) return (b >= 0 and b <= 4) and 16 or 0 end
GetContainerItemInfo = function(b, s)
	if b == 0 and s == 1 then return "Interface\\Icons\\INV_Misc_Herb_BlackLotus", 4, false, 2, false, false, MOCK_ITEMS[13468][2], false, false, 13468 end
	if b == 0 and s == 2 then return "Interface\\Icons\\INV_Misc_Rune_01", 1, false, 1, false, false, MOCK_ITEMS[6948][2], false, false, 6948 end
	return nil
end
GetContainerItemLink = function(b, s)
	if b == 0 and s == 1 then return MOCK_ITEMS[13468][2] end
	if b == 0 and s == 2 then return MOCK_ITEMS[6948][2] end
	return nil
end
GetContainerItemID = function(b, s)
	if b == 0 and s == 1 then return 13468 end
	if b == 0 and s == 2 then return 6948 end
	return nil
end
GetContainerNumFreeSlots = function() return 14, 0 end
UseContainerItem = function() end
PickupContainerItem = function() end
C_Container = {
	GetContainerNumSlots = GetContainerNumSlots,
	GetContainerNumFreeSlots = GetContainerNumFreeSlots,
	GetContainerItemLink = GetContainerItemLink,
	GetContainerItemID = GetContainerItemID,
	GetContainerItemInfo = function(b, s)
		local tex, cnt, locked, qual, _, _, link, _, _, id = GetContainerItemInfo(b, s)
		if not id then return nil end
		return { iconFileID = tex, stackCount = cnt, isLocked = locked, quality = qual, hyperlink = link, itemID = id }
	end,
	UseContainerItem = UseContainerItem,
	PickupContainerItem = PickupContainerItem,
}

GetSpellInfo = function(idOrName)
	local name = type(idOrName) == "string" and idOrName or ("Spell #" .. tostring(idOrName or 0))
	return name, "Rank 1", "Interface\\Icons\\Spell_Holy_FlashHeal", 1500, 0, 40, tonumber(idOrName) or 19750
end
GetSpellCooldown = function() return 0, 0, 1 end
GetSpellLink = function(id) return "|cff71d5ff|Hspell:" .. tostring(id or 19750) .. "|h[Flash of Light]|h|r" end
IsSpellKnown = function() return true end
IsPlayerSpell = function() return true end
GetNumSpellTabs = function() return 1 end
GetSpellTabInfo = function() return "Holy", "Interface\\Icons\\Spell_Holy_FlashHeal", 0, 2 end
GetSpellBookItemName = function(i) return (i == 1) and "Flash of Light" or "Cleanse", "Rank 6" end
GetSpellBookItemInfo = function() return "SPELL", 19750 end
IsSpellInRange = function(spell, unit) return 1 end
C_Spell = {
	GetSpellInfo = function(id) return { name = "Flash of Light", iconID = 135907, spellID = tonumber(id) or 19750 } end,
	IsSpellInRange = function(spell, unit) return true end,
}
GetNumSkillLines = function() return 2 end
GetSkillLineInfo = function(i)
	if i == 1 then return "Professions", 1, false, 0, 0, 0, 0, 0, 0, 0, 0, 0 end
	if i == 2 then return "Alchemy", 0, false, 300, 0, 0, 300, 1, 0, 0, 0, 0 end
	return nil
end
GetNumTradeSkills = function() return 1 end
GetTradeSkillInfo = function(i) return "Flask of Supreme Power", "optimal", 2, false end
GetTradeSkillItemLink = function() return MOCK_ITEMS[13512][2] end
GetTradeSkillRecipeLink = function() return "|cffffd000|Henchant:17636|h[Alchemy: Flask of Supreme Power]|h|r" end
GetTradeSkillNumReagents = function() return 1 end
GetTradeSkillReagentInfo = function() return "Black Lotus", "Interface\\Icons\\INV_Misc_Herb_BlackLotus", 1, 4 end
GetTradeSkillReagentItemLink = function() return MOCK_ITEMS[13468][2] end
GetTradeSkillLine = function() return "Alchemy", 300, 300 end
GetTradeSkillSelectionIndex = function() return 1 end
GetNumCrafts = function() return 0 end
GetCraftDisplaySkillLine = function() return nil end

-- Auction House API
CanSendAuctionQuery = function() return true, true end
QueryAuctionItems = function() end
GetNumAuctionItems = function(listType)
	if listType == "list" then return 2, 2 end
	if listType == "owner" then return 1, 1 end
	return 0, 0
end
GetAuctionItemInfo = function(listType, idx)
	if idx == 1 then
		return "Black Lotus", "Interface\\Icons\\INV_Misc_Herb_BlackLotus", 1, 2, true, 0, "req", 450000, 1000, 500000, 0, 0, "SellerA", nil, nil, nil, 13468
	end
	if idx == 2 then
		return "Essence of Undeath", "Interface\\Icons\\INV_Misc_QuestionMark", 2, 2, true, 0, "req", 100000, 500, 120000, 0, 0, "SellerB", nil, nil, nil, 12808
	end
	return nil
end
GetAuctionItemLink = function(listType, idx) return (idx == 1) and MOCK_ITEMS[13468][2] or MOCK_ITEMS[12808][2] end
GetAuctionItemTimeLeft = function() return 3 end
GetAuctionSellItemInfo = function() return "Black Lotus", "Interface\\Icons\\INV_Misc_Herb_BlackLotus", 1, 2, true, 5000, 450000, 500000, 1, 1 end
StartAuction = function() end
PlaceAuctionBid = function() end
CancelAuction = function() end
ClickAuctionSellItemButton = function() end
SortAuctionItems = function() end

-- Quests, Mail, Merchant, Loot, CombatLog
GetNumQuestLogEntries = function()
	SIM.apiCalls.GetNumQuestLogEntries = (SIM.apiCalls.GetNumQuestLogEntries or 0) + 1
	return 1, 1
end
GetQuestLogTitle = function(i) return "A Threat Within", 1, nil, false, false, false, false, 783 end
GetQuestLogSelection = function() return 1 end
GetNumQuestLeaderBoards = function() return 1 end
GetQuestLogLeaderBoard = function() return "Deputy Willem spoken to: 0/1", "event", false end
C_QuestLog = {
	GetNumQuestLogEntries = GetNumQuestLogEntries,
	IsQuestFlaggedCompleted = function() return false end,
	GetQuestObjectives = function() return {} end,
}
IsQuestFlaggedCompleted = C_QuestLog.IsQuestFlaggedCompleted
GetInboxNumItems = function() return 0, 0 end
GetInboxHeaderInfo = function() return nil end
GetMerchantNumItems = function() return 1 end
GetMerchantItemInfo = function() return "Refreshing Spring Water", "Interface\\Icons\\INV_Drink_07", 5, 5, -1, true, false end
GetMerchantItemLink = function() return "|cffffffff|Hitem:159::::::::1:::::::|h[Refreshing Spring Water]|h|r" end
GetRepairAllCost = function() return 1500, true end
CanMerchantRepair = function() return true end
RepairAllItems = function() end
GetNumLootItems = function() return 1 end
GetLootSlotInfo = function() return "Interface\\Icons\\INV_Misc_Herb_BlackLotus", "Black Lotus", 1, 2, false end
GetLootSlotLink = function() return MOCK_ITEMS[13468][2] end
CombatLogGetCurrentEventInfo = function()
	return SIM.now, "SPELL_DAMAGE", false, "Player-1001-00000001", "Testpaladin", 0x511, 0,
		"Creature-0-1001-409-1-11502-00000001", "Ragnaros", 0x10a48, 0,
		20473, "Holy Shock", 2, 1450, 0, 2, 0, 0, 0, true
end

-- Chat & Addon Comms (with flood / throttle monitoring!)
local _commsHistory = {}
local function RecordAddonMessage(prefix, msg, channel, target)
	local now = SIM.now
	table.insert(_commsHistory, now)
	table.insert(SIM.commsLog, { t = now, prefix = tostring(prefix), len = #(tostring(msg or "")), channel = tostring(channel or "") })
	-- Sliding 1-second window peak
	local cnt = 0
	for i = #_commsHistory, 1, -1 do
		if now - _commsHistory[i] <= 1.0 then cnt = cnt + 1 else break end
	end
	if cnt > SIM.commsPeakPerSec then SIM.commsPeakPerSec = cnt end
	return true
end
C_ChatInfo = {
	RegisterAddonMessagePrefix = function() return true end,
	SendAddonMessage = RecordAddonMessage,
	IsAddonMessagePrefixRegistered = function() return true end,
}
RegisterAddonMessagePrefix = C_ChatInfo.RegisterAddonMessagePrefix
SendAddonMessage = C_ChatInfo.SendAddonMessage
SendChatMessage = function() end
GetChannelList = function() return 1, "General", false, 2, "Trade", false, 4, "LookingForGroup", false end

-- C_Timer with deterministic simulator stepping
C_Timer = {
	After = function(delay, fn)
		if type(fn) ~= "function" then return end
		table.insert(SIM.timers, { fireAt = SIM.now + math.max(0, tonumber(delay) or 0), fn = fn, cancelled = false })
	end,
	NewTimer = function(delay, fn)
		local t = { fireAt = SIM.now + math.max(0, tonumber(delay) or 0), fn = fn, cancelled = false }
		t.Cancel = function(s) s.cancelled = true end
		table.insert(SIM.timers, t)
		return t
	end,
	NewTicker = function(interval, fn, iterations)
		local t = {
			fireAt = SIM.now + math.max(0.05, tonumber(interval) or 1),
			interval = math.max(0.05, tonumber(interval) or 1),
			fn = fn,
			remaining = iterations,
			cancelled = false,
		}
		t.Cancel = function(s) s.cancelled = true end
		table.insert(SIM.timers, t)
		return t
	end,
}

-- ----------------------------------------------------------------------------
-- 5. Simulator Control Methods (called from Node runner)
-- ----------------------------------------------------------------------------
function SIM:FireEvent(event, ...)
	local listeners = SIM.eventListeners[event]
	if not listeners then return 0 end
	local snapshot = {}
	for frame in pairs(listeners) do
		table.insert(snapshot, frame)
	end
	for _, frame in ipairs(snapshot) do
		if frame._events[event] and frame._scripts.OnEvent then
			local ok, err = pcall(frame._scripts.OnEvent, frame, event, ...)
			if not ok then
				SIM:RecordError("event:" .. event .. ":" .. tostring(frame._name or "anon"), err)
			end
		end
	end
	return #snapshot
end

function SIM:StepTime(dt)
	dt = tonumber(dt) or 0.016
	SIM.now = SIM.now + dt

	-- Fire due C_Timer callbacks (snapshot to avoid infinite self-requeue in same tick)
	local due = {}
	local keep = {}
	for _, t in ipairs(SIM.timers) do
		if not t.cancelled then
			if t.fireAt <= SIM.now then
				table.insert(due, t)
			else
				table.insert(keep, t)
			end
		end
	end
	SIM.timers = keep
	for _, t in ipairs(due) do
		if not t.cancelled then
			local ok, err = pcall(t.fn, t)
			if not ok then
				SIM:RecordError("C_Timer", err)
			end
			if t.interval and not t.cancelled then
				if t.remaining then
					t.remaining = t.remaining - 1
					if t.remaining <= 0 then t.cancelled = true end
				end
				if not t.cancelled then
					t.fireAt = SIM.now + t.interval
					table.insert(SIM.timers, t)
				end
			end
		end
	end

	-- Tick all visible frames with OnUpdate and measure per-handler & total frame budget!
	local active = {}
	for frame in pairs(SIM.onUpdateFrames) do
		if frame._scripts.OnUpdate and frame:IsVisible() then
			table.insert(active, frame)
		end
	end
	local tickStart = os.clock()
	for _, frame in ipairs(active) do
		local fn = frame._scripts.OnUpdate
		if fn then
			local hStart = os.clock()
			local ok, err = pcall(fn, frame, dt)
			local hMs = (os.clock() - hStart) * 1000.0
			if not ok then
				SIM:RecordError("OnUpdate:" .. tostring(frame._name or "anon"), err)
			end
			if hMs > (SIM.maxHandlerMs or 0) then
				SIM.maxHandlerMs = hMs
				local info = debug and debug.getinfo and debug.getinfo(fn, "Sl") or nil
				SIM.slowestOnUpdateSrc = string.format(
					"%s (%s:%s)",
					tostring(frame._name or "anon"),
					tostring(info and info.short_src or "?"),
					tostring(info and info.linedefined or "?")
				)
			end
		end
	end
	local elapsedMs = (os.clock() - tickStart) * 1000.0
	SIM.onUpdateTicksRun = SIM.onUpdateTicksRun + 1
	if elapsedMs > SIM.maxOnUpdateMs then SIM.maxOnUpdateMs = elapsedMs end
	-- Note: Fengari pure-JS Lua VM runs ~30-50x slower than native C Lua 5.1 in WoW.
	-- A 250ms tick in Fengari (~5-8ms in native WoW) signals a genuine frame-budget stall!
	if elapsedMs > 250.0 then SIM.onUpdateSlowTicks = SIM.onUpdateSlowTicks + 1 end
end

function SIM:RunSlash(cmd, args)
	cmd = tostring(cmd or ""):lower()
	for key, fn in pairs(SlashCmdList) do
		for i = 1, 10 do
			local slash = _G["SLASH_" .. key .. i]
			if not slash then break end
			if slash:lower() == cmd then
				local ok, err = pcall(fn, args or "")
				if not ok then
					SIM:RecordError("slash:" .. cmd, err)
				end
				return true
			end
		end
	end
	return false
end

function SIM:SetCombat(state)
	local nextState = state and true or false
	if nextState == SIM.inCombat then return end
	if nextState then
		SIM.inCombat = true
		SIM:FireEvent("PLAYER_REGEN_DISABLED")
	else
		SIM.inCombat = false
		SIM:FireEvent("PLAYER_REGEN_ENABLED")
	end
end

function SIM:SetAffectingCombatOnly(state)
	SIM.affectingCombatOnly = state and true or false
end

-- Temporarily simulates strict Classic 1.60.1 environment without modern C_* namespaces,
-- with legacy rank-prefixed UnitAura and legacy 8-prefix CombatLogGetCurrentEventInfo.
function SIM:WithClassicLegacyEnv(fn)
	local saved = {
		C_Timer = _G.C_Timer,
		C_Container = _G.C_Container,
		C_ChatInfo = _G.C_ChatInfo,
		C_Spell = _G.C_Spell,
		C_UnitAuras = _G.C_UnitAuras,
		GetNumGroupMembers = _G.GetNumGroupMembers,
		GetNumSubgroupMembers = _G.GetNumSubgroupMembers,
		GetNumRaidMembers = _G.GetNumRaidMembers,
		GetNumPartyMembers = _G.GetNumPartyMembers,
		UnitAura = _G.UnitAura,
		CombatLogGetCurrentEventInfo = _G.CombatLogGetCurrentEventInfo,
		COMBATLOG_OBJECT_AFFILIATION_MINE = _G.COMBATLOG_OBJECT_AFFILIATION_MINE,
		COMBATLOG_OBJECT_AFFILIATION_PARTY = _G.COMBATLOG_OBJECT_AFFILIATION_PARTY,
		COMBATLOG_OBJECT_AFFILIATION_RAID = _G.COMBATLOG_OBJECT_AFFILIATION_RAID,
		COMBATLOG_OBJECT_REACTION_FRIENDLY = _G.COMBATLOG_OBJECT_REACTION_FRIENDLY,
	}
	_G.C_Timer = nil
	_G.C_Container = nil
	_G.C_ChatInfo = nil
	_G.C_Spell = nil
	_G.C_UnitAuras = nil
	_G.GetNumGroupMembers = nil
	_G.GetNumSubgroupMembers = nil
	_G.GetNumRaidMembers = function() return 3 end
	_G.GetNumPartyMembers = function() return 2 end
	_G.COMBATLOG_OBJECT_AFFILIATION_MINE = nil
	_G.COMBATLOG_OBJECT_AFFILIATION_PARTY = nil
	_G.COMBATLOG_OBJECT_AFFILIATION_RAID = nil
	_G.COMBATLOG_OBJECT_REACTION_FRIENDLY = nil
	_G.UnitAura = function(u, idx, filter)
		if idx == 1 and filter == "HARMFUL" and u == "raid1" then
			return "Living Bomb", "Rank 1", "Interface\\Icons\\INV_Enchant_EssenceAstralSmall", 1, "Magic", 8, SIM.now + 6, "target", false, false, 20475
		elseif idx == 1 and u == "player" then
			return "Legacy Renew", "Rank 9", "Interface\\Icons\\Spell_Holy_Renew", 1, nil, 15, SIM.now + 12, "player", false, false, 25315
		end
		return nil
	end
	_G.CombatLogGetCurrentEventInfo = function()
		return SIM.now, "SPELL_DAMAGE", "Player-1001-00000001", "Testpaladin", 0x511,
			"Creature-0-1001-409-1-11502-00000001", "Ragnaros", 0x10a48,
			20473, "Holy Shock", 2, 1450, 0, 2, 0, 0, 0, true
	end
	local ok, err = pcall(fn)
	for k, v in pairs(saved) do _G[k] = v end
	if not ok then
		SIM:RecordError("ClassicLegacyEnv", err)
	end
	return ok, err
end
