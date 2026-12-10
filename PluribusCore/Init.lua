-- PluribusCore Initialization
-- Central bootstrap, addon registry, command routing, and minimap launcher for WoW Forever

local function InitializePluribusCore()
	if _G.PluribusCore and _G.PluribusCore.initialized then
		return
	end

	_G.PluribusUtils = PluribusUtils
	if PluribusUtils and PluribusUtils.Error and not PluribusUtils._plbErrHooked then
		PluribusUtils._plbErrHooked = true
		local origErr = PluribusUtils.Error
		PluribusUtils.Error = function(selfU, msg, source, ...)
			if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Record then
				local src = source and ("[" .. tostring(source) .. "] ") or ""
				_G.PluribusErrorLogger:Record("PLURIBUS_ERROR", src .. tostring(msg or ""), nil, true)
			end
			return origErr(selfU, msg, source, ...)
		end
	end

	if PluribusStorageManager and PluribusStorageManager.Initialize then
		pcall(function() PluribusStorageManager:Initialize(PluribusCoreDB) end)
		_G.PluribusStorageManager = PluribusStorageManager
		_G.PluribusCoreDB = PluribusCoreDB
		if _G.PluribusErrorLogger and _G.PluribusErrorLogger.SyncPendingToSavedVars then
			pcall(function() _G.PluribusErrorLogger:SyncPendingToSavedVars() end)
		end
	end

	if PluribusDataManager then _G.PluribusDataManager = PluribusDataManager end
	if PluribusMessaging then _G.PluribusMessaging = PluribusMessaging end
	if PluribusEventRouter then _G.PluribusEventRouter = PluribusEventRouter end
	if PluribusCommandRegistry then _G.PluribusCommandRegistry = PluribusCommandRegistry end
	if PluribusUIFramework then _G.PluribusUIFramework = PluribusUIFramework end
	if PluribusMainFrame then _G.PluribusMainFrame = PluribusMainFrame end
	if PluribusSettingsPanel then _G.PluribusSettingsPanel = PluribusSettingsPanel end
	if PluribusAddonManager then _G.PluribusAddonManager = PluribusAddonManager end
	if PluribusOfficerDashboard then _G.PluribusOfficerDashboard = PluribusOfficerDashboard end

	_G.PluribusCore = {
		name = PLURIBUS_CORE_NAME or "PluribusCore",
		version = PLURIBUS_SUITE_VERSION or "2.0.0",
		initialized = true,
		addons = {},
		services = {},
		OfficerDashboard = _G.PluribusOfficerDashboard,
		Hive = _G.PluribusHive,
	}

	local timerQueue = {}
	local timerFrame = nil
	local function EnsureTimerFrame()
		if not timerFrame and CreateFrame then
			timerFrame = CreateFrame("Frame")
		end
		return timerFrame
	end

	local function OnTimerUpdate(frame, elapsed)
		local dt = tonumber(elapsed) or 0
		local i = 1
		while i <= #timerQueue do
			local task = timerQueue[i]
			task.remaining = task.remaining - dt
			if task.remaining <= 0 then
				table.remove(timerQueue, i)
				pcall(task.fn)
			else
				i = i + 1
			end
		end
		if #timerQueue == 0 and frame and frame.SetScript then
			frame:SetScript("OnUpdate", nil)
		end
	end

	function _G.PluribusCore:After(delay, fn)
		if type(fn) ~= "function" then return false end
		local d = math.max(0, tonumber(delay) or 0)
		if C_Timer and C_Timer.After then
			C_Timer.After(d, fn)
			return true
		end
		local tf = EnsureTimerFrame()
		if tf and tf.SetScript then
			timerQueue[#timerQueue + 1] = { remaining = d, fn = fn }
			tf:SetScript("OnUpdate", OnTimerUpdate)
			return true
		end
		pcall(fn)
		return true
	end

	function _G.PluribusCore:SetService(name, impl, opts)
		if type(name) ~= "string" or name == "" then return false end
		local existing = _G[name]
		if existing ~= nil and existing ~= impl and not (opts and opts.allowOverwrite) then
			if _G.PluribusUtils and _G.PluribusUtils.Warn then
				_G.PluribusUtils:Warn("Service alias '" .. name .. "' overwrote an existing global", "Core")
			end
		end
		self.services[name] = impl
		_G[name] = impl
		if _G.PluribusCompatibilityMatrix and _G.PluribusCompatibilityMatrix.RegisterNamespace then
			_G.PluribusCompatibilityMatrix:RegisterNamespace(name)
		end
		return true
	end

	function _G.PluribusCore:GetService(name)
		if type(name) ~= "string" then return nil end
		return self.services[name] or _G[name]
	end

	function _G.PluribusCore:GetServices()
		return self.services
	end

	function _G.PluribusCore:RegisterAddon(name, versionOrConfig, maybeConfig)
		if not name then return false end
		local config
		if type(versionOrConfig) == "table" then
			config = versionOrConfig
		else
			config = type(maybeConfig) == "table" and maybeConfig or {}
			if type(versionOrConfig) == "string" and not config.version then
				config.version = versionOrConfig
			end
		end
		self.addons[name] = config
		if _G.PluribusCompatibilityMatrix and _G.PluribusCompatibilityMatrix.RegisterNamespace then
			_G.PluribusCompatibilityMatrix:RegisterNamespace(name)
		end
		if _G.PluribusAddonManager and _G.PluribusAddonManager.RegisterAddon then
			_G.PluribusAddonManager:RegisterAddon(name, config.version or "1.0.0", config)
		end
		return true
	end

	function _G.PluribusCore:RegisterModule(addonName, initFn, meta)
		if type(addonName) ~= "string" or addonName == "" then return false end
		if type(initFn) == "function" then
			pcall(initFn)
		end
		if type(meta) == "table" then
			self:RegisterAddon(addonName, meta)
		end
		return true
	end

	function _G.PluribusCore:RegisterCommand(cmd, descOrFn, fnOrAliases)
		if _G.PluribusCommandRegistry and _G.PluribusCommandRegistry.RegisterCommand then
			return _G.PluribusCommandRegistry:RegisterCommand(cmd, descOrFn, fnOrAliases)
		end
		return false
	end

	function _G.PluribusCore:RegisterSlashCommand(cmd, callback, aliasOrSub)
		if not cmd or type(callback) ~= "function" then
			return false
		end
		if not (_G.PluribusCommandRegistry and _G.PluribusCommandRegistry.RegisterCommand) then
			return false
		end

		local cleanCmd = string.lower((tostring(cmd):gsub("^/", "")):match("^%s*(.-)%s*$") or "")
		if cleanCmd == "" then return false end

		local wrappedCallback = function(argsOrMsg, rawMsg)
			local text = ""
			if type(argsOrMsg) == "string" then
				text = argsOrMsg
			elseif type(rawMsg) == "string" then
				text = rawMsg
			elseif type(argsOrMsg) == "table" then
				text = table.concat(argsOrMsg, " ")
			end
			return callback(text)
		end

		local aliases = {}
		if type(aliasOrSub) == "string" and aliasOrSub ~= "" then
			local cleanAlias = string.lower((aliasOrSub:gsub("^/", "")):match("^%s*(.-)%s*$") or "")
			if cleanAlias ~= "" and cleanAlias ~= cleanCmd then
				table.insert(aliases, cleanAlias)
			end
		elseif type(aliasOrSub) == "table" then
			aliases = aliasOrSub
		end

		_G.PluribusCommandRegistry:RegisterCommand(cleanCmd, wrappedCallback, aliases)
		_G.PluribusCommandRegistry:RegisterCommand("pluribus " .. cleanCmd, cleanCmd .. " subcommand", wrappedCallback)
		return true
	end

	function _G.PluribusCore:GetRegisteredAddons()
		return self.addons
	end

	if PluribusEventRouter and PluribusEventRouter.Initialize then
		pcall(function() PluribusEventRouter:Initialize() end)
	end

	if PluribusUIFramework and PluribusUIFramework.Initialize then
		pcall(function() PluribusUIFramework:Initialize() end)
	end

	if PluribusSettingsPanel and PluribusSettingsPanel.Initialize then
		pcall(function() PluribusSettingsPanel:Initialize() end)
	end

	if PluribusAddonManager and PluribusAddonManager.Initialize then
		pcall(function() PluribusAddonManager:Initialize() end)
	end

	if PluribusDataCollector and PluribusDataCollector.Initialize then
		pcall(function() PluribusDataCollector:Initialize() end)
	end

	-- Initialize the unified Guild Hive-Mind Engine
	if _G.PluribusHive and _G.PluribusHive.Initialize then
		pcall(function() _G.PluribusHive:Initialize() end)
	end

	-- Register PluribusCore & built-in Core utilities (modular Pluribus* sub-addons register themselves on load)
	local suiteVer = PLURIBUS_SUITE_VERSION or "2.2.0"
	local builtinModules = {
		{ "PluribusCore",         "Core",        "Central Hive-Mind Hub, UI framework, storage, P2P comms, @Mentions & Error Logger" },
		{ "OfficerDashboard",     "Guild",       "Officer DKP/EPGP ledger, forensic transaction history, loot audits & CSV export (/plbofficer)" },
	}
	for _, mod in ipairs(builtinModules) do
		_G.PluribusCore:RegisterAddon(mod[1], {
			version = suiteVer,
			author = "Pluribus",
			category = mod[2],
			description = mod[3],
			enabled = true,
		})
	end
	if _G.PluribusDB then
		_G.PluribusCore:RegisterAddon("PluribusDB", {
			version = suiteVer,
			author = "Pluribus",
			category = "Database",
			description = "Standalone Warcraft Forever (1.60.1) multi-source offline item, quest, NPC, object, spell, guide, GearSim & DBM catalog",
			enabled = true,
		})
	end

	local function NotifyModuleDisabled(addonName)
		local msg = "|cfffbbf24Modul '" .. tostring(addonName) .. "' ist deaktiviert.|r Aktiviere es in der WoW-AddOn-Liste (/reload)."
		if _G.PluribusUIFramework and _G.PluribusUIFramework.ShowNotification then
			_G.PluribusUIFramework:ShowNotification(msg, 3.5)
		elseif _G.PluribusUtils and _G.PluribusUtils.Warning then
			_G.PluribusUtils:Warning(msg, "Core")
		end
	end
	_G.PluribusCore.NotifyModuleDisabled = function(_, addonName) NotifyModuleDisabled(addonName) end

	-- Register primary suite & Hive slash commands
	if PluribusCommandRegistry and PluribusCommandRegistry.RegisterCommand then
		PluribusCommandRegistry:RegisterCommand("pluribus", function(args)
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "dashboard" or sub == "officer" then
				if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.Toggle then
					_G.PluribusOfficerDashboard:Toggle()
				end
			elseif sub == "addons" or sub == "modules" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("Modules")
				end
			elseif sub == "settings" or sub == "options" or sub == "config" or sub == "privacy" then
				if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
					_G.PluribusSettingsPanel:Open(sub == "privacy" and "HiveMind Sharing" or nil)
				end
			elseif sub == "alias" or sub == "aliases" or sub == "mention" or sub == "mentions" then
				if _G.PluribusHiveMentions and _G.PluribusHiveMentions.HandleSlashCommand then
					_G.PluribusHiveMentions:HandleSlashCommand(args)
				end
			elseif sub == "vote" or sub == "votes" or sub == "poll" or sub == "polls" or sub == "swarmvote" then
				if _G.PluribusHiveVotes and _G.PluribusHiveVotes.HandleSlashCommand then
					local subArgs = {}
					if args then
						for i = 2, #args do table.insert(subArgs, args[i]) end
					end
					_G.PluribusHiveVotes:HandleSlashCommand(subArgs)
				else
					NotifyModuleDisabled("PluribusGuild")
				end
			elseif sub == "bags" or sub == "bank" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("Bags & Bank")
				end
			elseif sub == "profs" or sub == "professions" or sub == "shop" or sub == "todo" or sub == "einkaufsliste" or sub == "shopping" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					if sub == "shop" or sub == "todo" or sub == "einkaufsliste" or sub == "shopping" then
						_G.PluribusMainFrame.profSubTab = "wishlist"
					end
					_G.PluribusMainFrame:OpenToTab("Professions")
				end
			elseif sub == "tax" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("Guild Tax")
				end
			elseif sub == "mail" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("Guild Mail")
				end
			elseif sub == "nav" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("Navigation")
				end
			elseif sub == "guides" or sub == "compute" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("Guides")
				end
			elseif sub == "gear" or sub == "gearadvisor" or sub == "advisor" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame:OpenToTab("GearAdvisor")
				end
			elseif sub == "cd" or sub == "cooldowns" then
				if _G.PluribusHiveUI and _G.PluribusHiveUI.ToggleCooldownOverlay then
					_G.PluribusHiveUI:ToggleCooldownOverlay()
				end
			elseif sub == "heal" or sub == "healer" or sub == "healbot" or sub == "hb" or sub == "decursive" or sub == "dcr" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					if sub == "decursive" or sub == "dcr" then
						_G.PluribusMainFrame.healSubTab = "decursive"
					end
					_G.PluribusMainFrame:OpenToTab("HealBot")
				end
			elseif sub == "atlasloot" or sub == "al" or sub == "aloot" or sub == "drops" or sub == "lootdb" then
				if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then
					_G.PluribusHiveAtlasLoot:Toggle()
				end
			elseif sub == "restocker" or sub == "restock" or sub == "rs" then
				if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then
					_G.PluribusHiveRestocker:Toggle("restocker")
				end
			elseif sub == "connoisseur" or sub == "conn" or sub == "food" or sub == "drink" then
				if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then
					_G.PluribusHiveRestocker:Toggle("connoisseur")
				end
			elseif sub == "dbm" or sub == "boss" or sub == "bossmods" then
				if _G.PluribusHiveDBM and _G.PluribusHiveDBM.Toggle then
					_G.PluribusHiveDBM:Toggle()
				end
			elseif sub == "grm" or sub == "rostermgr" or sub == "alts" then
				if _G.PluribusHiveGRM and _G.PluribusHiveGRM.Toggle then
					_G.PluribusHiveGRM:Toggle()
				end
			elseif sub == "forever" or sub == "spf" or sub == "skillup" or sub == "gearquest" or sub == "advguide" or sub == "gatherguide" then
				if _G.PluribusHiveForever and _G.PluribusHiveForever.Open then
					local map = { spf = "shortestpath", skillup = "skillup", gearquest = "gearquest", advguide = "adventure", gatherguide = "gathering" }
					_G.PluribusHiveForever:Open(map[sub] or "shortestpath")
				end
			elseif sub == "codex" or sub == "attune" or sub == "journal" or sub == "atlas" then
				if _G.PluribusCodex and _G.PluribusCodex.Open then
					local map = { attune = "attune", journal = "journal", atlas = "atlas" }
					_G.PluribusCodex:Open(map[sub] or "attune")
				end
			elseif sub == "raidcmd" or sub == "mrt" or sub == "raidnote" or sub == "exchange" or sub == "gtc" or sub == "clm" then
				if _G.PluribusRaidCommand and _G.PluribusRaidCommand.Open then
					local map = { mrt = "note", raidnote = "note", exchange = "exchange", gtc = "exchange", clm = "clm" }
					_G.PluribusRaidCommand:Open(map[sub] or "note")
				end
			elseif sub == "loottracker" or sub == "lt" then
				local gj = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
				if gj and gj.ToggleLootTracker then gj:ToggleLootTracker() end
			elseif sub == "finanzamt" or sub == "ledger" or sub == "cashflow" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame.taxSubTab = "cashflow"
					_G.PluribusMainFrame:OpenToTab("Guild Tax")
				end
			elseif sub == "errors" or sub == "errorlog" or sub == "bugs" or sub == "debuglog" then
				if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Toggle then
					_G.PluribusErrorLogger:Toggle()
				end
			elseif sub == "issue" or sub == "issues" or sub == "bug" or sub == "feature" or sub == "feedback" or sub == "github" then
				if _G.PluribusUIFramework and _G.PluribusUIFramework.OpenIssueReporter then
					local mode = (sub == "bug" and "bug") or (sub == "feature" and "feature") or "issues"
					_G.PluribusUIFramework:OpenIssueReporter("Pluribus Suite", mode)
				end
			elseif sub == "setup" or sub == "wizard" or sub == "tutorial" or sub == "onboarding" then
				if _G.PluribusOnboardingWizard and _G.PluribusOnboardingWizard.Open then
					_G.PluribusOnboardingWizard:Open(sub == "tutorial" and 5 or 1)
				end
			else
				if _G.PluribusMainFrame and _G.PluribusMainFrame.Toggle then
					_G.PluribusMainFrame:Toggle()
				end
			end
		end, { "plb", "plur", "suite" })

		PluribusCommandRegistry:RegisterCommand("hive", function(args)
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "bags" or sub == "bank" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("Bags & Bank") end
			elseif sub == "cd" or sub == "cooldowns" then
				if _G.PluribusHiveUI then _G.PluribusHiveUI:ToggleCooldownOverlay() end
			elseif sub == "sos" then
				if _G.PluribusHiveDistress then _G.PluribusHiveDistress:BroadcastSOS(true) end
			elseif sub == "sync" then
				if _G.PluribusHive then _G.PluribusHive:RequestFullGuildSync() end
				if _G.PluribusHiveNetworkDB then _G.PluribusHiveNetworkDB:CheckForNetworkUpdates() end
				if _G.PluribusUtils then _G.PluribusUtils:Info("Requested full Guild Hive sync + DB update check.", "Hive") end
			elseif sub == "profs" or sub == "professions" or sub == "shop" or sub == "todo" or sub == "einkaufsliste" or sub == "shopping" then
				if _G.PluribusMainFrame then
					if sub == "shop" or sub == "todo" or sub == "einkaufsliste" or sub == "shopping" then
						_G.PluribusMainFrame.profSubTab = "wishlist"
					end
					_G.PluribusMainFrame:OpenToTab("Professions")
				end
			elseif sub == "tax" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("Guild Tax") end
			elseif sub == "mail" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("Guild Mail") end
			elseif sub == "nav" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("Navigation") end
			elseif sub == "guides" or sub == "compute" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("Guides") end
			elseif sub == "gear" or sub == "gearadvisor" or sub == "advisor" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("GearAdvisor") end
			elseif sub == "market" or sub == "db" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("Market & DB") end
			elseif sub == "lfg" then
				if _G.PluribusMainFrame then _G.PluribusMainFrame:OpenToTab("Guild Hub") end
			elseif sub == "atlasloot" or sub == "al" or sub == "drops" then
				if _G.PluribusHiveAtlasLoot and _G.PluribusHiveAtlasLoot.Toggle then _G.PluribusHiveAtlasLoot:Toggle() end
			elseif sub == "restocker" or sub == "restock" or sub == "rs" then
				if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then _G.PluribusHiveRestocker:Toggle("restocker") end
			elseif sub == "connoisseur" or sub == "conn" then
				if _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then _G.PluribusHiveRestocker:Toggle("connoisseur") end
			elseif sub == "dbm" or sub == "boss" then
				if _G.PluribusHiveDBM and _G.PluribusHiveDBM.Toggle then _G.PluribusHiveDBM:Toggle() end
			elseif sub == "grm" or sub == "rostermgr" or sub == "alts" then
				if _G.PluribusHiveGRM and _G.PluribusHiveGRM.Toggle then _G.PluribusHiveGRM:Toggle() end
			elseif sub == "forever" or sub == "spf" or sub == "skillup" or sub == "gearquest" or sub == "advguide" or sub == "gatherguide" then
				if _G.PluribusHiveForever and _G.PluribusHiveForever.Toggle then _G.PluribusHiveForever:Toggle() end
			elseif sub == "errors" or sub == "errorlog" or sub == "bugs" then
				if _G.PluribusErrorLogger and _G.PluribusErrorLogger.Toggle then _G.PluribusErrorLogger:Toggle() end
			elseif sub == "settings" or sub == "options" or sub == "privacy" then
				if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
					_G.PluribusSettingsPanel:Open(sub == "privacy" and "HiveMind Sharing" or nil)
				end
			elseif sub == "alias" or sub == "aliases" or sub == "mention" or sub == "mentions" then
				if _G.PluribusHiveMentions and _G.PluribusHiveMentions.HandleSlashCommand then
					_G.PluribusHiveMentions:HandleSlashCommand(args)
				end
			elseif sub == "vote" or sub == "votes" or sub == "poll" or sub == "polls" or sub == "swarmvote" then
				if _G.PluribusHiveVotes and _G.PluribusHiveVotes.HandleSlashCommand then
					local subArgs = {}
					if args then
						for i = 2, #args do table.insert(subArgs, args[i]) end
					end
					_G.PluribusHiveVotes:HandleSlashCommand(subArgs)
				else
					NotifyModuleDisabled("PluribusGuild")
				end
			elseif sub == "cmds" or sub == "commands" or sub == "help" then
				local fn = PluribusCommandRegistry:GetCommand("plbcmds")
				if type(fn) == "function" then fn() end
			else
				if _G.PluribusMainFrame then _G.PluribusMainFrame:Toggle() end
			end
		end)

		PluribusCommandRegistry:RegisterCommand("restocker", function(args)
			if not _G.PluribusHiveRestocker then NotifyModuleDisabled("PluribusInventory") return end
			local first = (type(args) == "table" and args[1]) or (type(args) == "string" and args) or ""
			local low = tostring(first):lower()
			if low == "buy" or low == "vendor" then
				_G.PluribusHiveRestocker:RestockFromMerchant(true)
			elseif low == "bank" then
				_G.PluribusHiveRestocker:RestockFromBank(true)
			elseif low == "todo" then
				_G.PluribusHiveRestocker:SendMissingToTodo()
			elseif low == "presets" then
				_G.PluribusHiveRestocker:Open("presets")
			elseif low == "export" then
				local code = _G.PluribusHiveRestocker:ExportProfile()
				if _G.PluribusUtils then _G.PluribusUtils:Info("Restocker Export: " .. tostring(code), "Restocker") end
				if _G.PluribusHiveRestocker.OpenIOModal then _G.PluribusHiveRestocker:OpenIOModal(false) end
			elseif low == "import" then
				local raw = (type(args) == "table" and #args >= 2) and table.concat(args, " ", 2) or ""
				if raw ~= "" then
					local cnt = _G.PluribusHiveRestocker:ImportProfile(raw)
					if _G.PluribusUIFramework then
						_G.PluribusUIFramework:ShowNotification("|cff4ade80" .. tostring(cnt) .. " Restock-Regel(n) importiert!|r", 2.6)
					end
					_G.PluribusHiveRestocker:RefreshUI()
				elseif _G.PluribusHiveRestocker.OpenIOModal then
					_G.PluribusHiveRestocker:OpenIOModal(true)
				end
			elseif low == "io" then
				if _G.PluribusHiveRestocker.OpenIOModal then _G.PluribusHiveRestocker:OpenIOModal(false) end
			elseif low == "options" or low == "config" or low == "settings" then
				if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
					_G.PluribusSettingsPanel:Open("Connoisseur & Restocker")
				end
			else
				_G.PluribusHiveRestocker:Toggle("restocker")
			end
		end, { "rs", "restock" })

		PluribusCommandRegistry:RegisterCommand("connoisseur", function(args)
			if not _G.PluribusHiveConnoisseur then NotifyModuleDisabled("PluribusInventory") return end
			local first = (type(args) == "table" and args[1]) or (type(args) == "string" and args) or ""
			local low = tostring(first):lower()
			if low == "macros" or low == "update" then
				local n = _G.PluribusHiveConnoisseur:UpdateMacros(true)
				if _G.PluribusUIFramework then
					_G.PluribusUIFramework:ShowNotification("|cff4ade80" .. tostring(n) .. " Connoisseur-Makro(s) erstellt/aktualisiert.|r", 2.6)
				end
			elseif low == "bar" then
				local db = _G.PluribusHiveConnoisseur:GetDB()
				db.showQuickBar = not db.showQuickBar
				_G.PluribusHiveConnoisseur:RefreshQuickBar()
			elseif low == "options" or low == "config" or low == "settings" then
				if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
					_G.PluribusSettingsPanel:Open("Connoisseur & Restocker")
				end
			elseif _G.PluribusHiveRestocker and _G.PluribusHiveRestocker.Toggle then
				_G.PluribusHiveRestocker:Toggle("connoisseur")
			end
		end, { "conn", "food", "drink" })

		PluribusCommandRegistry:RegisterCommand("dbm", function(args)
			local dbm = _G.PluribusHiveDBM
			if not dbm then NotifyModuleDisabled("PluribusRaid") return end
			local a1 = (type(args) == "table" and args[1]) or (type(args) == "string" and args) or ""
			local sub = tostring(a1):lower()
			if sub == "pull" then
				dbm:StartPull(tonumber(type(args) == "table" and args[2]) or 10)
			elseif sub == "break" or sub == "pause" then
				dbm:StartBreak(tonumber(type(args) == "table" and args[2]) or 5)
			elseif sub == "timer" or sub == "pizza" then
				local sec = tonumber(type(args) == "table" and args[2]) or 60
				local lbl = (type(args) == "table" and #args >= 3) and table.concat(args, " ", 3) or "Pizza-Timer"
				dbm:StartCustomTimer(sec, lbl, false)
			elseif sub == "broadcast" or sub == "raidtimer" or sub == "rt" then
				local bType = tostring(type(args) == "table" and args[2] or ""):lower()
				if bType == "timer" or bType == "pizza" then
					local sec = tonumber(args[3]) or 60
					local lbl = (#args >= 4) and table.concat(args, " ", 4) or "Raid-Timer"
					dbm:StartCustomTimer(sec, lbl, true)
				else
					local sec = tonumber(type(args) == "table" and args[2]) or 60
					local lbl = (type(args) == "table" and #args >= 3) and table.concat(args, " ", 3) or "Raid-Timer"
					dbm:StartCustomTimer(sec, lbl, true)
				end
			elseif sub == "clear" or sub == "stop" then
				dbm.timers = {}
				if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("|cff94a3b8Alle DBM-Timer geleert.|r", 2.0) end
			elseif sub == "range" or sub == "radar" then
				dbm:ToggleRangeCheck(tonumber(type(args) == "table" and args[2]) or 10)
			elseif sub == "info" or sub == "infoframe" then
				dbm:ToggleInfoFrame()
			elseif sub == "test" then
				dbm:RunTestMode()
			elseif sub == "unlock" or sub == "move" then
				dbm:SetAnchorsUnlocked(true)
			elseif sub == "lock" then
				dbm:SetAnchorsUnlocked(false)
			elseif sub == "options" or sub == "config" or sub == "settings" then
				if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
					_G.PluribusSettingsPanel:Open("Deadly Boss Mods (DBM)")
				end
			else
				dbm:Toggle()
			end
		end, { "bossmods", "bigwigs", "bw" })

		PluribusCommandRegistry:RegisterCommand("range", function(args)
			if not _G.PluribusHiveDBM then return end
			local y = tonumber((type(args) == "table" and args[1]) or args)
			_G.PluribusHiveDBM:ToggleRangeCheck(y)
		end, { "radar", "abstand" })

		PluribusCommandRegistry:RegisterCommand("break", function(args)
			if not _G.PluribusHiveDBM then return end
			local m = tonumber((type(args) == "table" and args[1]) or args) or 5
			_G.PluribusHiveDBM:StartBreak(m)
		end, { "pause", "raidbreak" })

		PluribusCommandRegistry:RegisterCommand("grm", function(args)
			local grm = _G.PluribusHiveGRM
			if not grm then NotifyModuleDisabled("PluribusGuild") return end
			local a1 = (type(args) == "table" and args[1]) or (type(args) == "string" and args) or ""
			local sub = tostring(a1):lower()
			if sub == "alts" or sub == "twinks" or sub == "main" then
				grm:Open("alts")
			elseif sub == "log" or sub == "history" or sub == "verlauf" then
				grm:Open("log")
			elseif sub == "inactive" or sub == "inaktiv" or sub == "ban" or sub == "banlist" then
				grm:Open("inactive")
			elseif sub == "calendar" or sub == "kalender" or sub == "birthday" then
				grm:Open("calendar")
			elseif sub == "export" or sub == "backup" then
				grm:Open("export")
			elseif sub == "scan" then
				grm:ScanRoster(true)
			elseif sub == "sync" then
				local n = grm:SyncFullGuildData()
				if _G.PluribusUtils then _G.PluribusUtils:Info("GRM Guild Sync gesendet (" .. n .. " Datensätze).", "GRM") end
			elseif sub == "options" or sub == "settings" or sub == "config" then
				if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
					_G.PluribusSettingsPanel:Open("Guild Roster Manager (GRM)")
				end
			else
				grm:Toggle()
			end
		end, { "guildrostermanager", "rostermgr", "alts" })

		PluribusCommandRegistry:RegisterCommand("vote", function(args)
			local hv = _G.PluribusHiveVotes
			if not hv then NotifyModuleDisabled("PluribusGuild") return end
			hv:HandleSlashCommand(type(args) == "table" and args or { args })
		end, { "votes", "hivevote", "swarmvote", "poll", "polls" })

		PluribusCommandRegistry:RegisterCommand("atlasloot", function(args)
			if not _G.PluribusHiveAtlasLoot then NotifyModuleDisabled("PluribusLoot") return end
			local first = (type(args) == "table" and args[1]) or (type(args) == "string" and args) or ""
			local low = tostring(first):lower()
			if low == "wishlist" or low == "wunschliste" or low == "fav" or low == "favs" then
				_G.PluribusHiveAtlasLoot:Open("wishlist")
			elseif low == "dungeons" or low == "raids" or low == "pvp" or low == "factions" or low == "crafting" or low == "collections" or low == "worldbosses" then
				_G.PluribusHiveAtlasLoot:Open(low)
			elseif low == "options" or low == "settings" or low == "config" then
				if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
					_G.PluribusSettingsPanel:Open("AtlasLoot & Drops")
				end
			elseif first ~= "" then
				_G.PluribusHiveAtlasLoot.searchQuery = (type(args) == "table") and table.concat(args, " ") or tostring(first)
				_G.PluribusHiveAtlasLoot:Open()
				if _G.PluribusHiveAtlasLoot.frame and _G.PluribusHiveAtlasLoot.frame.searchBox then
					_G.PluribusHiveAtlasLoot.frame.searchBox:SetText(_G.PluribusHiveAtlasLoot.searchQuery)
				end
				_G.PluribusHiveAtlasLoot:RefreshUI()
			else
				_G.PluribusHiveAtlasLoot:Toggle()
			end
		end, { "al", "aloot", "lootdb", "drops" })

		PluribusCommandRegistry:RegisterCommand("sos", function()
			if _G.PluribusHiveDistress then
				local ok = _G.PluribusHiveDistress:BroadcastSOS(true)
				if not ok and _G.PluribusUtils then
					_G.PluribusUtils:Warning("SOS is only active in the open world (disabled inside instances & raids).", "Hive")
				end
			end
		end)

		PluribusCommandRegistry:RegisterCommand("bags", function()
			if _G.PluribusHiveUI and _G.PluribusHiveUI.ToggleInventoryViewer then
				_G.PluribusHiveUI:ToggleInventoryViewer()
			end
		end, { "hivebags", "altbags" })

		PluribusCommandRegistry:RegisterCommand("tax", function()
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame.taxSubTab = "bescheid"
				_G.PluribusMainFrame:OpenToTab("Guild Tax")
			end
		end, { "guildtax", "bescheid" })

		PluribusCommandRegistry:RegisterCommand("mail", function()
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("Guild Mail")
			end
		end, { "guildmail" })

		PluribusCommandRegistry:RegisterCommand("guides", function()
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("Guides")
			end
		end, { "hiveguides", "farmguide" })

		PluribusCommandRegistry:RegisterCommand("todo", function(args)
			local first = (type(args) == "table" and args[1]) or (type(args) == "string" and args) or ""
			first = tostring(first):lower()
			if first == "popout" or first == "pop" or first == "float" then
				if _G.PluribusHiveProfessions and _G.PluribusHiveProfessions.ToggleTodoPopout then
					_G.PluribusHiveProfessions:ToggleTodoPopout()
				end
				return
			end
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame.profSubTab = "wishlist"
				_G.PluribusMainFrame:OpenToTab("Professions")
			end
		end, { "einkaufsliste", "shopping", "wishlist" })

		PluribusCommandRegistry:RegisterCommand("todopop", function()
			if _G.PluribusHiveProfessions and _G.PluribusHiveProfessions.ToggleTodoPopout then
				_G.PluribusHiveProfessions:ToggleTodoPopout()
			end
		end, { "todopopout" })

		PluribusCommandRegistry:RegisterCommand("mitglieder", function()
			if _G.PluribusHive and _G.PluribusHive.RequestVersionCheck then
				_G.PluribusHive:RequestVersionCheck()
			end
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("Roster")
			end
		end, { "plbroster", "addoncheck" })

		PluribusCommandRegistry:RegisterCommand("gearadvisor", function()
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("GearAdvisor")
			end
		end, { "plbgear", "advisor" })

		PluribusCommandRegistry:RegisterCommand("xpbar", function()
			local ga = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
			if ga and ga.ToggleXPBar then
				ga:ToggleXPBar()
			end
		end, { "lootbar" })

		PluribusCommandRegistry:RegisterCommand("plbofficer", function()
			if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.Toggle then
				_G.PluribusOfficerDashboard:Toggle()
			end
		end, { "plbdash", "offizier" })

		PluribusCommandRegistry:RegisterCommand("audit", function(args)
			if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.OpenTransactionHistory then
				local filter = type(args) == "string" and args or ""
				_G.PluribusOfficerDashboard:OpenTransactionHistory(filter, "ALL")
			end
		end, { "txlog", "officerlog" })

		PluribusCommandRegistry:RegisterCommand("markerbar", function()
			if _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.ToggleMarkerBar then
				_G.PluribusHiveRaidTools:ToggleMarkerBar()
			end
		end, { "raidbar", "markbar" })

		PluribusCommandRegistry:RegisterCommand("pull", function(args)
			if _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.StartPullTimer then
				local raw = type(args) == "table" and args[1] or args
				local sec = tonumber(raw)
				if raw and tostring(raw):lower() == "cancel" then
					_G.PluribusHiveRaidTools:StartPullTimer(0)
				else
					_G.PluribusHiveRaidTools:StartPullTimer(sec)
				end
			end
		end, { "pulltimer" })

		PluribusCommandRegistry:RegisterCommand("readycheck", function()
			if _G.PluribusHiveRaidTools and _G.PluribusHiveRaidTools.OpenReadyCheckWindow then
				_G.PluribusHiveRaidTools:OpenReadyCheckWindow(true)
			end
		end, { "rc", "bcheck" })

		PluribusCommandRegistry:RegisterCommand("cdconfig", function()
			if _G.PluribusSettingsPanel and _G.PluribusSettingsPanel.Open then
				_G.PluribusSettingsPanel:Open("Raid, DBM & Cooldowns")
			end
		end, { "cdmenu", "raidcds" })

		-- Built-in HealBot + Decursive commands (always available inside PluribusCore!)
		PluribusCommandRegistry:RegisterCommand("healbot", function(args)
			local sub = args and args[1] and string.lower(args[1]) or ""
			local eng = _G.PluribusHealDecursive
			if sub == "frames" or sub == "grid" or sub == "toggle" then
				if eng then eng:ToggleGrid() end
			elseif sub == "always" or sub == "show" or sub == "on" or sub == "solo" then
				if eng then eng:SetDisplayMode("always") end
			elseif sub == "group" or sub == "raid" or sub == "party" or sub == "auto" then
				if eng then eng:SetDisplayMode("group") end
			elseif sub == "hide" or sub == "off" then
				if eng then eng:SetDisplayMode("off") end
			elseif sub == "muf" or sub == "decursive" then
				if eng then eng:ToggleCompactMUF() end
			elseif sub == "test" then
				if eng then
					local arg2 = args and args[2] and string.lower(args[2]) or ""
					if arg2 == "off" or arg2 == "0" then
						eng:SetTestBars(0)
					else
						local cnt = tonumber(arg2) or (eng.testBarCount > 0 and 0 or 20)
						eng:SetTestBars(cnt)
					end
				end
			elseif sub == "tank" or sub == "pt" then
				if eng then
					local nm, added = eng:TogglePrivateTank(args and args[2] or nil)
					if nm and _G.PluribusUtils then
						_G.PluribusUtils:Info(added and ("Private Tank hinzugefügt: " .. nm) or ("Private Tank entfernt: " .. nm), "HealBot")
					end
				end
			elseif sub == "skin" then
				if eng and args and args[2] then
					local map = { standard = "Standard", raid40 = "Raid40", raid = "Raid40", party = "Party", square = "Square", muf = "MUF" }
					local sk = map[string.lower(args[2])]
					if sk then eng:ApplySkin(sk) end
				end
			elseif sub == "lock" or sub == "unlock" then
				if eng then
					eng.config.locked = (sub == "lock")
					eng:SaveConfig()
					if _G.PluribusUtils then _G.PluribusUtils:Info("HealBot-Grid " .. (eng.config.locked and "gesperrt." or "entsperrt."), "HealBot") end
				end
			elseif sub == "reset" then
				if eng then
					eng:ResetClassDefaults()
					if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("HealBot Klassen-Standardzauber wiederhergestellt.", 2.0) end
				end
			elseif sub == "stats" then
				if eng then
					local arg2 = args and args[2] and string.lower(args[2]) or ""
					if arg2 == "reset" or arg2 == "clear" then
						eng.sessionStats = { casts = 0, cleanses = 0, startedAt = time() }
						if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("HealBot Sitzungs-Statistik zurückgesetzt.", 2.0) end
					else
						local mins = math.max(1, math.floor((time() - ((eng.sessionStats and eng.sessionStats.startedAt) or time())) / 60))
						local casts = (eng.sessionStats and eng.sessionStats.casts) or 0
						local cleanses = (eng.sessionStats and eng.sessionStats.cleanses) or 0
						if _G.PluribusUtils then
							_G.PluribusUtils:Info(string.format("Heilzauber: %d (%.1f/Min) · Cleanse: %d · Sitzung: %d Min (/hb stats reset)", casts, casts / mins, cleanses, mins), "HealBot")
						end
					end
				end
			elseif _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame:OpenToTab("HealBot")
			end
		end, { "hb", "healer", "heal" })

		PluribusCommandRegistry:RegisterCommand("decursive", function(args)
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "config" or sub == "cfg" then
				if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
					_G.PluribusMainFrame.healSubTab = "decursive"
					_G.PluribusMainFrame:OpenToTab("HealBot")
				end
			elseif _G.PluribusHealDecursive then
				_G.PluribusHealDecursive:ToggleCompactMUF()
			elseif _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				_G.PluribusMainFrame.healSubTab = "decursive"
				_G.PluribusMainFrame:OpenToTab("HealBot")
			end
		end, { "dcr", "decurse" })

		-- Built-in Forever Suite commands (Shortest Path, SkillUp, Adventure Guide, GearQuest, Gathering Guide)
		PluribusCommandRegistry:RegisterCommand("forever", function(args)
			local fe = _G.PluribusHiveForever
			if not fe then NotifyModuleDisabled("PluribusNavigation") return end
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "path" or sub == "spf" or sub == "shortest" then
				fe:Open("shortestpath")
			elseif sub == "skill" or sub == "skillup" or sub == "prof" then
				fe:Open("skillup")
			elseif sub == "adv" or sub == "adventure" or sub == "guide" then
				fe:Open("adventure")
			elseif sub == "gear" or sub == "gearquest" or sub == "gq" then
				fe:Open("gearquest")
			elseif sub == "gather" or sub == "gathering" or sub == "farm" then
				fe:Open("gathering")
			elseif sub == "tracker" then
				fe.config.showTracker = not fe.config.showTracker
				fe:SaveConfig()
				fe:UpdateTracker()
			elseif sub == "clear" then
				fe:ClearJourney()
			elseif sub == "calm" then
				fe:ToggleCalmMapMode()
			else
				fe:Toggle()
			end
		end, { "forevercore" })

		PluribusCommandRegistry:RegisterCommand("spf", function()
			if _G.PluribusHiveForever then _G.PluribusHiveForever:Toggle("shortestpath") end
		end, { "shortestpath", "shortestpathforever" })

		PluribusCommandRegistry:RegisterCommand("skillup", function()
			if _G.PluribusHiveForever then _G.PluribusHiveForever:Toggle("skillup") end
		end, { "skillupforever" })

		PluribusCommandRegistry:RegisterCommand("advguide", function()
			if _G.PluribusHiveForever then _G.PluribusHiveForever:Toggle("adventure") end
		end, { "adventureguide", "adventureguideforever" })

		PluribusCommandRegistry:RegisterCommand("gearquest", function()
			if _G.PluribusHiveForever then _G.PluribusHiveForever:Toggle("gearquest") end
		end, { "gq", "gearquestforever" })

		PluribusCommandRegistry:RegisterCommand("gatherguide", function()
			if _G.PluribusHiveForever then _G.PluribusHiveForever:Toggle("gathering") end
		end, { "gatheringguide", "gatheringguideforever", "gatherpathforever" })

		-- Pluribus Codex (Attune, Dungeon Journal, Instance Atlas)
		PluribusCommandRegistry:RegisterCommand("codex", function(args)
			local cx = _G.PluribusCodex
			if not cx then NotifyModuleDisabled("PluribusLoot") return end
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "journal" or sub == "boss" or sub == "dj" then
				cx:Open("journal")
			elseif sub == "atlas" or sub == "map" then
				cx:Open("atlas")
			elseif sub == "guild" or sub == "matrix" then
				cx:Open("guild")
			elseif sub == "attune" then
				cx:Open("attune")
			else
				cx:Toggle()
			end
		end, { "attune", "journal", "dungeonjournal", "atlas", "instanceatlas" })

		-- Pluribus Raid Command (MRT Note & Buff Inspector, Guild Trade Center, CoreLootManager / CLM)
		PluribusCommandRegistry:RegisterCommand("raidcmd", function(args)
			local rc = _G.PluribusRaidCommand
			if not rc then NotifyModuleDisabled("PluribusRaid") return end
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "note" or sub == "mrt" then
				rc:Open("note")
			elseif sub == "overlay" then
				rc.config.showNoteOverlay = not rc.config.showNoteOverlay
				rc:SaveConfig(); rc:RefreshNoteOverlay()
			elseif sub == "inspect" or sub == "buffs" then
				rc:Open("inspect")
			elseif sub == "exchange" or sub == "trade" or sub == "gtc" then
				rc:Open("exchange")
			elseif sub == "clm" or sub == "dkp" or sub == "standby" then
				rc:Open("clm")
			else
				rc:Toggle()
			end
		end, { "mrt", "ert", "raidnote", "exchange", "gtc", "clm", "coreloot" })

		-- Sharpie's Gear Judge Floating Loot Tracker
		PluribusCommandRegistry:RegisterCommand("loottracker", function()
			local gj = _G.PluribusGearAdvisor or _G.PluribusHiveGearJudge
			if gj and gj.ToggleLootTracker then gj:ToggleLootTracker() end
		end, { "lt", "lootfeed" })

		-- Finanzamt Steuerbescheid, Gilden-Kasse, Einnahmen & Buchungsjournal
		PluribusCommandRegistry:RegisterCommand("finanzamt", function(args)
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "reset" and _G.PluribusHiveTax and _G.PluribusHiveTax.ResetCashflowSession then
				_G.PluribusHiveTax:ResetCashflowSession()
				if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("Finanzamt Session zurückgesetzt.", 2.0) end
				return
			end
			if _G.PluribusMainFrame and _G.PluribusMainFrame.OpenToTab then
				if sub == "bilanz" or sub == "cashflow" then
					_G.PluribusMainFrame.taxSubTab = "cashflow"
				elseif sub == "kasse" or sub == "ledger" or sub == "gilde" then
					_G.PluribusMainFrame.taxSubTab = "ledger"
				elseif sub == "journal" or sub == "history" or sub == "verlauf" then
					_G.PluribusMainFrame.taxSubTab = "history"
				else
					_G.PluribusMainFrame.taxSubTab = "bescheid"
				end
				_G.PluribusMainFrame:OpenToTab("Guild Tax")
			end
		end, { "ledger", "cashflow", "treasury", "steuer" })

		-- idTip Entity Inspector quick toggle
		PluribusCommandRegistry:RegisterCommand("idtip", function()
			if _G.PluribusHive and _G.PluribusHive.GetConfig and _G.PluribusHive.SetConfig then
				local cur = _G.PluribusHive:GetConfig().showIdTip ~= false
				_G.PluribusHive:SetConfig("showIdTip", not cur)
				if _G.PluribusUIFramework then
					_G.PluribusUIFramework:ShowNotification("idTip Tooltip-IDs: " .. (not cur and "|cff4ade80AN|r" or "|cfff87171AUS|r"), 2.2)
				end
			end
		end)

		-- Built-in Navigation Compass & /way command (migrated into PluribusCore/Hive/HiveNavigation.lua)
		local function ParseCoord(v)
			if not v then return nil end
			local s = tostring(v):gsub(",", "."):gsub("[^%d%.]", "")
			return tonumber(s)
		end

		PluribusCommandRegistry:RegisterCommand("nav", function(args)
			local nav = _G.PluribusNavigationUI
			if not nav then NotifyModuleDisabled("PluribusNavigation") return end
			local sub = args and args[1] and tostring(args[1]):lower() or ""
			if not args or #args == 0 then
				nav:Toggle()
			elseif sub == "compass" or sub == "hud" then
				nav:ToggleCompassHUD()
			elseif sub == "clear" then
				nav:ClearWaypoint()
			elseif sub == "skip" then
				if _G.PluribusHiveDynamicRoute and _G.PluribusHiveDynamicRoute.SkipActiveStop then
					_G.PluribusHiveDynamicRoute:SkipActiveStop()
				end
			elseif sub == "here" then
				local zone = (GetRealZoneText and GetRealZoneText()) or "Azeroth"
				local px, py, mid = 50, 50, 0
				if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
					local ux, uy, m = _G.PluribusUtils:GetUnitMapPosition("player")
					px, py, mid = (ux or 0.5) * 100, (uy or 0.5) * 100, m or 0
				end
				local label = (#args >= 2) and table.concat(args, " ", 2) or nil
				nav:AddPin(label, zone, px, py, mid)
			elseif sub == "pin" then
				local x = ParseCoord(args[2])
				local y = ParseCoord(args[3])
				local zone = (GetRealZoneText and GetRealZoneText()) or "Azeroth"
				if x and y then
					local label = (#args >= 4) and table.concat(args, " ", 4) or "Custom Pin"
					local pin = nav:AddPin(label, zone, x, y)
					if pin then nav:SetWaypoint(pin.name, pin.zone, pin.x, pin.y) end
				else
					local px, py, mid = 50, 50, 0
					if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
						local ux, uy, m = _G.PluribusUtils:GetUnitMapPosition("player")
						px, py, mid = (ux or 0.5) * 100, (uy or 0.5) * 100, m or 0
					end
					local label = (#args >= 2) and table.concat(args, " ", 2) or nil
					nav:AddPin(label, zone, px, py, mid)
				end
			elseif sub == "route" then
				local rsub = args[2] and tostring(args[2]):lower() or ""
				if _G.PluribusHiveDynamicRoute then
					if rsub == "quests" or rsub == "quest" then
						_G.PluribusHiveDynamicRoute:EnableSources(true, nil, true)
					elseif rsub == "todos" or rsub == "todo" then
						_G.PluribusHiveDynamicRoute:EnableSources(nil, true, true)
					elseif rsub == "all" or rsub == "both" then
						_G.PluribusHiveDynamicRoute:EnableSources(true, true, true)
					elseif rsub == "restore" then
						_G.PluribusHiveDynamicRoute:RestoreAllSkipped()
					end
				end
				nav.selectedCat = "Route"
				nav:Toggle()
			elseif ParseCoord(args[1]) and ParseCoord(args[2]) then
				local x, y = ParseCoord(args[1]), ParseCoord(args[2])
				local label = table.concat(args, " ", 3)
				local zone = (GetRealZoneText and GetRealZoneText()) or "Azeroth"
				nav:SetWaypoint(label ~= "" and label or "Custom Pin", zone, x, y)
			else
				nav:Toggle()
			end
		end, { "navigate", "navigation", "way", "compass" })

		-- Quick /pin command (current location or explicit coordinates)
		PluribusCommandRegistry:RegisterCommand("pin", function(args)
			local nav = _G.PluribusNavigationUI
			if not nav then NotifyModuleDisabled("PluribusNavigation") return end
			local zone = (GetRealZoneText and GetRealZoneText()) or "Azeroth"
			local x = args and ParseCoord(args[1]) or nil
			local y = args and ParseCoord(args[2]) or nil
			if x and y then
				local label = (#args >= 3) and table.concat(args, " ", 3) or "Custom Pin"
				local pin = nav:AddPin(label, zone, x, y)
				if pin then nav:SetWaypoint(pin.name, pin.zone, pin.x, pin.y) end
			else
				local px, py, mid = 50, 50, 0
				if _G.PluribusUtils and _G.PluribusUtils.GetUnitMapPosition then
					local ux, uy, m = _G.PluribusUtils:GetUnitMapPosition("player")
					px, py, mid = (ux or 0.5) * 100, (uy or 0.5) * 100, m or 0
				end
				local label = (args and #args >= 1) and table.concat(args, " ", 1) or nil
				nav:AddPin(label, zone, px, py, mid)
			end
		end, { "addpin", "pinhere" })

		-- WoW-Pro Guide Import / Export / Reset command
		PluribusCommandRegistry:RegisterCommand("wowpro", function(args)
			local hc = _G.PluribusHiveCompute
			if not hc then return end
			local sub = args and args[1] and tostring(args[1]):lower() or "export"
			if sub == "import" then
				hc:OpenWoWProModal(false)
			elseif sub == "reset" or sub == "default" then
				hc.customWoWProSteps = nil
				hc:RefreshUI()
				if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("Standard 1-60 WoW-Pro Guide wiederhergestellt.", 2.2) end
			else
				hc:OpenWoWProModal(true)
			end
		end, { "wpguide" })

		-- DataDump Export / Sync / Stats / Reset command
		PluribusCommandRegistry:RegisterCommand("datadump", function(args)
			local dd = _G.PluribusHiveDataDump
			if not dd then return end
			local sub = args and args[1] and tostring(args[1]):lower() or "stats"
			if sub == "export" or sub == "json" then
				dd:OpenExportModal()
			elseif sub == "sync" then
				dd:RequestPeerSync()
				if _G.PluribusHiveCompute and _G.PluribusHiveCompute.RefreshUI then _G.PluribusHiveCompute:RefreshUI() end
			elseif sub == "reset" or sub == "clear" then
				if _G.PluribusCoreDB then _G.PluribusCoreDB.DataDump = nil end
				dd:GetDumpDB()
				if _G.PluribusHiveCompute and _G.PluribusHiveCompute.RefreshUI then _G.PluribusHiveCompute:RefreshUI() end
				if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("DataDump zurückgesetzt.", 2.2) end
			elseif sub == "toggle" then
				local db = dd:GetDumpDB()
				db.autoCollect = not db.autoCollect
				if _G.PluribusUIFramework then
					_G.PluribusUIFramework:ShowNotification("DataDump Mitschreiben: " .. (db.autoCollect and "|cff4ade80AN|r" or "|cfff87171AUS|r"), 2.2)
				end
			else
				local st = dd:GetStats()
				if _G.PluribusUtils then
					_G.PluribusUtils:Info(string.format(
						"Items: %d · NPCs: %d · Quests: %d · Drops: %d · Rezepte: %d · Objekte: %d · Spells: %d · Peers: %d (/datadump export|sync|reset)",
						st.items, st.npcs, st.quests, st.drops, st.vendorRecipes, st.objects, st.spells, st.contributors), "DataDump")
				end
			end
		end, { "dump", "dd" })

		-- Visual Shortcuts & Commands Cheat Sheet (/plbcmds, /shortcuts, /cheatsheet)
		PluribusCommandRegistry:RegisterCommand("plbcmds", function(args)
			local sub = args and args[1] and tostring(args[1]):lower() or ""
			if sub ~= "chat" and _G.PluribusUIFramework and _G.PluribusUIFramework.ToggleCheatSheet then
				_G.PluribusUIFramework:ToggleCheatSheet()
				return
			end
			local p = function(msg)
				if _G.PluribusUtils then _G.PluribusUtils:Info(msg, "Befehle")
				elseif DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[Pluribus]|r " .. msg) end
			end
			p("|cff38bdf8Navigation:|r /way <x> <y> [Name] · /pin [Name] · /pin <x> <y> [Name] · /way clear · /way compass")
			p("|cff38bdf8Guides & DataDump:|r /wowpro export|import|reset · /datadump stats|export|sync|reset|toggle")
			p("|cff38bdf8DBM:|r /dbm timer <sek> <Text> · /dbm raidtimer <sek> <Text> · /dbm pull <sek> · /dbm break <min> · /dbm test · /dbm clear")
			p("|cff38bdf8Restocker:|r /restock export · /restock import <itemID=Menge,...> · /restock buy · /restock bank")
			p("|cff38bdf8HealBot:|r /hb test <5|10|20|40|off> · /hb reset · /hb stats [reset] · /hb tank · /hb skin <name>")
			p("|cff38bdf8Sonstiges:|r /finanzamt [reset] · /idtip · /plberrors [clear|test]")
		end, { "plbhelp", "pluribuscmds", "shortcuts", "cheatsheet" })

		-- Built-in Real-Time Combat Meter (/dps, /meter, /combatmeter)
		PluribusCommandRegistry:RegisterCommand("dps", function(args)
			local cm = _G.PluribusCombatMeter
			if not cm then NotifyModuleDisabled("PluribusRaid") return end
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "reset" or sub == "clear" then
				cm:Reset()
			elseif sub == "report" then
				cm:ReportToChat()
			elseif sub == "hps" or sub == "heal" then
				cm:Show("hps")
			elseif sub == "deaths" or sub == "death" then
				cm:Show("deaths")
			else
				cm:Toggle()
			end
		end, { "meter", "combatmeter", "hps" })

		-- Self-Contained Error Logger & Copy-Paste Report Window
		PluribusCommandRegistry:RegisterCommand("plberrors", function(args)
			local el = _G.PluribusErrorLogger
			if not el then return end
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "clear" or sub == "reset" then
				el:Clear()
				if _G.PluribusUIFramework then _G.PluribusUIFramework:ShowNotification("Pluribus Error-Log geleert.", 2.0) end
			elseif sub == "test" then
				el:Record("DIAGNOSTIC_TEST", "PluribusErrorLogger: Test-Eintrag über /plberrors test erstellt.", "PluribusCore/Init.lua:SlashTest", true)
				el:Open()
			else
				el:Toggle()
			end
		end, { "errors", "errorlog", "bugreport" })

		-- GitHub Issues / Feature Request Copy-URL Dialog
		PluribusCommandRegistry:RegisterCommand("plbissue", function(args)
			if not (_G.PluribusUIFramework and _G.PluribusUIFramework.OpenIssueReporter) then return end
			local sub = args and args[1] and string.lower(args[1]) or "issues"
			local mode = (sub == "bug" and "bug") or ((sub == "feature" or sub == "idee" or sub == "enhancement") and "feature") or "issues"
			_G.PluribusUIFramework:OpenIssueReporter("Pluribus Suite", mode)
		end, { "reportbug", "featurerequest", "plbfeedback", "plbgithub" })

		-- First-Startup Config Walkthrough & Tutorial (/plbsetup, /plbtutorial)
		PluribusCommandRegistry:RegisterCommand("plbsetup", function(args)
			if not (_G.PluribusOnboardingWizard and _G.PluribusOnboardingWizard.Open) then return end
			local sub = args and args[1] and string.lower(args[1]) or ""
			if sub == "reset" then
				_G.PluribusOnboardingWizard:ResetOnboarding()
				_G.PluribusOnboardingWizard:Open(1)
			elseif sub == "tutorial" or sub == "help" then
				_G.PluribusOnboardingWizard:Open(5)
			else
				_G.PluribusOnboardingWizard:Open(1)
			end
		end, { "plbtutorial", "plbwizard", "plbonboarding" })
	end

	-- Attach Officer Dashboard DKP/Loot/Audit hooks immediately on login so nothing is missed
	if _G.PluribusOfficerDashboard and _G.PluribusOfficerDashboard.AttachAuditHooks then
		pcall(function() _G.PluribusOfficerDashboard:AttachAuditHooks() end)
	end

	-- Create minimap launcher button
	if PluribusUIFramework and PluribusUIFramework.CreateMinimapButton then
		pcall(function() PluribusUIFramework:CreateMinimapButton() end)
	end

	-- Automatically launch First-Startup Config Walkthrough & Tutorial on very first login
	if _G.PluribusOnboardingWizard and _G.PluribusOnboardingWizard.ScheduleAutoOpen then
		pcall(function() _G.PluribusOnboardingWizard:ScheduleAutoOpen() end)
	end

	pcall(function()
		if _G.PluribusUtils then
			_G.PluribusUtils:Info("Pluribus Suite v2.2 (1.60.1) active! Use /pluribus, /plbsetup, /todo, /bags, /guides, /gearadvisor, /xpbar, /tax, /mail, /audit, or @Name in /g.", "Core")
		end
	end)

	if PluribusMessaging and PluribusMessaging.Publish then
		pcall(function()
			PluribusMessaging:Publish("PLURIBUS_DATA_LOADED")
		end)
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, addonName)
	if (event == "ADDON_LOADED" and addonName == (PLURIBUS_CORE_NAME or "PluribusCore")) or event == "PLAYER_LOGIN" then
		InitializePluribusCore()
		if event == "ADDON_LOADED" then
			self:UnregisterEvent("ADDON_LOADED")
		end
	end
end)
