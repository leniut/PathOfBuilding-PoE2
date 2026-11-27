-- Path of Building
--
-- Builds the source breakdown for the Armour and Energy Shield comparison views.
--
local calcsHelpers = LoadModule("Classes/CompareCalcsHelpers")
local t_insert = table.insert
local t_sort = table.sort

local M = { }

local defenceOptions = {
	Armour = {
		outputName = "Armour",
		modNames = { "Armour", "ArmourAndEvasion", "Defences" },
	},
	EnergyShield = {
		outputName = "EnergyShield",
		modNames = { "EnergyShield", "Defences" },
	},
}
local gearSlotOrder = {
	["Body Armour"] = 1,
	["Weapon 2"] = 2,
	["Weapon 3"] = 3,
	["Helmet"] = 4,
	["Gloves"] = 5,
	["Boots"] = 6,
}

local function normaliseName(name)
	return StripEscapes(name or "")
end

local function getItemSource(source, build)
	local itemId, slot = source:match("^Item:(%d+):(.+)$")
	local item = itemId and build.itemsTab and build.itemsTab.items[tonumber(itemId)]
	if item and item.base and item.base.flask then
		local baseName = normaliseName(item.baseName or "Flask")
		return "flask:" .. baseName:lower(), baseName, "flask", 20
	end
	local label = item and normaliseName(item.name) or slot or "Item"
	local kind = slot and slot:match("^Flask") and "flask" or (slot or "item"):lower()
	if slot == "Weapon 2" or slot == "Weapon 3" then
		kind = "shield / off-hand"
	end
	return "item:" .. (slot or source), label, kind, gearSlotOrder[slot] or 20
end

local function getSourceInfo(build, mod)
	local source = mod.source or "Global"
	if source:match("^Item:") then
		return getItemSource(source, build)
	elseif source:match("^Tree:") then
		return "tree", "Passive tree", "passive tree", 1
	elseif source:match("^Skill:") then
		local skillId = source:match("^Skill:(.+)$")
		local skill = skillId and build.data and build.data.skills[skillId]
		local label = skill and skill.name or skillId or "Skill"
		return "skill:" .. label:lower(), normaliseName(label), "skill / aura", 10, skillId
	elseif source:match("^Config:") then
		return "config:" .. source, source:match("^Config:(.+)$") or "Configuration", "configuration", 30
	elseif source == "Custom" or source:match("^Custom:") then
		local group = source:match("^Custom:(.+)$") or "Default"
		return "custom:" .. group, group == "Default" and "Custom modifiers" or group, "configuration", 30
	end
	return "other:" .. source, source, "global", 30
end

local function getDetailInfo(build, mod)
	local source = mod.source or "Global"
	local modName = mod.name or "Modifier"
	local modType = mod.type or ""
	local keySource = source
	local label = "Direct " .. modName
	local kind = "PoB modifier"
	if source:match("^Item:") then
		local itemId, slot = source:match("^Item:(%d+):(.+)$")
		local item = itemId and build.itemsTab and build.itemsTab.items[tonumber(itemId)]
		if item and item.base and item.base.flask then
			local baseName = normaliseName(item.baseName or "Flask")
			keySource = "Flask:" .. baseName
			label = baseName
		else
			label = item and normaliseName(item.name) or slot or "Item"
			keySource = "Item:" .. (slot or source) .. ":" .. label
		end
		kind = "item modifier"
	elseif source:match("^Tree:") then
		local name = calcsHelpers.ResolveSourceName(mod, build)
		label = name ~= "" and name or source
		kind = "passive tree"
	elseif source:match("^Skill:") then
		local skillId = source:match("^Skill:(.+)$")
		local skill = skillId and build.data and build.data.skills[skillId]
		label = skill and skill.name or skillId or "Skill"
		kind = "skill modifier"
	end
	return keySource .. "|" .. modName .. "|" .. modType, label, kind
end

local function newState(actor, options)
	return {
		flat = { order = { }, map = { } },
		inc = { order = { }, map = { } },
		more = { order = { }, map = { } },
		total = { order = { }, map = { } },
		finalValue = actor and actor.output and actor.output[options.outputName] or 0,
	}
end

local function addGroup(stage, key, label, kind, order, value, detail, skillId)
	local entry = stage.map[key]
	if not entry then
		entry = { key = key, label = label, kind = kind, order = order or 30, value = 0, values = { }, details = { } }
		stage.map[key] = entry
		t_insert(stage.order, entry)
	end
	entry.skillId = entry.skillId or skillId
	entry.value = entry.value + value
	t_insert(entry.values, value)
	if detail then
		t_insert(entry.details, detail)
	end
end

local function collectGearBases(stage, actor, gear)
	for slot, base in pairs(gear) do
		if base ~= 0 then
			local item = actor.itemList[slot]
			local label = item and normaliseName(item.name) or slot
			local key = "gear:" .. slot
			addGroup(stage, key, slot, "equipment", gearSlotOrder[slot] or 15, base, {
				key = key .. ":" .. label,
				label = label,
				kind = "equipped item",
				value = base,
			})
		end
	end
end

local function sumGroups(stage)
	local total = 0
	for _, entry in ipairs(stage.order) do
		total = total + entry.value
	end
	return total
end

local function collectConversions(stage, breakdown, comparison)
	for _, entry in ipairs(breakdown.slots) do
		if entry.sourceName and entry.base ~= 0 then
			local name = entry.sourceName:gsub(" conversion$", ""):gsub("EnergyShield", "Energy Shield")
			addGroup(stage, "conversion:" .. name, name, "conversion / gain", 25, entry.base, {
				key = entry.source,
				label = entry.source,
				kind = "base contribution",
				value = entry.base,
			})
		end
	end
	-- Some changes to the base (e.g. a stat converted away or an override)
	-- are not recorded as an incoming conversion in the Calcs breakdown.
	local adjustment = comparison.base - sumGroups(stage)
	if math.abs(adjustment) > 0.001 then
		addGroup(stage, "adjusted-base", "Base adjustment", "conversion / override", 35, adjustment)
	end
end

local function collectModifierGroups(stage, build, actor, modType, names)
	if not actor or not actor.modDB then return end
	for _, row in ipairs(actor.modDB:Tabulate(modType, nil, unpack(names))) do
		local key, label, kind, order, skillId = getSourceInfo(build, row.mod)
		local detailKey, detailLabel, detailKind = getDetailInfo(build, row.mod)
		addGroup(stage, key, label, kind, order, row.value, {
			key = detailKey,
			label = detailLabel,
			kind = detailKind,
			value = row.value,
		}, skillId)
	end
end

local function sortGroups(groups)
	t_sort(groups.order, function(a, b)
		if a.order == b.order then
			return a.label == b.label and a.key < b.key or a.label < b.label
		end
		return a.order < b.order
	end)
end

local function collectDefenceState(build, actor, options)
	local state = newState(actor, options)
	local breakdown = actor.breakdown and actor.breakdown[options.outputName]
	local comparison = breakdown and breakdown.comparison
	if comparison then
		collectGearBases(state.flat, actor, comparison.gear)
	end
	collectModifierGroups(state.flat, build, actor, "BASE", options.modNames)
	collectModifierGroups(state.inc, build, actor, "INC", options.modNames)
	collectModifierGroups(state.more, build, actor, "MORE", options.modNames)
	collectModifierGroups(state.total, build, actor, "BASE", { options.outputName .. "Total" })
	if comparison then
		collectConversions(state.flat, breakdown, comparison)
		local totalAdjustment = comparison.unscaledTotal - sumGroups(state.total)
		if math.abs(totalAdjustment) > 0.001 then
			addGroup(state.total, "adjusted-total", "Unscaled total adjustment", "conversion", 35, totalAdjustment)
		end
	end
	sortGroups(state.flat)
	sortGroups(state.inc)
	sortGroups(state.more)
	sortGroups(state.total)
	return state
end

local function appendUnionKeys(dest, known, first, second)
	for _, entry in ipairs(first.order) do
		if not known[entry.key] then
			known[entry.key] = true
			t_insert(dest, entry.key)
		end
	end
	for _, entry in ipairs(second.order) do
		if not known[entry.key] then
			known[entry.key] = true
			t_insert(dest, entry.key)
		end
	end
end

local function chooseMeta(primary, compare, key)
	return primary.map[key] or compare.map[key] or { label = "Unknown", kind = "global" }
end

local function combineValues(phase, current, value)
	if phase == "more" then
		return ((1 + current / 100) * (1 + value / 100) - 1) * 100
	end
	return current + value
end

local gemLevelNames = {
	GemLevel = "Gem level from gem",
	GemItemLevel = "Gem levels from items",
	GemSupportLevel = "Gem levels from supports",
}

local gemQualityNames = {
	GemQuality = "Gem quality from gem",
	GemItemQuality = "Gem quality from items",
	GemSupportQuality = "Gem quality from supports",
}

local auraEffectNames = {
	"AuraEffect", "BuffEffect", "BuffEffectOnSelf", "AuraEffectOnSelf", "AuraBuffEffect", "SkillAuraEffectOnSelf",
}

local function findActiveSkill(actor, skillId)
	for _, activeSkill in ipairs(actor and actor.activeSkillList or { }) do
		local grantedEffect = activeSkill.activeEffect and activeSkill.activeEffect.grantedEffect
		if grantedEffect and grantedEffect.id == skillId then
			return activeSkill
		end
	end
end

local function appendDetail(details, detailMap, detail)
	local existing = detailMap[detail.key]
	if existing then
		existing.value = combineValues(detail.phase, existing.value, detail.value)
		return
	end
	detailMap[detail.key] = detail
	t_insert(details, detail)
end

local function collectSkillDetails(build, actor, entry)
	if not entry or not entry.skillId then return { } end
	local activeSkill = findActiveSkill(actor, entry.skillId)
	if not activeSkill or not activeSkill.skillModList then return { } end

	local details, detailMap = { }, { }
	local modStore = activeSkill.skillModList
	local cfg = activeSkill.skillCfg
	local function appendModifierDetails(names, labelMap, phase, prefix)
		for _, row in ipairs(modStore:Tabulate("BASE", cfg, unpack(names))) do
			local detailKey, sourceLabel = getDetailInfo(build, row.mod)
			local label = (labelMap[row.mod.name] or prefix) .. " - " .. sourceLabel
			appendDetail(details, detailMap, {
				key = "skill-input:" .. entry.skillId .. ":" .. detailKey,
				label = label,
				kind = "skill input",
				value = row.value,
				phase = phase,
			})
		end
	end

	appendModifierDetails({ "GemLevel", "GemItemLevel", "GemSupportLevel" }, gemLevelNames, "level", "Gem level")
	appendModifierDetails({ "GemQuality", "GemItemQuality", "GemSupportQuality" }, gemQualityNames, "quality", "Gem quality")

	for _, row in ipairs(modStore:Tabulate("INC", cfg, unpack(auraEffectNames))) do
		local detailKey, sourceLabel = getDetailInfo(build, row.mod)
		appendDetail(details, detailMap, {
			key = "skill-aura-effect:" .. entry.skillId .. ":" .. detailKey,
			label = "Aura/buff effect - " .. sourceLabel,
			kind = "skill input",
			value = row.value,
			phase = "inc",
		})
	end
	for _, row in ipairs(modStore:Tabulate("MORE", cfg, unpack(auraEffectNames))) do
		local detailKey, sourceLabel = getDetailInfo(build, row.mod)
		appendDetail(details, detailMap, {
			key = "skill-aura-effect:" .. entry.skillId .. ":" .. detailKey,
			label = "Aura/buff effect - " .. sourceLabel,
			kind = "skill input",
			value = row.value,
			phase = "more",
		})
	end

	local function addFinalInput(name, sourceNames, phase, fallback)
		local total = fallback
		if modStore.Sum then
			total = 0
			for _, sourceName in ipairs(sourceNames) do
				total = total + (modStore:Sum("BASE", cfg, sourceName) or 0)
			end
		end
		if total and total ~= 0 then
			appendDetail(details, detailMap, {
				key = "skill-final:" .. entry.skillId .. ":" .. name,
				label = name,
				kind = "skill input total",
				value = total,
				phase = phase,
			})
		end
	end

	local activeEffect = activeSkill.activeEffect or { }
	addFinalInput("Final gem level", { "GemLevel", "GemItemLevel", "GemSupportLevel" }, "level", activeEffect.level)
	addFinalInput("Final gem quality", { "GemQuality", "GemItemQuality", "GemSupportQuality" }, "quality", activeEffect.quality)
	return details
end

local function buildDetails(primaryBuild, primaryActor, primaryEntry, compareBuild, compareActor, compareEntry, parentPhase)
	local primaryDetails = collectSkillDetails(primaryBuild, primaryActor, primaryEntry)
	local compareDetails = collectSkillDetails(compareBuild, compareActor, compareEntry)
	local details, known = { }, { }
	local function addSide(side, isPrimary)
		for _, detail in ipairs(side) do
			local row = known[detail.key]
			if not row then
				row = { key = detail.key, label = detail.label, kind = detail.kind, phase = detail.phase or parentPhase, primaryValue = 0, compareValue = 0 }
				known[detail.key] = row
				t_insert(details, row)
			end
			local field = isPrimary and "primaryValue" or "compareValue"
			row[field] = combineValues(row.phase, row[field], detail.value)
		end
	end
	addSide(primaryDetails, true)
	addSide(compareDetails, false)
	addSide(primaryEntry and primaryEntry.details or { }, true)
	addSide(compareEntry and compareEntry.details or { }, false)
	return details
end

-- Compare sources in calculation order and end with the calculator's final values.
function M.BuildRows(defenceName, primaryBuild, primaryActor, compareBuild, compareActor)
	local options = defenceOptions[defenceName]
	local primary = collectDefenceState(primaryBuild, primaryActor, options)
	local compare = collectDefenceState(compareBuild, compareActor, options)
	local rows = { }
	local primaryTotal, compareTotal = 0, 0

	local function addRow(phase, key, primaryValue, compareValue)
		local meta = chooseMeta(primary[phase], compare[phase], key)
		local primaryEntry = primary[phase].map[key]
		local compareEntry = compare[phase].map[key]
		t_insert(rows, {
			key = phase .. ":" .. key,
			phase = phase,
			label = meta.label,
			kind = meta.kind,
			primaryValue = primaryValue or 0,
			compareValue = compareValue or 0,
			details = buildDetails(primaryBuild, primaryActor, primaryEntry, compareBuild, compareActor, compareEntry, phase),
		})
	end

	local keys, known = { }, { }
	appendUnionKeys(keys, known, primary.flat, compare.flat)
	for _, key in ipairs(keys) do
		local pValue = primary.flat.map[key] and primary.flat.map[key].value or 0
		local cValue = compare.flat.map[key] and compare.flat.map[key].value or 0
		primaryTotal = primaryTotal + pValue
		compareTotal = compareTotal + cValue
		addRow("flat", key, pValue, cValue)
		rows[#rows].primaryTotal = primaryTotal
		rows[#rows].compareTotal = compareTotal
	end

	keys, known = { }, { }
	appendUnionKeys(keys, known, primary.inc, compare.inc)
	local primaryInc, compareInc = 0, 0
	local primaryFlat, compareFlat = primaryTotal, compareTotal
	for _, key in ipairs(keys) do
		local pValue = primary.inc.map[key] and primary.inc.map[key].value or 0
		local cValue = compare.inc.map[key] and compare.inc.map[key].value or 0
		primaryInc = primaryInc + pValue
		compareInc = compareInc + cValue
		primaryTotal = primaryFlat * (1 + primaryInc / 100)
		compareTotal = compareFlat * (1 + compareInc / 100)
		addRow("inc", key, pValue, cValue)
		rows[#rows].primaryTotal = primaryTotal
		rows[#rows].compareTotal = compareTotal
	end

	keys, known = { }, { }
	appendUnionKeys(keys, known, primary.more, compare.more)
	for _, key in ipairs(keys) do
		local pEntry = primary.more.map[key]
		local cEntry = compare.more.map[key]
		local pFactor, cFactor = 1, 1
		for _, value in ipairs(pEntry and pEntry.values or { }) do pFactor = pFactor * (1 + value / 100) end
		for _, value in ipairs(cEntry and cEntry.values or { }) do cFactor = cFactor * (1 + value / 100) end
		primaryTotal = primaryTotal * pFactor
		compareTotal = compareTotal * cFactor
		addRow("more", key, (pFactor - 1) * 100, (cFactor - 1) * 100)
		rows[#rows].primaryTotal = primaryTotal
		rows[#rows].compareTotal = compareTotal
	end

	keys, known = { }, { }
	appendUnionKeys(keys, known, primary.total, compare.total)
	for _, key in ipairs(keys) do
		local pValue = primary.total.map[key] and primary.total.map[key].value or 0
		local cValue = compare.total.map[key] and compare.total.map[key].value or 0
		primaryTotal = primaryTotal + pValue
		compareTotal = compareTotal + cValue
		addRow("total", key, pValue, cValue)
		rows[#rows].primaryTotal = primaryTotal
		rows[#rows].compareTotal = compareTotal
	end

	local primaryAdjustment = primary.finalValue - primaryTotal
	local compareAdjustment = compare.finalValue - compareTotal
	if math.abs(primaryAdjustment) > 0.001 or math.abs(compareAdjustment) > 0.001 then
		t_insert(rows, {
			key = "final:adjustment",
			phase = "flat",
			label = "Calculator adjustment",
			kind = "slot modifiers, limits and rounding",
			primaryValue = primaryAdjustment,
			compareValue = compareAdjustment,
			primaryTotal = primary.finalValue,
			compareTotal = compare.finalValue,
		})
	end

	return rows, primary.finalValue, compare.finalValue
end

return M
