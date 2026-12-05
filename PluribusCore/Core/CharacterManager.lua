-- PluribusCore Character Manager
-- Automatically tracks characters, identifies mains vs twinks, and links them to accounts

PluribusCharacterManager = {}
PluribusCharacterManager.characters = {}
PluribusCharacterManager.currentChar = nil

-- Compatibility layer for WoW APIs across expansions
local function GetPlayerLevel()
	if C_Unit and C_Unit.GetLevel then
		return C_Unit.GetLevel("player") or 1
	end
	return UnitLevel("player") or 1
end

local function GetPlayerClass()
	if C_PlayerInfo and C_PlayerInfo.GetClass then
		local classInfo = C_PlayerInfo.GetClass("player")
		return classInfo and classInfo.classID or select(2, UnitClass("player"))
	end
	return select(2, UnitClass("player"))
end

local function GetPlayerRace()
	if C_PlayerInfo and C_PlayerInfo.GetRace then
		local raceInfo = C_PlayerInfo.GetRace("player")
		return raceInfo and raceInfo.raceID or select(2, UnitRace("player"))
	end
	return select(2, UnitRace("player"))
end

local _accountTagSeq = 0

local function HashString32(str)
	local h = 5381
	for i = 1, #str do
		h = (h * 33 + string.byte(str, i)) % 2147483647
	end
	return h
end

-- Stable Blizzard account fingerprint: uses BattleTag when Battle.net is available,
-- and always persists an account-wide SavedVariables fingerprint (WoW SavedVariables are per-Blizzard-account!).
local function ResolveBlizzardAccountTag()
	local btag = nil
	if _G.BNGetInfo then
		local ok, _, tag = pcall(_G.BNGetInfo)
		if ok and type(tag) == "string" and tag ~= "" then
			btag = tag
		end
	end
	if not btag and _G.PluribusCoreDB and type(_G.PluribusCoreDB.blizzardAccountTag) == "string" and _G.PluribusCoreDB.blizzardAccountTag ~= "" then
		btag = _G.PluribusCoreDB.blizzardAccountTag
	end
	if not btag then
		_accountTagSeq = _accountTagSeq + 1
		local realm = tostring((GetRealmName and GetRealmName()) or "Forever")
		local cleanRealm = realm:gsub("[^%w]", "")
		if cleanRealm == "" then cleanRealm = "Forever" end
		local guid = tostring((UnitGUID and UnitGUID("player")) or "")
		local playerName = tostring((UnitName and UnitName("player")) or "")
		local nowSec = (time and time()) or 0
		local subMs = 0
		if debugprofilestop then
			local okMs, v = pcall(debugprofilestop)
			if okMs and type(v) == "number" then
				subMs = math.floor(v * 10) % 1000000
			end
		elseif GetTime then
			local okT, v = pcall(GetTime)
			if okT and type(v) == "number" then
				subMs = math.floor(v * 1000) % 1000000
			end
		end

		local entropyInput = string.format("%s|%s|%s|%d|%d|%d", realm, guid, playerName, nowSec, subMs, _accountTagSeq)
		local identityHash = HashString32(entropyInput)

		-- Guard math.randomseed since WoW's sandboxed Lua often strips it
		if type(math.randomseed) == "function" then
			pcall(math.randomseed, (nowSec + subMs + identityHash + _accountTagSeq) % 2147483647)
			if type(math.random) == "function" then
				math.random()
				math.random()
			end
		end

		local randVal
		if type(_G.fastrandom) == "function" then
			local okR, r = pcall(_G.fastrandom, 100000, 999999)
			if okR and type(r) == "number" then randVal = r end
		end
		if not randVal and type(math.random) == "function" then
			randVal = math.random(100000, 999999)
		end
		randVal = randVal or ((identityHash + subMs + _accountTagSeq) % 900000 + 100000)

		btag = string.format("ACCT_%s_%06X_%d_%06d", cleanRealm, identityHash % 0x1000000, nowSec, randVal)
	end
	if _G.PluribusCoreDB then
		_G.PluribusCoreDB.blizzardAccountTag = btag
	end
	return btag
end

function PluribusCharacterManager:GetBlizzardAccountTag()
	if not self.accountTag or self.accountTag == "" then
		self.accountTag = ResolveBlizzardAccountTag()
	end
	return self.accountTag
end

function PluribusCharacterManager:Initialize()
	local storageData = PluribusStorageManager and PluribusStorageManager:GetGlobal("characters", {}) or {}
	self.characters = storageData or {}
	self.accountTag = ResolveBlizzardAccountTag()

	local pName = (UnitName and UnitName("player")) or "Player"
	local pRealm = (GetRealmName and GetRealmName()) or "Forever"
	local pGuild = (IsInGuild and IsInGuild() and GetGuildInfo and GetGuildInfo("player")) or nil

	-- Get current character info using compatibility layer
	self.currentChar = {
		name = pName,
		realm = pRealm,
		class = GetPlayerClass(),
		race = GetPlayerRace(),
		level = GetPlayerLevel(),
		guild = pGuild,
		accountTag = self.accountTag,
		isMain = false,
		linkedTo = nil,
		firstSeen = PluribusUtils and PluribusUtils:GetTimeStamp() or time(),
		lastSeen = PluribusUtils and PluribusUtils:GetTimeStamp() or time(),
	}

	local charKey = pName .. "-" .. pRealm
	if self.characters[charKey] then
		local c = self.characters[charKey]
		c.level = self.currentChar.level
		c.class = self.currentChar.class or c.class
		c.guild = pGuild or c.guild
		c.accountTag = self.accountTag
		c.lastSeen = self.currentChar.lastSeen
		self.currentChar = c
	else
		self.characters[charKey] = self.currentChar
	end

	-- Backfill accountTag on any earlier characters saved in the same Blizzard account SavedVariables
	for _, existing in pairs(self.characters) do
		if type(existing) == "table" and (not existing.accountTag or existing.accountTag == "") then
			existing.accountTag = self.accountTag
		end
	end

	self:IdentifyCharacterType()
	self:SaveCharacters()
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Character Manager initialized for " .. pName .. " (Blizzard Account Sync aktiv)", "CharacterManager")
	end
end

function PluribusCharacterManager:IdentifyCharacterType()
	-- Auto-identify Main and Twinks across ALL characters on this Blizzard account (per realm/account)
	local myTag = self:GetBlizzardAccountTag()
	local acctChars = {}
	local manualMain = nil

	for _, existingChar in pairs(self.characters) do
		if type(existingChar) == "table" and (existingChar.accountTag == myTag or not existingChar.accountTag) then
			existingChar.accountTag = myTag
			table.insert(acctChars, existingChar)
			if existingChar.isMain and existingChar.manualMain then
				manualMain = existingChar
			end
		end
	end
	if #acctChars == 0 then return end

	local chosenMain = manualMain
	if not chosenMain then
		-- Preserve an already marked main if present, otherwise pick highest level (tie-break: earliest seen)
		for _, c in ipairs(acctChars) do
			if c.isMain then
				if not chosenMain or (tonumber(c.level) or 0) > (tonumber(chosenMain.level) or 0) then
					chosenMain = c
				end
			end
		end
	end
	if not chosenMain then
		table.sort(acctChars, function(a, b)
			local la, lb = tonumber(a.level) or 0, tonumber(b.level) or 0
			if la ~= lb then return la > lb end
			return tostring(a.firstSeen or "") < tostring(b.firstSeen or "")
		end)
		chosenMain = acctChars[1]
	end
	if not chosenMain then return end

	for _, c in ipairs(acctChars) do
		if c == chosenMain then
			c.isMain = true
			c.linkedTo = nil
		else
			c.isMain = false
			c.linkedTo = chosenMain.name
		end
	end

	if PluribusMessaging and PluribusMessaging.Publish then
		pcall(function()
			PluribusMessaging:Publish("character_account_synced", {
				accountTag = myTag,
				main = chosenMain.name,
				count = #acctChars,
			})
		end)
	end
end

-- Returns all characters belonging to this Blizzard account (for automatic GRM/HiveMind guild sync)
function PluribusCharacterManager:GetAccountBundle(filterGuild)
	local myTag = self:GetBlizzardAccountTag()
	local list = {}
	local mainName = nil
	for _, c in pairs(self.characters) do
		if type(c) == "table" and (c.accountTag == myTag or not c.accountTag) then
			if not filterGuild or not c.guild or c.guild == filterGuild then
				table.insert(list, {
					name = c.name,
					realm = c.realm,
					class = c.class,
					level = c.level or 1,
					guild = c.guild,
					isMain = c.isMain == true,
				})
				if c.isMain then
					mainName = c.name
				end
			end
		end
	end
	table.sort(list, function(a, b)
		if a.isMain ~= b.isMain then return a.isMain end
		if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
		return (a.name or "") < (b.name or "")
	end)
	if not mainName and list[1] then
		mainName = list[1].name
	end
	return {
		accountTag = myTag,
		mainName = mainName,
		characters = list,
	}
end

-- Inspect Battle.net friends currently logged into WoW to auto-group Blizzard-account characters in the same guild
function PluribusCharacterManager:ScanBattleNetFriendCharacters()
	local byBnetAccount = {}
	local function AddChar(acctKey, charName, btag)
		if not acctKey or not charName or charName == "" then return end
		local short = tostring(charName):gsub("%-.+$", "")
		if short == "" then return end
		byBnetAccount[acctKey] = byBnetAccount[acctKey] or { tag = btag or tostring(acctKey), chars = {} }
		byBnetAccount[acctKey].chars[short:lower()] = short
	end

	if _G.C_BattleNet and _G.C_BattleNet.GetFriendAccountInfo then
		local numFriends = (_G.BNGetNumFriends and select(1, _G.BNGetNumFriends())) or 0
		for i = 1, numFriends do
			local ok, acctInfo = pcall(_G.C_BattleNet.GetFriendAccountInfo, i)
			if ok and acctInfo and acctInfo.bnetAccountID then
				local acctKey = "BNET_" .. tostring(acctInfo.bnetAccountID)
				local btag = acctInfo.battleTag
				if acctInfo.gameAccountInfo and acctInfo.gameAccountInfo.characterName then
					AddChar(acctKey, acctInfo.gameAccountInfo.characterName, btag)
				end
				if _G.C_BattleNet.GetFriendNumGameAccounts and _G.C_BattleNet.GetFriendGameAccountInfo then
					local okN, nGame = pcall(_G.C_BattleNet.GetFriendNumGameAccounts, i)
					for g = 1, (okN and tonumber(nGame) or 0) do
						local okG, gInfo = pcall(_G.C_BattleNet.GetFriendGameAccountInfo, i, g)
						if okG and gInfo and gInfo.characterName and gInfo.characterName ~= "" then
							AddChar(acctKey, gInfo.characterName, btag)
						end
					end
				end
			end
		end
	elseif _G.BNGetNumFriends and _G.BNGetFriendInfo then
		local numFriends = select(1, _G.BNGetNumFriends()) or 0
		for i = 1, numFriends do
			local ok, bnetID, _, battleTag, _, toonName = pcall(_G.BNGetFriendInfo, i)
			if ok and bnetID and toonName and toonName ~= "" then
				AddChar("BNET_" .. tostring(bnetID), toonName, battleTag)
			end
		end
	end
	return byBnetAccount
end

function PluribusCharacterManager:GetCurrentCharacter()
	return self.currentChar
end

function PluribusCharacterManager:GetCharacterKey(charName, realmName)
	local safeName = tostring(charName or "")
	local safeRealm = realmName or (GetRealmName and GetRealmName()) or "Forever"
	return safeName .. "-" .. tostring(safeRealm)
end

function PluribusCharacterManager:GetAllCharacters()
	local result = {}
	for key, char in pairs(self.characters) do
		table.insert(result, char)
	end
	return result
end

function PluribusCharacterManager:GetMains()
	local mains = {}
	for key, char in pairs(self.characters) do
		if char.isMain then
			table.insert(mains, char)
		end
	end
	return mains
end

function PluribusCharacterManager:GetTwinks(mainName)
	local twinks = {}
	for key, char in pairs(self.characters) do
		if char.linkedTo == mainName then
			table.insert(twinks, char)
		end
	end
	return twinks
end

function PluribusCharacterManager:GetCharacterFamily(mainName)
	local family = {}
	
	-- Add the main
	for key, char in pairs(self.characters) do
		if char.name == mainName and char.isMain then
			table.insert(family, {
				name = char.name,
				level = char.level,
				class = char.class,
				type = "main",
				realm = char.realm,
			})
		end
	end
	
	-- Add all twinks of this main
	for key, char in pairs(self.characters) do
		if char.linkedTo == mainName then
			table.insert(family, {
				name = char.name,
				level = char.level,
				class = char.class,
				type = "twink",
				linkedTo = mainName,
				realm = char.realm,
			})
		end
	end
	
	return family
end

function PluribusCharacterManager:MarkAsMain(charName)
	local charKey = self:GetCharacterKey(charName)
	
	if not self.characters[charKey] then return nil end
	
	-- Unmark any existing main on this account
	for key, char in pairs(self.characters) do
		if type(char) == "table" and char.isMain then
			char.isMain = false
			char.linkedTo = charName -- Link old main as twink to new main
		end
	end
	
	-- Mark as main
	self.characters[charKey].isMain = true
	self.characters[charKey].linkedTo = nil
	
	self:SaveCharacters()
	if PluribusMessaging and PluribusMessaging.Publish then
		pcall(PluribusMessaging.Publish, PluribusMessaging, "character_marked_main", { character = charName })
	end
	
	return self.characters[charKey]
end

function PluribusCharacterManager:LinkCharacterToMain(charName, mainName)
	local charKey = self:GetCharacterKey(charName)
	
	if not self.characters[charKey] then return nil end
	
	self.characters[charKey].isMain = false
	self.characters[charKey].linkedTo = mainName
	
	self:SaveCharacters()
	if PluribusMessaging and PluribusMessaging.Publish then
		pcall(PluribusMessaging.Publish, PluribusMessaging, "character_linked", {
			character = charName,
			linkedTo = mainName,
		})
	end
	
	return self.characters[charKey]
end

function PluribusCharacterManager:GetCharacterStats()
	local totalChars = 0
	local mains = 0
	local twinks = 0
	local totalLevel = 0
	local classes = {}
	
	for key, char in pairs(self.characters) do
		if type(char) == "table" then
			totalChars = totalChars + 1
			totalLevel = totalLevel + (char.level or 1)
			
			if char.isMain then
				mains = mains + 1
			else
				twinks = twinks + 1
			end
			
			local cls = char.class or "UNKNOWN"
			if not classes[cls] then
				classes[cls] = 0
			end
			classes[cls] = classes[cls] + 1
		end
	end
	
	return {
		totalCharacters = totalChars,
		mains = mains,
		twinks = twinks,
		averageLevel = totalChars > 0 and (totalLevel / totalChars) or 0,
		classesCounted = classes,
	}
end

function PluribusCharacterManager:ExportCharacterData()
	-- Export all character data for sharing/syncing
	local exported = {}
	
	for key, char in pairs(self.characters) do
		if type(char) == "table" then
			table.insert(exported, {
				name = char.name,
				realm = char.realm,
				level = char.level,
				class = char.class,
				race = char.race,
				isMain = char.isMain,
				linkedTo = char.linkedTo,
				firstSeen = char.firstSeen,
				lastSeen = char.lastSeen,
			})
		end
	end
	
	return exported
end

function PluribusCharacterManager:SaveCharacters()
	if PluribusStorageManager and PluribusStorageManager.SetGlobal then
		PluribusStorageManager:SetGlobal("characters", self.characters)
	end
	if PluribusDataManager and PluribusDataManager.UpdateSourceData then
		PluribusDataManager:UpdateSourceData("PluribusCore", "characters", self.characters)
	end
end

return PluribusCharacterManager
