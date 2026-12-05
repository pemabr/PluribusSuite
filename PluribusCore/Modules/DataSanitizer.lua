-- Data Sanitizer Module
-- Removes personal information before sharing with other players

local DataSanitizer = {
	config = {
		removePlayerNames = true,
		removeGuildInfo = false, -- Keep guild info but only for guild members
		removeLocationData = false,
		minShareDistance = 500, -- yards
	},
}

_G.PluribusDataSanitizer = DataSanitizer

-- Initialize sanitizer
function DataSanitizer:Initialize()
	if self.initialized then return end
	self.initialized = true
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Data sanitizer initialized", "Core")
	end

	-- Subscribe to data sharing events
	if PluribusMessaging and PluribusMessaging.Subscribe then
		PluribusMessaging:Subscribe("share_data", function(batch)
			DataSanitizer:OnDataShared(batch)
		end)

		-- Subscribe to received data
		PluribusMessaging:Subscribe("receive_shared_data", function(batch, source)
			DataSanitizer:OnDataReceived(batch, source)
		end)
	end
end

-- Called when about to share data
function DataSanitizer:OnDataShared(batch)
	if type(batch) ~= "table" then return batch end
	local playerGuild = GetGuildInfo and GetGuildInfo("player") or nil
	local sourceGuild = batch.guildName

	if playerGuild ~= sourceGuild then
		self:SanitizeForNonGuild(batch)
	else
		self:SanitizeForGuild(batch)
	end

	return batch
end

-- Called when receiving shared data
function DataSanitizer:OnDataReceived(batch, source)
	if type(batch) ~= "table" then return batch end
	local playerGuild = GetGuildInfo and GetGuildInfo("player") or nil
	local sourceGuild = batch.guildName

	if playerGuild ~= sourceGuild then
		self:SanitizeForNonGuild(batch)
	else
		self:SanitizeForGuild(batch)
	end

	return batch
end

-- Sanitize for non-guild members
function DataSanitizer:SanitizeForNonGuild(batch)
	if type(batch) ~= "table" then return batch end
	batch.source = "Anonymous Player"
	batch.guildName = "Unknown"
	batch.isPrivacySanitized = true
	return batch
end

-- Sanitize for guild members
function DataSanitizer:SanitizeForGuild(batch)
	if type(batch) ~= "table" then return batch end
	batch.isPrivacySanitized = false
	return batch
end

-- Check if data contains personal information
function DataSanitizer:HasPersonalInfo(dataItem)
	if type(dataItem) ~= "table" then return false end
	if dataItem.source and dataItem.source ~= "Anonymous Player" then
		return true
	end
	if dataItem.guildName and dataItem.guildName ~= "Unknown" then
		return true
	end
	if type(dataItem.notes) == "string" and string.find(dataItem.notes, "%a+%s+%w+") then
		return true
	end
	return false
end

-- Get sanitization status
function DataSanitizer:GetStatus()
	return {
		removePlayerNames = self.config.removePlayerNames,
		removeGuildInfo = self.config.removeGuildInfo,
		removeLocationData = self.config.removeLocationData,
		minShareDistance = self.config.minShareDistance,
	}
end

-- Display sanitization status
function DataSanitizer:DisplayStatus()
	print("|cffffd700=== DATA SANITIZER STATUS ===|r")
	print("Remove Player Names: " .. (self.config.removePlayerNames and "YES" or "NO"))
	print("Remove Guild Info: " .. (self.config.removeGuildInfo and "YES" or "NO"))
	print("Remove Location Data: " .. (self.config.removeLocationData and "YES" or "NO"))
	print("Min Share Distance: " .. self.config.minShareDistance .. " yards")
end

-- Set sanitization options
function DataSanitizer:SetConfig(key, value)
	if self.config[key] ~= nil then
		self.config[key] = value
		PluribusUtils:Info("Sanitizer config updated: " .. key .. " = " .. tostring(value), "Core")
	end
end

return DataSanitizer
