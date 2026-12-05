-- PluribusCore Event Router
-- Centralized WoW event handling to prevent duplicate listeners

PluribusEventRouter = {
	listeners = {},
	eventFrame = CreateFrame("Frame", "PluribusEventFrame"),
	registeredEvents = {},
}

-- Register to listen for a WoW event
function PluribusEventRouter:RegisterEvent(eventName, callback, priority)
	if not eventName or type(callback) ~= "function" then
		return function() end
	end

	if not self.listeners[eventName] then
		self.listeners[eventName] = {}
		self.eventFrame:RegisterEvent(eventName)
		self.registeredEvents[eventName] = true
	end
	
	priority = priority or 0
	
	local listener = {
		callback = callback,
		priority = priority,
		active = true,
	}
	
	table.insert(self.listeners[eventName], listener)
	
	-- Sort by priority
	table.sort(self.listeners[eventName], function(a, b)
		return a.priority > b.priority
	end)
	
	if PluribusUtils and PluribusUtils.Debug then
		PluribusUtils:Debug("WoW event registered: " .. eventName, "EventRouter")
	end
	
	-- Return unregister function
	return function()
		listener.active = false
	end
end

-- Unregister from a WoW event entirely
function PluribusEventRouter:UnregisterEvent(eventName)
	if self.registeredEvents[eventName] then
		self.eventFrame:UnregisterEvent(eventName)
		self.registeredEvents[eventName] = nil
		self.listeners[eventName] = nil
		if PluribusUtils and PluribusUtils.Debug then
			PluribusUtils:Debug("WoW event unregistered: " .. eventName, "EventRouter")
		end
		return true
	end
	return false
end

-- Main event handler
function PluribusEventRouter:HandleEvent(eventName, ...)
	local list = self.listeners[eventName]
	if not list or #list == 0 then
		return
	end
	
	-- Snapshot listeners before dispatch so re-entrant RegisterEvent / UnregisterEvent
	-- cannot mutate or reorder the array mid-iteration and skip/duplicate callbacks.
	local snapshot = {}
	for i = 1, #list do
		snapshot[i] = list[i]
	end
	
	for i = 1, #snapshot do
		local listener = snapshot[i]
		if listener and listener.active then
			pcall(listener.callback, eventName, ...)
		end
	end
end

-- Set up the frame to receive events
function PluribusEventRouter:Initialize()
	self.eventFrame:SetScript("OnEvent", function(frame, eventName, ...)
		PluribusEventRouter:HandleEvent(eventName, ...)
	end)
	
	if PluribusUtils and PluribusUtils.Info then
		PluribusUtils:Info("Event Router initialized", "EventRouter")
	end
end

-- Get listener statistics
function PluribusEventRouter:GetStatistics()
	local stats = {
		registeredEvents = 0,
		totalListeners = 0,
		activeListeners = 0,
	}
	
	for eventName, listeners in pairs(self.listeners) do
		stats.registeredEvents = stats.registeredEvents + 1
		for _, listener in ipairs(listeners) do
			stats.totalListeners = stats.totalListeners + 1
			if listener.active then
				stats.activeListeners = stats.activeListeners + 1
			end
		end
	end
	
	return stats
end

-- Cleanup inactive listeners
function PluribusEventRouter:Cleanup()
	for eventName, listeners in pairs(self.listeners) do
		local active = {}
		for _, listener in ipairs(listeners) do
			if listener.active then
				table.insert(active, listener)
			end
		end
		self.listeners[eventName] = active
		if #active == 0 then
			self:UnregisterEvent(eventName)
		end
	end
	
	PluribusUtils:Info("Event Router cleanup completed", "EventRouter")
end

return PluribusEventRouter
