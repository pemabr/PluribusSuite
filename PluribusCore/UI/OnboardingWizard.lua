-- PluribusCore First-Startup Config Walkthrough & Interactive Tutorial
-- Automatically opens once on first launch (out of combat) so players can configure
-- their role preset, HealBot visibility mode, HUD overlays, Guild Hive sync, and learn
-- core shortcuts. Re-openable anytime via /plbsetup, /plbtutorial, or Settings -> General & UI.

PluribusOnboardingWizard = {
	frame = nil,
	step = 1,
	totalSteps = 5,
	selectedRole = "solo",
	autoScheduled = false,
	STEPS = {
		{ id = 1, short = "1. Rolle",    title = "Willkommen bei Pluribus Suite" },
		{ id = 2, short = "2. HealBot",  title = "HealBot & Decursive Sichtbarkeit" },
		{ id = 3, short = "3. HUD",      title = "HUD-Overlays & Anzeigen" },
		{ id = 4, short = "4. Gilde",    title = "Guild Hive-Mind & Sync" },
		{ id = 5, short = "5. Tutorial", title = "Schnell-Tutorial & Befehle" },
	},
}
_G.PluribusOnboardingWizard = PluribusOnboardingWizard

local function EnsureCoreDB()
	if type(_G.PluribusCoreDB) ~= "table" then
		_G.PluribusCoreDB = {}
	end
	return _G.PluribusCoreDB
end

local function GetHiveCfg()
	if _G.PluribusHive and _G.PluribusHive.GetConfig then
		return _G.PluribusHive:GetConfig()
	end
	return {}
end

local function SetHiveCfg(key, val)
	if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.SetSetting then
		_G.PluribusSettingsPanel:SetSetting("Pluribus", key, val)
	elseif _G.PluribusHive and _G.PluribusHive.SetConfig then
		_G.PluribusHive:SetConfig(key, val)
	end
end

local function ClearChildren(container)
	if not container then return end
	if container.GetChildren then
		local children = { container:GetChildren() }
		for _, ch in ipairs(children) do
			ch:Hide()
			ch:SetParent(nil)
		end
	end
	if container.GetRegions then
		local regions = { container:GetRegions() }
		for _, rg in ipairs(regions) do
			rg:Hide()
			rg:SetParent(nil)
		end
	end
end

function PluribusOnboardingWizard:HasCompletedOnboarding()
	local db = EnsureCoreDB()
	return db.onboardingCompleted == true
end

function PluribusOnboardingWizard:MarkCompleted(skipped)
	local db = EnsureCoreDB()
	db.onboardingCompleted = true
	db.onboardingCompletedAt = (time and time()) or 0
	db.onboardingRole = self.selectedRole
	db.onboardingSkipped = (skipped == true)
end

function PluribusOnboardingWizard:ResetOnboarding()
	local db = EnsureCoreDB()
	db.onboardingCompleted = false
	db.onboardingSkipped = false
end

function PluribusOnboardingWizard:ShouldAutoOpen()
	if self:HasCompletedOnboarding() then
		return false
	end
	if InCombatLockdown and InCombatLockdown() then
		return false
	end
	return true
end

local function NotifyCombatBlocked()
	if InCombatLockdown and InCombatLockdown() then
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification("HealBot-Änderungen sind im Kampf gesperrt — bitte nach dem Kampf erneut versuchen.", 2.5)
		end
		return true
	end
	return false
end

function PluribusOnboardingWizard:ApplyRolePreset(roleId)
	if NotifyCombatBlocked() then
		return false
	end
	local norm = tostring(roleId or "solo"):lower()
	if norm ~= "healer" and norm ~= "tank" and norm ~= "solo" then
		norm = "solo"
	end
	self.selectedRole = norm
	local db = EnsureCoreDB()
	db.onboardingRole = norm

	local hd = _G.PluribusHealDecursive
	if hd and not hd.initialized and hd.Initialize then
		pcall(hd.Initialize, hd)
	end

	if norm == "healer" then
		if hd and hd.SetDisplayMode then
			hd:SetDisplayMode("always")
		end
		SetHiveCfg("showCooldownOverlay", true)
		SetHiveCfg("showRaidMarkerBar", false)
		SetHiveCfg("showIdTip", true)
	elseif norm == "tank" then
		if hd and hd.SetDisplayMode then
			hd:SetDisplayMode("group")
		end
		SetHiveCfg("showCooldownOverlay", true)
		SetHiveCfg("showRaidMarkerBar", true)
		SetHiveCfg("showIdTip", true)
	else
		-- DPS / Solo / Leveling: keep HealBot tucked away until joining a group/raid
		if hd and hd.SetDisplayMode then
			hd:SetDisplayMode("group")
		end
		SetHiveCfg("showCooldownOverlay", false)
		SetHiveCfg("showRaidMarkerBar", false)
		SetHiveCfg("showIdTip", true)
	end

	if self.frame and self.frame:IsShown() then
		self:RenderStep()
	end
	return norm
end

function PluribusOnboardingWizard:EnsureFrame()
	if self.frame then return self.frame end
	local UI = _G.PluribusUIFramework
	if not UI then return nil end

	local ver = _G.PLURIBUS_SUITE_VERSION or "2.2"
	local f = UI:CreateFrame(
		"PluribusOnboardingWizardFrame",
		UIParent,
		720,
		520,
		"Pluribus Setup-Assistent & Tutorial",
		"Erstkonfiguration & Kurzanleitung · v" .. tostring(ver)
	)
	f:ClearAllPoints()
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
	f:SetFrameStrata("DIALOG")
	f:SetFrameLevel(90)

	-- Step navigation bar
	local stepBar = CreateFrame("Frame", nil, f.content)
	stepBar:SetSize(692, 30)
	stepBar:SetPoint("TOPLEFT", f.content, "TOPLEFT", 14, -8)
	f.stepBar = stepBar
	f.stepBtns = {}

	local bx = 0
	local bw = 132
	for idx, st in ipairs(self.STEPS) do
		local btn = UI:CreateButton(stepBar, st.short, bw, 24, function()
			PluribusOnboardingWizard:GoToStep(idx)
		end)
		btn:SetPoint("TOPLEFT", stepBar, "TOPLEFT", bx, -2)
		f.stepBtns[idx] = btn
		bx = bx + bw + 8
	end

	-- Progress bar strip under step tabs
	local progBg = CreateFrame("Frame", nil, f.content)
	progBg:SetSize(692, 4)
	progBg:SetPoint("TOPLEFT", stepBar, "BOTTOMLEFT", 0, -4)
	local progBgTex = progBg:CreateTexture(nil, "BACKGROUND")
	progBgTex:SetAllPoints()
	if progBgTex.SetColorTexture then progBgTex:SetColorTexture(0.14, 0.19, 0.28, 0.9) end
	local progFill = progBg:CreateTexture(nil, "ARTWORK")
	progFill:SetPoint("TOPLEFT", progBg, "TOPLEFT", 0, 0)
	progFill:SetPoint("BOTTOMLEFT", progBg, "BOTTOMLEFT", 0, 0)
	progFill:SetWidth(138)
	if progFill.SetColorTexture then progFill:SetColorTexture(0.22, 0.74, 0.97, 0.95) end
	f.progFill = progFill
	f.progWidth = 692

	-- Main step body container
	local body = CreateFrame("Frame", nil, f.content)
	body:SetSize(692, 366)
	body:SetPoint("TOPLEFT", progBg, "BOTTOMLEFT", 0, -10)
	f.body = body

	-- Footer bar
	local footer = CreateFrame("Frame", nil, f.content)
	footer:SetSize(692, 34)
	footer:SetPoint("BOTTOMLEFT", f.content, "BOTTOMLEFT", 14, 10)
	f.footer = footer

	local skipBtn = UI:CreateButton(footer, "Überspringen", 118, 26, function()
		PluribusOnboardingWizard:Finish(true)
	end)
	skipBtn:SetPoint("LEFT", footer, "LEFT", 0, 0)
	f.skipBtn = skipBtn

	local stepCounter = UI:CreateLabel(footer, "Schritt 1 von 5", 0.65, 0.74, 0.86, "GameFontHighlightSmall")
	stepCounter:SetPoint("LEFT", skipBtn, "RIGHT", 14, 0)
	f.stepCounter = stepCounter

	local nextBtn = UI:CreateButton(footer, "Weiter ->", 168, 26, function()
		if PluribusOnboardingWizard.step >= PluribusOnboardingWizard.totalSteps then
			PluribusOnboardingWizard:Finish(false)
		else
			PluribusOnboardingWizard:GoToStep(PluribusOnboardingWizard.step + 1)
		end
	end, true)
	nextBtn:SetPoint("RIGHT", footer, "RIGHT", 0, 0)
	f.nextBtn = nextBtn

	local backBtn = UI:CreateButton(footer, "<- Zurück", 104, 26, function()
		if PluribusOnboardingWizard.step > 1 then
			PluribusOnboardingWizard:GoToStep(PluribusOnboardingWizard.step - 1)
		end
	end)
	backBtn:SetPoint("RIGHT", nextBtn, "LEFT", -8, 0)
	f.backBtn = backBtn

	f:Hide()
	self.frame = f
	return f
end

function PluribusOnboardingWizard:RenderStep()
	local f = self:EnsureFrame()
	if not f then return end
	local UI = _G.PluribusUIFramework
	if not UI then return end

	local step = math.max(1, math.min(self.totalSteps, tonumber(self.step) or 1))
	self.step = step

	-- Update header pills, progress fill & footer controls
	for idx, btn in ipairs(f.stepBtns or {}) do
		if btn.SetActive then
			btn:SetActive(idx == step)
		end
	end
	if f.progFill and f.progWidth then
		f.progFill:SetWidth(math.max(24, math.floor((f.progWidth * step) / self.totalSteps)))
	end
	if f.stepCounter then
		f.stepCounter:SetText(string.format("Schritt %d von %d — %s", step, self.totalSteps, self.STEPS[step].title))
	end
	if f.backBtn then
		if step > 1 then f.backBtn:Show() else f.backBtn:Hide() end
	end
	if f.nextBtn then
		f.nextBtn:SetText(step >= self.totalSteps and "Abschließen & Speichern" or "Weiter ->")
	end

	local body = f.body
	ClearChildren(body)

	local bodyW = 692
	local heading = UI:CreateLabel(body, "|cff38bdf8" .. self.STEPS[step].title .. "|r", 1, 1, 1, "GameFontNormalLarge")
	heading:SetPoint("TOPLEFT", body, "TOPLEFT", 2, -2)

	if step == 1 then
		local pName = (UnitName and UnitName("player")) or "Abenteurer"
		local pClass = (UnitClass and select(1, UnitClass("player"))) or ""
		local intro = UI:CreateLabel(
			body,
			string.format(
				"Willkommen, |cfffbbf24%s|r%s! Dieser kurze Assistent richtet Pluribus in unter 30 Sekunden passend für deinen Spielstil ein, damit nichts unnötig in der Bildschirmmitte aufpoppt.",
				tostring(pName),
				pClass ~= "" and (" (" .. tostring(pClass) .. ")") or ""
			),
			0.86, 0.91, 0.96, "GameFontHighlightSmall"
		)
		intro:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -6)
		intro:SetWidth(bodyW - 8)
		if intro.SetJustifyH then intro:SetJustifyH("LEFT") end

		local pickLbl = UI:CreateLabel(body, "|cff38bdf8Wähle dein Schnell-Profil (jederzeit anpassbar):|r", 1, 1, 1, "GameFontNormal")
		pickLbl:SetPoint("TOPLEFT", intro, "BOTTOMLEFT", 0, -16)

		local roles = {
			{
				id = "solo",
				title = "DPS / Solo & Leveling (Empfohlen)",
				desc = "HealBot bleibt Solo unsichtbar und erscheint automatisch in Gruppe/Raid. Kompass-Pfeil & idTip aktiv, minimaler HUD-Aufwand.",
				badge = "Standard",
			},
			{
				id = "healer",
				title = "Heiler (HealBot + Decursive)",
				desc = "HealBot + Decursive immer sichtbar (unten links über dem Chat), Hive Cooldowns aktiviert, Klassen-Heilzauber automatisch hinterlegt.",
				badge = "Healer",
			},
			{
				id = "tank",
				title = "Tank / Raid-Leiter",
				desc = "HealBot nur in Gruppe/Raid, Raid-Marker-Leiste & Hive Cooldowns aktiv, DBM Boss-Timer sofort einsatzbereit.",
				badge = "Raid",
			},
		}

		local ry = -84
		for _, role in ipairs(roles) do
			local card = UI:CreateCard(body, bodyW, 72)
			card:SetPoint("TOPLEFT", body, "TOPLEFT", 0, ry)

			local isSel = (self.selectedRole == role.id)
			local rTitle = UI:CreateLabel(card, (isSel and "|cff4ade80[Aktiv] |r" or "") .. "|cffffffff" .. role.title .. "|r", 1, 1, 1, "GameFontNormal")
			rTitle:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -10)

			local rDesc = UI:CreateLabel(card, role.desc, 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			rDesc:SetPoint("TOPLEFT", rTitle, "BOTTOMLEFT", 0, -6)
			rDesc:SetWidth(bodyW - 144)
			if rDesc.SetJustifyH then rDesc:SetJustifyH("LEFT") end

			local selBtn = UI:CreateButton(card, isSel and "Gewählt" or "Auswählen", 108, 26, function()
				PluribusOnboardingWizard:ApplyRolePreset(role.id)
			end, isSel)
			selBtn:SetPoint("RIGHT", card, "RIGHT", -12, 0)

			ry = ry - 80
		end

		local hint = UI:CreateLabel(body, "|cff94a3b8Tipp: Im nächsten Schritt kannst du HealBot & alle Overlays noch exakt nach Wunsch feinjustieren.|r", nil, nil, nil, "GameFontHighlightSmall")
		hint:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 2, 4)

	elseif step == 2 then
		local hd = _G.PluribusHealDecursive
		if hd and not hd.initialized and hd.Initialize and not (InCombatLockdown and InCombatLockdown()) then
			pcall(hd.Initialize, hd)
		end

		local desc = UI:CreateLabel(
			body,
			"Bestimme, wann das HealBot + Decursive Grid auf deinem Bildschirm erscheint. Standardmäßig startet es sauber unten links über dem Chat — nicht in der Bildschirmmitte.",
			0.84, 0.89, 0.95, "GameFontHighlightSmall"
		)
		desc:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -6)
		desc:SetWidth(bodyW - 8)
		if desc.SetJustifyH then desc:SetJustifyH("LEFT") end

		if not hd then
			local warn = UI:CreateLabel(body, "|cfffbbf24PluribusHealer ist aktuell nicht geladen. Aktiviere es in der AddOn-Liste für HealBot & Decursive.|r", 1, 1, 1, "GameFontNormal")
			warn:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -24)
			return
		end

		local curMode = hd:GetDisplayMode()
		local modeDefs = {
			{
				mode = "always",
				title = "Immer an (Always On)",
				desc = "Zeigt HealBot auch allein (Solo) — ideal für Heiler, Selbstheilung & schnelles Entgiften/Bannen.",
			},
			{
				mode = "group",
				title = "Nur in Gruppe / Raid (Empfohlen)",
				desc = "Bleibt beim Solo-Questen komplett versteckt und erscheint automatisch, sobald du einer Gruppe oder einem Raid beitrittst.",
			},
			{
				mode = "off",
				title = "Immer aus (Always Off)",
				desc = "Deaktiviert das HealBot-Grid dauerhaft. Du kannst es später jederzeit über /hb oder Einstellungen aktivieren.",
			},
		}

		local my = -64
		for _, md in ipairs(modeDefs) do
			local card = UI:CreateCard(body, bodyW, 58)
			card:SetPoint("TOPLEFT", body, "TOPLEFT", 0, my)

			local active = (curMode == md.mode)
			local t = UI:CreateLabel(card, (active and "|cff4ade80* |r" or "") .. "|cffffffff" .. md.title .. "|r", 1, 1, 1, "GameFontNormal")
			t:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -8)

			local d = UI:CreateLabel(card, md.desc, 0.72, 0.80, 0.90, "GameFontHighlightSmall")
			d:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -4)
			d:SetWidth(bodyW - 144)
			if d.SetJustifyH then d:SetJustifyH("LEFT") end

			local btn = UI:CreateButton(card, active and "Aktiv" or "Wählen", 104, 24, function()
				if NotifyCombatBlocked() then return end
				hd:SetDisplayMode(md.mode)
				PluribusOnboardingWizard:RenderStep()
			end, active)
			btn:SetPoint("RIGHT", card, "RIGHT", -12, 0)

			my = my - 64
		end

		-- Skin + Live Position Test Card
		local utilCard = UI:CreateCard(body, bodyW, 92)
		utilCard:SetPoint("TOPLEFT", body, "TOPLEFT", 0, my - 4)

		local sLbl = UI:CreateLabel(utilCard, "|cff38bdf8HealBot Skin & Live-Positionsvorschau:|r", 1, 1, 1, "GameFontNormal")
		sLbl:SetPoint("TOPLEFT", utilCard, "TOPLEFT", 12, -10)

		local skins = { "Standard", "Party", "Raid40", "Square", "MUF" }
		local sx = 12
		for _, sk in ipairs(skins) do
			local sb = UI:CreateButton(utilCard, sk, 78, 22, function()
				if NotifyCombatBlocked() then return end
				hd:ApplySkin(sk)
				PluribusOnboardingWizard:RenderStep()
			end, (hd.config.activeSkin or "Standard") == sk)
			sb:SetPoint("TOPLEFT", utilCard, "TOPLEFT", sx, -34)
			sx = sx + 84
		end

		local testing = (hd.testBarCount or 0) > 0
		local testBtn = UI:CreateButton(utilCard, testing and "Test-Balken AUS" or "Position testen (5 Balken)", 186, 24, function()
			if NotifyCombatBlocked() then return end
			hd:SetTestBars(testing and 0 or 5)
			PluribusOnboardingWizard:RenderStep()
		end, testing)
		testBtn:SetPoint("TOPLEFT", utilCard, "TOPLEFT", 12, -62)

		local resetPosBtn = UI:CreateButton(utilCard, "Standard-Position (Unten links)", 204, 24, function()
			if NotifyCombatBlocked() then return end
			hd.config.point = { "BOTTOMLEFT", 24, 210 }
			if hd.gridFrame then
				hd.gridFrame:ClearAllPoints()
				hd.gridFrame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 24, 210)
			end
			hd:SaveConfig()
			hd:RequestRebuild()
			if UI.ShowNotification then
				UI:ShowNotification("HealBot-Position auf Unten links zurückgesetzt.", 2.0)
			end
		end)
		resetPosBtn:SetPoint("LEFT", testBtn, "RIGHT", 8, 0)

	elseif step == 3 then
		local desc = UI:CreateLabel(
			body,
			"Wähle aus, welche praktischen HUD-Overlays und Komfort-Leisten direkt aktiv sein sollen. Alle Fenster lassen sich per Maus frei verschieben.",
			0.84, 0.89, 0.95, "GameFontHighlightSmall"
		)
		desc:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -6)
		desc:SetWidth(bodyW - 8)
		if desc.SetJustifyH then desc:SetJustifyH("LEFT") end

		local cfg = GetHiveCfg()
		local connDB = (_G.PluribusHiveConnoisseur and _G.PluribusHiveConnoisseur.GetDB) and _G.PluribusHiveConnoisseur:GetDB() or nil
		local gj = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
		local gearDB = (gj and gj.GetGearDB) and gj:GetGearDB() or nil

		local y = -58
		local function AddToggleCard(titleText, subText, checked, onChange, requiredAddon)
			local availState, missingAddon = "loaded", nil
			if requiredAddon and UI.GetAddonAvailability then
				availState, missingAddon = UI:GetAddonAvailability(requiredAddon)
			end
			local unavailable = (availState ~= "loaded")
			local card = UI:CreateCard(body, bodyW, 44)
			card:SetPoint("TOPLEFT", body, "TOPLEFT", 0, y)
			local badge = ""
			if unavailable then
				badge = (availState == "missing") and " |cfff87171[Nicht installiert]|r" or " |cfffbbf24[Deaktiviert]|r"
			end
			local labelText = unavailable
				and ("|cff64748b" .. titleText .. "|r" .. badge .. "  |cff64748b— " .. subText .. "|r")
				or ("|cffffffff" .. titleText .. "|r  |cff94a3b8— " .. subText .. "|r")
			local cb
			cb = UI:CreateCheckbox(card, labelText, unavailable and false or checked, function(v)
				if unavailable then
					if cb and cb.SetChecked then cb:SetChecked(false) end
					return
				end
				if onChange then onChange(v) end
			end)
			cb:SetPoint("LEFT", card, "LEFT", 10, 0)
			if unavailable then
				card:SetAlpha(0.50)
				if cb.Disable then pcall(cb.Disable, cb) end
				card:EnableMouse(true)
				card:SetScript("OnEnter", function(selfC)
					if GameTooltip and UI.GetModuleUnavailableTooltip then
						local hdr, l1, l2 = UI:GetModuleUnavailableTooltip(missingAddon or requiredAddon, titleText, availState)
						GameTooltip:SetOwner(selfC, "ANCHOR_TOP")
						GameTooltip:SetText(hdr)
						GameTooltip:AddLine(l1, 0.88, 0.90, 0.94, true)
						GameTooltip:AddLine(l2, 0.62, 0.84, 0.98, true)
						GameTooltip:Show()
					end
				end)
				card:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
			end
			y = y - 50
		end

		AddToggleCard(
			"idTip Tooltip-IDs",
			"Zeigt Item-, Quest-, Zauber- & NPC-IDs direkt in Tooltips an",
			cfg.showIdTip ~= false,
			function(v) SetHiveCfg("showIdTip", v) end,
			"PluribusTooltips"
		)

		AddToggleCard(
			"Hive Cooldowns Leiste",
			"Kompakte Raid- & Gilden-Cooldown-Balken am linken Bildschirmrand",
			cfg.showCooldownOverlay == true,
			function(v) SetHiveCfg("showCooldownOverlay", v) end,
			"PluribusRaid"
		)

		AddToggleCard(
			"Raid-Marker-Leiste",
			"Schnell-Leiste oben für Totenkopf/Kreuz, Pull-Timer & Ready-Check",
			cfg.showRaidMarkerBar == true,
			function(v) SetHiveCfg("showRaidMarkerBar", v) end,
			"PluribusRaid"
		)

		AddToggleCard(
			"Connoisseur Verbrauchsleiste",
			"1-Klick-Leiste für Essen, Wasser, Buff-Food, Tränke & Verbände",
			connDB and (connDB.showQuickBar == true) or false,
			function(v)
				if connDB then
					connDB.showQuickBar = v
					if _G.PluribusHiveConnoisseur and _G.PluribusHiveConnoisseur.RefreshQuickBar then
						_G.PluribusHiveConnoisseur:RefreshQuickBar()
					end
				end
			end,
			"PluribusInventory"
		)

		AddToggleCard(
			"XP & Gold/Std. Leiste",
			"Kompakte Erfahrungs- & Gold-pro-Stunde Leiste über den Aktionsleisten",
			gearDB and (gearDB.showXpBar == true) or false,
			function(v)
				if gearDB then
					gearDB.showXpBar = v
					if gj and gj.ToggleXPBar then
						if v then gj:ToggleXPBar(true) elseif gj.xpBarFrame then gj.xpBarFrame:Hide() end
					end
				end
			end,
			"PluribusGear"
		)

		AddToggleCard(
			"Minimap-Schnellbutton anzeigen",
			"Pluribus-Orb an der Minimap für 1-Klick-Zugriff auf Hauptmenü & Einstellungen",
			cfg.showMinimapOrb ~= false,
			function(v) SetHiveCfg("showMinimapOrb", v) end
		)

	elseif step == 4 then
		local desc = UI:CreateLabel(
			body,
			"Das Pluribus Guild Hive-Mind tauscht freiwillig Berufe, Rezepte, Marktpreise & Raid-Infos sicher über den Gilden-AddOn-Kanal aus. Du behältst volle Kontrolle.",
			0.84, 0.89, 0.95, "GameFontHighlightSmall"
		)
		desc:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -6)
		desc:SetWidth(bodyW - 8)
		if desc.SetJustifyH then desc:SetJustifyH("LEFT") end

		local cfg = GetHiveCfg()
		local y = -62
		local function AddPrivacyCard(titleText, subText, checked, onChange)
			local card = UI:CreateCard(body, bodyW, 54)
			card:SetPoint("TOPLEFT", body, "TOPLEFT", 0, y)
			local cb = UI:CreateCheckbox(card, "|cffffffff" .. titleText .. "|r", checked, onChange)
			cb:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -6)
			local sl = UI:CreateLabel(card, subText, 0.68, 0.77, 0.88, "GameFontHighlightSmall")
			sl:SetPoint("TOPLEFT", card, "TOPLEFT", 36, -30)
			y = y - 62
		end

		AddPrivacyCard(
			"Berufe & Rezepte mit der Gilde teilen",
			"Ermöglicht Gildenmitgliedern zu sehen, wer welches Rezept herstellen kann.",
			cfg.shareProfessions ~= false,
			function(v) SetHiveCfg("shareProfessions", v) end
		)

		AddPrivacyCard(
			"Markt- & Auktionshaus-Preise synchronisieren",
			"Teilt lokale AH-Scans automatisch als Preis-Referenz für Tooltips & Loot Tracker.",
			cfg.shareMarketData ~= false,
			function(v) SetHiveCfg("shareMarketData", v) end
		)

		AddPrivacyCard(
			"SOS-Notrufe in der offenen Welt (/sos)",
			"Sendet und empfängt Gilden-Hilferufe mit Karten-Koordinaten im Open-World PvP/PvE.",
			cfg.enableDistressSOS ~= false,
			function(v) SetHiveCfg("enableDistressSOS", v) end
		)

		AddPrivacyCard(
			"Gilden-Chat @Erwähnungen hervorheben",
			"Spielt einen dezenten Hinweis, wenn dich jemand im /g mit @DeinName erwähnt.",
			cfg.enableChatMentions ~= false,
			function(v) SetHiveCfg("enableChatMentions", v) end
		)

	elseif step == 5 then
		local desc = UI:CreateLabel(
			body,
			"Alles ist startklar! Hier ist dein kompaktes Pluribus-Tutorial mit den wichtigsten Funktionen und Slash-Befehlen:",
			0.84, 0.89, 0.95, "GameFontHighlightSmall"
		)
		desc:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -6)
		desc:SetWidth(bodyW - 8)
		if desc.SetJustifyH then desc:SetJustifyH("LEFT") end

		local cards = {
			{
				title = "1. Hauptmenü, Taschen & Berufe",
				lines = "|cfffbbf24/plb|r öffnet das Hauptmenü (oder Klick auf das Minimap-Symbol).\n|cfffbbf24/bags|r zeigt Alt- & Gilden-Taschen · |cfffbbf24/todo|r öffnet deine Einkaufsliste.",
			},
			{
				title = "2. HealBot & Decursive Klick-Heilung",
				lines = "|cfffbbf24/hb|r öffnet die 20 Klick-Zauber-Slots · |cfffbbf24/hb always|group|off|r wechselt die Sichtbarkeit.\nZiehe den HealBot-Balken an der Titelleiste an deine Wunschposition.",
			},
			{
				title = "3. Navigation, Kompass & Guides",
				lines = "|cfffbbf24/way 45 62 Ziel|r setzt sofort einen Kompass-Pfeil · |cfffbbf24/pin|r speichert deinen Standort.\n|cfffbbf24/guides|r & |cfffbbf24/forever|r bieten Leveling-, Beruf- & Sammel-Routen.",
			},
			{
				title = "4. Raid, DBM, Combat Meter & Feedback",
				lines = "|cfffbbf24/dbm test|r prüft Boss-Timer · |cfffbbf24/dps|r öffnet den Combat Meter · |cfffbbf24/plbcmds|r zeigt alle Befehle.\nÜber |cff38bdf8Bug / Idee|r oben rechts in jedem Fenster (oder |cfffbbf24/plbissue|r) kannst du Bugs melden!",
			},
		}

		local cy = -54
		for _, cd in ipairs(cards) do
			local card = UI:CreateCard(body, bodyW, 62)
			card:SetPoint("TOPLEFT", body, "TOPLEFT", 0, cy)
			local t = UI:CreateLabel(card, "|cff38bdf8" .. cd.title .. "|r", 1, 1, 1, "GameFontNormal")
			t:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -8)
			local b = UI:CreateLabel(card, cd.lines, 0.84, 0.89, 0.96, "GameFontHighlightSmall")
			b:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -4)
			b:SetWidth(bodyW - 24)
			if b.SetJustifyH then b:SetJustifyH("LEFT") end
			cy = cy - 68
		end

		local openMainBtn = UI:CreateButton(body, "Hauptmenü öffnen (/plb)", 172, 24, function()
			PluribusOnboardingWizard:Finish(false)
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("Overview")
			elseif _G.PluribusMainFrame and _G.PluribusMainFrame.Toggle then
				_G.PluribusMainFrame:Toggle()
			end
		end, true)
		openMainBtn:SetPoint("TOPLEFT", body, "TOPLEFT", 0, cy - 2)

		local cmdsBtn = UI:CreateButton(body, "Alle Befehle (/plbcmds)", 164, 24, function()
			if UI and UI.OpenCheatSheet then UI:OpenCheatSheet() end
		end)
		cmdsBtn:SetPoint("LEFT", openMainBtn, "RIGHT", 8, 0)

		local tip = UI:CreateLabel(body, "|cff94a3b8Später erneut öffnen: /plbsetup oder Einstellungen -> General & UI|r", nil, nil, nil, "GameFontHighlightSmall")
		tip:SetPoint("LEFT", cmdsBtn, "RIGHT", 12, 0)
	end
end

function PluribusOnboardingWizard:GoToStep(stepNum)
	self.step = math.max(1, math.min(self.totalSteps, tonumber(stepNum) or 1))
	self:RenderStep()
end

function PluribusOnboardingWizard:Open(startStep)
	if InCombatLockdown and InCombatLockdown() then
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification("Setup-Assistent kann außerhalb des Kampfes geöffnet werden.", 2.2)
		end
		return false
	end
	local f = self:EnsureFrame()
	if not f then return false end
	if startStep then
		self.step = math.max(1, math.min(self.totalSteps, tonumber(startStep) or 1))
	end
	self:RenderStep()
	f:Show()
	if _G.PluribusUIFramework and _G.PluribusUIFramework.BringToFront then
		_G.PluribusUIFramework:BringToFront(f)
	end
	return true
end

function PluribusOnboardingWizard:Close()
	if self.frame then
		self.frame:Hide()
	end
end

function PluribusOnboardingWizard:Finish(skipped)
	-- Cleanly turn off any active HealBot preview test bars when leaving the wizard (combat-safe)
	if _G.PluribusHealDecursive and (_G.PluribusHealDecursive.testBarCount or 0) > 0 then
		if InCombatLockdown and InCombatLockdown() then
			if not self._deferredTestBarClear then
				local waitF = CreateFrame("Frame")
				self._deferredTestBarClear = waitF
				waitF:RegisterEvent("PLAYER_REGEN_ENABLED")
				waitF:SetScript("OnEvent", function(selfF)
					selfF:UnregisterAllEvents()
					PluribusOnboardingWizard._deferredTestBarClear = nil
					if _G.PluribusHealDecursive and (_G.PluribusHealDecursive.testBarCount or 0) > 0 then
						pcall(function() _G.PluribusHealDecursive:SetTestBars(0) end)
					end
				end)
			end
		else
			pcall(function() _G.PluribusHealDecursive:SetTestBars(0) end)
		end
	end
	self:MarkCompleted(skipped == true)
	self:Close()
	if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
		local msg = skipped
			and "|cff94a3b8Pluribus Setup übersprungen.|r Jederzeit wieder öffnen mit |cff38bdf8/plbsetup|r."
			or "|cff4ade80Pluribus Erstkonfiguration gespeichert!|r Viel Spaß — Hilfe jederzeit über |cff38bdf8/plbcmds|r oder |cff38bdf8/plbsetup|r."
		_G.PluribusUIFramework:ShowNotification(msg, 3.2)
	end
end

function PluribusOnboardingWizard:ScheduleAutoOpen()
	if self.autoScheduled or self:HasCompletedOnboarding() then
		return false
	end
	self.autoScheduled = true

	local function TryLaunch()
		if self:HasCompletedOnboarding() then return end
		if InCombatLockdown and InCombatLockdown() then
			local waitF = CreateFrame("Frame")
			waitF:RegisterEvent("PLAYER_REGEN_ENABLED")
			waitF:SetScript("OnEvent", function(selfF)
				selfF:UnregisterAllEvents()
				if PluribusOnboardingWizard:ShouldAutoOpen() then
					PluribusOnboardingWizard:Open(1)
				end
			end)
			return
		end
		self:Open(1)
	end

	if C_Timer and C_Timer.After then
		C_Timer.After(1.5, TryLaunch)
	else
		local delayF = CreateFrame("Frame")
		local elapsed = 0
		delayF:SetScript("OnUpdate", function(selfF, dt)
			elapsed = elapsed + (dt or 0)
			if elapsed >= 1.5 then
				selfF:SetScript("OnUpdate", nil)
				TryLaunch()
			end
		end)
	end
	return true
end
