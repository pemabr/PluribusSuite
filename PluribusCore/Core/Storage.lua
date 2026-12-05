-- PluribusCore Storage Manager
-- Handles persistent data storage via SavedVariables

PluribusStorageManager = {
	db = nil,
	defaults = {
		global = {
			version = PLURIBUS_SUITE_VERSION,
			enabledFeatures = {},
			settings = {},
			keybinds = {},
		},
		profile = {
			theme = "default",
			minimap = { enabled = true },
			notifications = { enabled = true },
		},
	},
}

local function CopyTable(src)
	if PluribusUtils and PluribusUtils.DeepCopy then
		return PluribusUtils:DeepCopy(src)
	end
	if type(src) ~= "table" then
		return src
	end
	local copy = {}
	for k, v in pairs(src) do
		copy[k] = CopyTable(v)
	end
	return copy
end

local function CountKeys(tbl)
	if type(tbl) ~= "table" then
		return 0
	end
	local count = 0
	for _ in pairs(tbl) do
		count = count + 1
	end
	return count
end

local function GetCurrentCharKey()
	local charName = (UnitName and UnitName("player")) or "Player"
	local charRealm = (GetRealmName and GetRealmName()) or "Forever"
	return tostring(charName) .. "-" .. tostring(charRealm)
end

-- Ensure self.db and required subtables exist (safe for calls prior to Initialize)
function PluribusStorageManager:EnsureDB()
	if type(self.db) ~= "table" then
		self.db = CopyTable(self.defaults)
	end
	if type(self.db.global) ~= "table" then
		self.db.global = CopyTable(self.defaults.global)
	end
	if type(self.db.profile) ~= "table" then
		self.db.profile = CopyTable(self.defaults.profile)
	end
	if type(self.db.global.enabledFeatures) ~= "table" then
		self.db.global.enabledFeatures = {}
	end
	if type(self.db.global.settings) ~= "table" then
		self.db.global.settings = {}
	end
	if type(self.db.global.keybinds) ~= "table" then
		self.db.global.keybinds = {}
	end
	return self.db
end

-- Initialize storage
function PluribusStorageManager:Initialize(savedVarsTable)
	self.db = type(savedVarsTable) == "table" and savedVarsTable or {}
	self:EnsureDB()
	
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Storage initialized", "StorageManager")
	end
	return true
end

-- Get the entire database
function PluribusStorageManager:GetDB()
	return self:EnsureDB()
end

-- Global storage operations
function PluribusStorageManager:SetGlobal(key, value)
	local db = self:EnsureDB()
	db.global[key] = value
	return true
end

function PluribusStorageManager:GetGlobal(key, default)
	if type(self.db) == "table" and type(self.db.global) == "table" and self.db.global[key] ~= nil then
		return self.db.global[key]
	end
	if self.defaults and self.defaults.global and self.defaults.global[key] ~= nil then
		return self.defaults.global[key]
	end
	return default
end

-- Feature settings
function PluribusStorageManager:SetFeatureSetting(featureName, key, value)
	local db = self:EnsureDB()
	if not db.global.settings[featureName] then
		db.global.settings[featureName] = {}
	end
	db.global.settings[featureName][key] = value
	return true
end

function PluribusStorageManager:GetFeatureSetting(featureName, key, default)
	if type(self.db) == "table" and type(self.db.global) == "table" and type(self.db.global.settings) == "table" then
		local feat = self.db.global.settings[featureName]
		if type(feat) == "table" and feat[key] ~= nil then
			return feat[key]
		end
	end
	return default
end

function PluribusStorageManager:GetFeatureSettings(featureName)
	if type(self.db) == "table" and type(self.db.global) == "table" and type(self.db.global.settings) == "table" then
		return self.db.global.settings[featureName] or {}
	end
	return {}
end

-- Feature enabled/disabled
function PluribusStorageManager:SetFeatureEnabled(featureName, enabled)
	local db = self:EnsureDB()
	db.global.enabledFeatures[featureName] = enabled
	return true
end

function PluribusStorageManager:IsFeatureEnabled(featureName)
	if type(self.db) == "table" and type(self.db.global) == "table" and type(self.db.global.enabledFeatures) == "table" then
		return self.db.global.enabledFeatures[featureName] == true
	end
	return false
end

function PluribusStorageManager:GetEnabledFeatures()
	local enabled = {}
	if type(self.db) == "table" and type(self.db.global) == "table" and type(self.db.global.enabledFeatures) == "table" then
		for name, isEnabled in pairs(self.db.global.enabledFeatures) do
			if isEnabled then
				table.insert(enabled, name)
			end
		end
	end
	return enabled
end

-- Addon-specific settings
function PluribusStorageManager:SetSetting(category, key, value)
	local db = self:EnsureDB()
	if not db.global.categorySettings then
		db.global.categorySettings = {}
	end
	if not db.global.categorySettings[category] then
		db.global.categorySettings[category] = {}
	end
	db.global.categorySettings[category][key] = value
	return true
end

function PluribusStorageManager:GetSetting(category, key, default)
	if type(self.db) == "table" and
	   type(self.db.global) == "table" and
	   type(self.db.global.categorySettings) == "table" and
	   type(self.db.global.categorySettings[category]) == "table" and
	   self.db.global.categorySettings[category][key] ~= nil then
		return self.db.global.categorySettings[category][key]
	end
	return default
end

function PluribusStorageManager:SetAddonSetting(addonName, key, value)
	local db = self:EnsureDB()
	if not db.global.addonSettings then
		db.global.addonSettings = {}
	end
	if not db.global.addonSettings[addonName] then
		db.global.addonSettings[addonName] = {}
	end
	db.global.addonSettings[addonName][key] = value
	return true
end

function PluribusStorageManager:GetAddonSetting(addonName, key, default)
	if type(self.db) == "table" and
	   type(self.db.global) == "table" and
	   type(self.db.global.addonSettings) == "table" and
	   type(self.db.global.addonSettings[addonName]) == "table" and
	   self.db.global.addonSettings[addonName][key] ~= nil then
		return self.db.global.addonSettings[addonName][key]
	end
	return default
end

-- Keybind storage
function PluribusStorageManager:SetKeybind(action, keybind)
	local db = self:EnsureDB()
	db.global.keybinds[action] = keybind
	return true
end

function PluribusStorageManager:GetKeybind(action)
	if type(self.db) == "table" and type(self.db.global) == "table" and type(self.db.global.keybinds) == "table" then
		return self.db.global.keybinds[action]
	end
	return nil
end

function PluribusStorageManager:GetKeybinds()
	if type(self.db) == "table" and type(self.db.global) == "table" and type(self.db.global.keybinds) == "table" then
		return CopyTable(self.db.global.keybinds)
	end
	return {}
end

-- Profile-specific settings
function PluribusStorageManager:SetProfile(key, value)
	local db = self:EnsureDB()
	db.profile[key] = value
	return true
end

function PluribusStorageManager:GetProfile(key, default)
	if type(self.db) == "table" and type(self.db.profile) == "table" and self.db.profile[key] ~= nil then
		return self.db.profile[key]
	end
	if self.defaults and self.defaults.profile and self.defaults.profile[key] ~= nil then
		return self.defaults.profile[key]
	end
	return default
end

-- Character-specific storage
function PluribusStorageManager:SetCharacter(key, value)
	local db = self:EnsureDB()
	local charKey = GetCurrentCharKey()
	
	if not db.characters then
		db.characters = {}
	end
	
	if not db.characters[charKey] then
		db.characters[charKey] = {}
	end
	
	db.characters[charKey][key] = value
	return true
end

function PluribusStorageManager:GetCharacter(key, default)
	local charKey = GetCurrentCharKey()
	if type(self.db) == "table" and type(self.db.characters) == "table" and
	   type(self.db.characters[charKey]) == "table" and self.db.characters[charKey][key] ~= nil then
		return self.db.characters[charKey][key]
	end
	return default
end

-- Migration/Reset utilities
function PluribusStorageManager:ResetFeatureSettings(featureName)
	local db = self:EnsureDB()
	db.global.settings[featureName] = nil
	db.global.enabledFeatures[featureName] = nil
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Settings reset for feature: " .. tostring(featureName), "StorageManager")
	end
	return true
end

function PluribusStorageManager:ResetAll()
	-- Mutate self.db in-place so the WoW SavedVariables table reference remains attached
	if type(self.db) ~= "table" then
		self.db = {}
	else
		for k in pairs(self.db) do
			self.db[k] = nil
		end
	end
	local fresh = CopyTable(self.defaults)
	for k, v in pairs(fresh) do
		self.db[k] = v
	end
	if PluribusUtils and PluribusUtils.Warning then
		PluribusUtils:Warning("All settings reset to defaults!", "StorageManager")
	end
	return true
end

-- Get database statistics
function PluribusStorageManager:GetStatistics()
	local stats = {
		storageSize = 0,
		featureCount = 0,
		characterCount = 0,
	}
	
	if type(self.db) == "table" then
		if type(self.db.global) == "table" then
			stats.featureCount = CountKeys(self.db.global.settings)
		end
		stats.characterCount = CountKeys(self.db.characters)
	end
	
	return stats
end

return PluribusStorageManager
