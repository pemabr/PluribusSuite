-- PluribusCore Constants
-- Global constants used throughout the suite

PLURIBUS_SUITE_VERSION = "2.3.1-beta.2"
PLURIBUS_RELEASE_CHANNEL = "beta" -- "alpha" | "beta" | "release"
PLURIBUS_IS_RELEASE = (PLURIBUS_RELEASE_CHANNEL == "release")
PLURIBUS_SUITE_NAME = "Pluribus Suite"
PLURIBUS_CORE_NAME = "PluribusCore"
PLURIBUS_GITHUB_REPO_URL = "https://github.com/pemabr/PluribusSuite"
PLURIBUS_GITHUB_ISSUES_URL = "https://github.com/pemabr/PluribusSuite/issues"

-- Integrated PluribusCore feature module names
PLURIBUS_FEATURES = {
	HIVE = "PluribusHive",
	NAVIGATION = "PluribusHiveNavigation",
	PROFESSIONS = "PluribusHiveProfessions",
	GEAR = "PluribusGearAdvisor",
	RAID = "PluribusRaidCommand",
	HEALBOT = "PluribusHealDecursive",
	MARKET = "PluribusMarket",
	CODEX = "PluribusCodex",
	OFFICER = "PluribusOfficerDashboard",
	COMBAT_METER = "PluribusCombatMeter",
	DATA = "PluribusDB",
}

-- Event namespaces to prevent conflicts
PLURIBUS_EVENTS = {
	-- Data events
	DATA_CHANGED = "PLURIBUS_DATA_CHANGED",
	DATA_LOADED = "PLURIBUS_DATA_LOADED",
	
	-- Feature events
	FEATURE_ENABLED = "PLURIBUS_FEATURE_ENABLED",
	FEATURE_DISABLED = "PLURIBUS_FEATURE_DISABLED",
	
	-- Configuration events
	CONFIG_CHANGED = "PLURIBUS_CONFIG_CHANGED",
	KEYBIND_CHANGED = "PLURIBUS_KEYBIND_CHANGED",
	
	-- UI events
	UI_THEME_CHANGED = "PLURIBUS_UI_THEME_CHANGED",
	WINDOW_SHOWN = "PLURIBUS_WINDOW_SHOWN",
	WINDOW_HIDDEN = "PLURIBUS_WINDOW_HIDDEN",
}

-- UI Colors
PLURIBUS_COLORS = {
	PRIMARY = "|cff00ccff",		-- Cyan
	SECONDARY = "|cff33ff33",	-- Green
	WARNING = "|cffff9900",		-- Orange
	ERROR = "|cffff0000",		-- Red
	INFO = "|cff9999ff",		-- Light blue
	RESET = "|r",				-- Reset color
}

-- Data cache TTLs (in seconds)
PLURIBUS_CACHE_TTL = {
	SHORT = 60,			-- 1 minute
	MEDIUM = 300,		-- 5 minutes
	LONG = 3600,		-- 1 hour
	VERY_LONG = 86400,	-- 24 hours
}

-- Logging levels
PLURIBUS_LOG_LEVEL = {
	DEBUG = 1,
	INFO = 2,
	WARNING = 3,
	ERROR = 4,
}

-- Current log level
PLURIBUS_CURRENT_LOG_LEVEL = PLURIBUS_LOG_LEVEL.WARNING
