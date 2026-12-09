-- PluribusHive DBM Data Loader (Warcraft Forever 1.60.1 / TOC 16001)
-- ============================================================================
-- Reads ALL mob ability warnings, urgency levels, sound profiles, 5-man Forever
-- dungeon encounters, and DataDump-learned mobs directly from the Python-built
-- database (`PluribusDB/Data/DBMAbilities.lua` via `tools/dbm_builder.py`).
--
-- IMPORTANT: Contains ZERO hardcoded/speculative Classic Era raid timers, since
-- Warcraft Forever raids are not yet released. Once raids launch, players record
-- real casts/mechanics via HiveDataDump and re-run `fetch_wowhead_db.py --import-dump`
-- so Python compiles 100% authentic Warcraft Forever modules automatically!
-- ============================================================================

PluribusHiveDBMData = PluribusHiveDBMData or {
	RAIDS = {},
	RAID_ORDER = {},
	BOSS_BY_NAME = {},
	BOSS_BY_ID = {},
	GENERAL_ENEMY_SPELLS = {},
	SPELL_ID_RULES = {},
	raidsReleased = false,
	raidsNotice = "Warcraft Forever Raids sind noch nicht veröffentlicht. Alle Warnungen werden vom Python-Skript (DBMAbilities.lua) erzeugt.",
	sourceLabel = "unloaded",
	indexed = false,
}
_G.PluribusHiveDBMData = PluribusHiveDBMData

-- Minimal emergency fallback ONLY if PluribusDB addon was disabled by user
local FALLBACK_RULES = {
	{ match = "heal",             cat = "interrupt", urgency = 3, sound = "interrupt", scope = "cast",  warn = "UNTERBRECHEN: Gegner heilt!" },
	{ match = "heilung",          cat = "interrupt", urgency = 3, sound = "interrupt", scope = "cast",  warn = "UNTERBRECHEN: Gegner heilt!" },
	{ match = "polymorph",        cat = "interrupt", urgency = 3, sound = "urgent",    scope = "cast",  warn = "SOFORT KICKEN: Verwandlung!" },
	{ match = "verwandlung",      cat = "interrupt", urgency = 3, sound = "urgent",    scope = "cast",  warn = "SOFORT KICKEN: Verwandlung!" },
	{ match = "fear",             cat = "interrupt", urgency = 3, sound = "urgent",    scope = "cast",  warn = "SOFORT KICKEN: Furcht!" },
	{ match = "furcht",           cat = "interrupt", urgency = 3, sound = "urgent",    scope = "cast",  warn = "SOFORT KICKEN: Furcht!" },
	{ match = "mind control",     cat = "interrupt", urgency = 3, sound = "urgent",    scope = "cast",  warn = "DRINGEND KICKEN: Gedankenkontrolle!" },
	{ match = "whirlwind",        cat = "aoe",       urgency = 3, sound = "avoid",     scope = "any",   warn = "RAUS LAUFEN: Wirbelwind!" },
	{ match = "wirbelwind",       cat = "aoe",       urgency = 3, sound = "avoid",     scope = "any",   warn = "RAUS LAUFEN: Wirbelwind!" },
	{ match = "flamestrike",      cat = "aoe",       urgency = 3, sound = "avoid",     scope = "cast",  warn = "RAUS / KICKEN: Flammenstoß!" },
	{ match = "enrage",           cat = "tank",      urgency = 3, sound = "urgent",    scope = "any",   warn = "WUTANFALL — Tank-CD / Einlullen!" },
	{ match = "wutanfall",        cat = "tank",      urgency = 3, sound = "urgent",    scope = "any",   warn = "WUTANFALL — Tank-CD / Einlullen!" },
	{ match = "frenzy",           cat = "tank",      urgency = 3, sound = "urgent",    scope = "any",   warn = "RASEREI — Tank-CD / Einlullen!" },
	{ match = "raserei",          cat = "tank",      urgency = 3, sound = "urgent",    scope = "any",   warn = "RASEREI — Tank-CD / Einlullen!" },
	{ match = "magic reflection", cat = "special",   urgency = 3, sound = "urgent",    scope = "any",   warn = "ZAUBER STOPPEN: Magiereflexion!" },
	{ match = "attempts to run away", cat = "special", urgency = 2, sound = "important", scope = "emote", warn = "GEGNER FLIEHT — Verlangsamen / Stunnen!" },
	{ match = "versucht zu fliehen",  cat = "special", urgency = 2, sound = "important", scope = "emote", warn = "GEGNER FLIEHT — Verlangsamen / Stunnen!" },
}

local function GetPythonDBM()
	if _G.PluribusDB and _G.PluribusDB.GetDBM then
		local d = _G.PluribusDB:GetDBM()
		if type(d) == "table" and d.spellRules then return d end
	end
	if type(_G.PluribusDBMAbilitiesDB) == "table" and _G.PluribusDBMAbilitiesDB.spellRules then
		return _G.PluribusDBMAbilitiesDB
	end
	return nil
end

function PluribusHiveDBMData:BuildIndex(force)
	if self.indexed and not force then return end
	self.indexed = true

	self.RAIDS = {}
	self.RAID_ORDER = {}
	self.BOSS_BY_NAME = {}
	self.BOSS_BY_ID = {}
	self.GENERAL_ENEMY_SPELLS = {}
	self.SPELL_ID_RULES = {}
	self.matchCache = {}
	self._matchCacheCount = 0

	local py = GetPythonDBM()
	if py then
		self.sourceLabel = "Python DBMAbilities.lua (v" .. tostring(py.version or "2.3.0") .. ")"
		self.raidsReleased = py.raidsReleased == true
		self.raidsNotice = tostring(py.raidsNotice or self.raidsNotice)
		self.GENERAL_ENEMY_SPELLS = py.spellRules or {}
		self.SPELL_ID_RULES = py.spellIdRules or {}

		for _, gKey in ipairs(py.groupOrder or {}) do
			local grp = py.groups and py.groups[gKey]
			if grp then
				self.RAIDS[gKey] = grp
				table.insert(self.RAID_ORDER, gKey)
			end
		end
	else
		self.sourceLabel = "Minimal-Fallback (PluribusDB nicht geladen)"
		self.GENERAL_ENEMY_SPELLS = FALLBACK_RULES
		self.RAID_ORDER = { "allmobs" }
		self.RAIDS["allmobs"] = {
			key = "allmobs",
			name = "Alle Mobs (Fallback)",
			subtitle = "Bitte aktiviere PluribusDB für die vollständige Python-DBM-Datenbank!",
			bosses = {},
		}
	end

	for _, gKey in ipairs(self.RAID_ORDER) do
		local grp = self.RAIDS[gKey]
		if grp then
			for _, boss in ipairs(grp.bosses or {}) do
				boss.groupKey = gKey
				boss.groupName = grp.name
				self.BOSS_BY_ID[boss.id] = boss
				if gKey ~= "allmobs" and gKey ~= "pvp" then
					if boss.name and boss.name ~= "" then
						self.BOSS_BY_NAME[boss.name:lower()] = boss
					end
					for _, al in ipairs(boss.aliases or {}) do
						self.BOSS_BY_NAME[al:lower()] = boss
					end
				end
			end
		end
	end
end

function PluribusHiveDBMData:MatchGeneralEnemySpell(spellName, spellId, scope)
	if not self.indexed then self:BuildIndex() end
	-- 1. Direct O(1) Python-generated Spell-ID lookup
	local sid = tonumber(spellId)
	if sid and self.SPELL_ID_RULES and self.SPELL_ID_RULES[sid] then
		local r = self.SPELL_ID_RULES[sid]
		if not scope or not r.scope or r.scope == "any" or r.scope == scope then
			return r
		end
	end
	-- 2. Cached substring pattern match across Python-compiled EN+DE universal rules
	if type(spellName) ~= "string" or spellName == "" then return nil end
	local low = spellName:lower()
	local cacheKey = (scope or "any") .. ":" .. low
	local cache = self.matchCache
	if not cache then
		cache = {}
		self.matchCache = cache
		self._matchCacheCount = 0
	end
	local cached = cache[cacheKey]
	if cached ~= nil then
		return cached ~= false and cached or nil
	end
	local best = nil
	for _, entry in ipairs(self.GENERAL_ENEMY_SPELLS or {}) do
		local okScope = (not scope) or (not entry.scope) or (entry.scope == "any") or (entry.scope == scope)
		if okScope and entry.match and low:find(entry.match, 1, true) then
			if (not best) or ((entry.urgency or 1) > (best.urgency or 1)) or ((entry.urgency or 1) == (best.urgency or 1) and #entry.match > #best.match) then
				best = entry
			end
		end
	end
	if (self._matchCacheCount or 0) >= 1024 then
		local oldK = next(cache)
		if oldK ~= nil then
			cache[oldK] = nil
			self._matchCacheCount = self._matchCacheCount - 1
		end
	end
	cache[cacheKey] = best or false
	self._matchCacheCount = (self._matchCacheCount or 0) + 1
	return best
end

function PluribusHiveDBMData:FindBossByName(name)
	if not self.indexed then self:BuildIndex() end
	if type(name) ~= "string" or name == "" then return nil end
	local low = name:lower():gsub("^%s+", ""):gsub("%s+$", "")
	if self.BOSS_BY_NAME[low] then return self.BOSS_BY_NAME[low] end
	for key, boss in pairs(self.BOSS_BY_NAME) do
		if #key >= 4 and low:find(key, 1, true) then
			return boss
		end
	end
	return nil
end

return PluribusHiveDBMData
