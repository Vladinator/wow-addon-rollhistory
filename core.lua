local addonName = ... ---@type string

local _issecretvalue = issecretvalue

---@secret-guard value is-secret
---@param value any
---@return boolean
local function issecretvalue(value)
	return _issecretvalue and _issecretvalue(value) and true or false
end

---@param frame Frame
---@param event WowEvent
local function RegisterFrameEvent(frame, event)
	if C_EventUtils.IsEventValid(event) then
		frame:RegisterEvent(event)
	end
end

---@param text string
local function print(text, ...)
	DEFAULT_CHAT_FRAME:AddMessage(format(text, ...), 1, 1, 0)
end

-- toggled by the slash command, for the session
local debug = false

---@param text string
---@param arg1? any
---@param arg2? any
---@param arg3? any
---@param arg4? any
local function printDebug(text, arg1, arg2, arg3, arg4)
	if debug then
		arg1 = arg1 == nil and "nil" or tostring(arg1)
		arg2 = arg2 == nil and "" or tostring(arg2)
		arg3 = arg3 == nil and "" or tostring(arg3)
		arg4 = arg4 == nil and "" or tostring(arg4)
		print("%s: %s %s %s %s %s", addonName, text, arg1, arg2, arg3, arg4)
	end
end

---@generic T
---@param tbl T[]
---@param value T
---@return boolean
local function tablecontains(tbl, value)
	for k, v in pairs(tbl) do
		if v == value then
			return true
		end
	end
	return false
end

---@param fullName nosecret<string>
---@return string name
local function NormalizeName(fullName)
	local name, realm = strsplit("-", fullName, 2)
	if realm and (realm == "" or realm == GetNormalizedRealmName()) then
		return name
	end
	return fullName
end

---@param unit UnitToken
---@return string? name
local function GetFullUnitName(unit)
	local name, realm = UnitName(unit)
	if not name or issecretvalue(name) or issecretvalue(realm) then
		return
	end
	if realm and realm ~= "" then
		name = format("%s-%s", name, realm)
	end
	return NormalizeName(name)
end

---@param fullName string
---@return ClassFile? class
local function GetClassByName(fullName)
	local _, class = UnitClass(fullName)
	if class and not issecretvalue(class) then
		return class
	end
end

---@param itemLink? secret<string>
---@return string? itemKey
---@return number? itemID
local function GetItemKey(itemLink)
	if not itemLink or issecretvalue(itemLink) then
		return
	end
	local itemKey = itemLink:match("|H(item:[^|]+)|h")
	if not itemKey then
		return
	end
	return itemKey, tonumber(itemKey:match("^item:(%d+)"))
end

---@class AddOnFrame : Frame
local AddOn = CreateFrame("Frame")

---@class Rolls
local Rolls do

	---@alias RollChoiceType "need"|"greed"|"transmog"|"disenchant"|"pass"

	---@alias RollChoiceSource "chat"|"history"

	---@class RollChoice
	---@field public name string
	---@field public class? string
	---@field public type RollChoiceType
	---@field public offSpec? boolean
	---@field public source RollChoiceSource
	---@field public confirmed? boolean

	---@class Roll
	---@field public rollID number
	---@field public itemLink string
	---@field public itemKey string
	---@field public itemID? number
	---@field public expires number
	---@field public dropKey? string
	---@field public choices table<string, RollChoice>
	---@field public roster? table<string, string|false>

	Rolls = {}

	local GRACE_SECONDS = 15

	local rolls = {} ---@type table<number, Roll>
	local trackedCallbacks = {} ---@type (fun(roll: Roll))[]
	local changedCallbacks = {} ---@type (fun())[]

	---@type table<RollChoiceType, RollChoiceType>
	local choiceGroups = {
		need = "need",
		greed = "greed",
		transmog = "greed",
		disenchant = "greed",
		pass = "pass",
	}

	---@param callback fun(roll: Roll)
	function Rolls:OnTracked(callback)
		trackedCallbacks[#trackedCallbacks + 1] = callback
	end

	---@param callback fun()
	function Rolls:OnChanged(callback)
		changedCallbacks[#changedCallbacks + 1] = callback
	end

	function Rolls:Changed()
		for _, callback in ipairs(changedCallbacks) do
			callback()
		end
	end

	local function Prune()
		local now = GetTime()
		for rollID, roll in pairs(rolls) do
			if roll.expires < now then
				rolls[rollID] = nil
			end
		end
	end

	---@param rollID? number
	---@return Roll?
	function Rolls:Get(rollID)
		return rollID and rolls[rollID]
	end

	---@param rollID number
	---@param rollTime? number
	---@return Roll?
	function Rolls:Track(rollID, rollTime)
		Prune()
		local roll = rolls[rollID]
		if roll then
			return roll
		end
		local itemLink = GetLootRollItemLink(rollID)
		local itemKey, itemID = GetItemKey(itemLink)
		if not itemKey then
			return
		end
		rollTime = rollTime or GetLootRollTimeLeft(rollID) or 0
		---@type Roll
		roll = {
			rollID = rollID,
			itemLink = itemLink,
			itemKey = itemKey,
			itemID = itemID,
			expires = GetTime() + rollTime / 1000 + GRACE_SECONDS,
			choices = {},
		}
		rolls[rollID] = roll
		printDebug("Roll %d started for %s.", rollID, itemLink)
		for _, callback in ipairs(trackedCallbacks) do
			callback(roll)
		end
		self:Changed()
		return roll
	end

	---@param a Roll
	---@param b Roll
	local function SortByRollID(a, b)
		return a.rollID < b.rollID
	end

	---@param itemKey string
	---@param itemID? number
	---@return Roll[]
	function Rolls:GetByItem(itemKey, itemID)
		Prune()
		local exact = {} ---@type Roll[]
		local similar = {} ---@type Roll[]
		for _, roll in pairs(rolls) do
			if roll.itemKey == itemKey then
				exact[#exact + 1] = roll
			elseif itemID and roll.itemID == itemID then
				similar[#similar + 1] = roll
			end
		end
		local found = exact[1] and exact or similar
		table.sort(found, SortByRollID)
		return found
	end

	---@return Roll[]
	function Rolls:GetAll()
		Prune()
		local all = {} ---@type Roll[]
		for _, roll in pairs(rolls) do
			all[#all + 1] = roll
		end
		table.sort(all, SortByRollID)
		return all
	end

	---@param a RollChoiceType
	---@param b RollChoiceType
	---@return boolean
	function Rolls:IsSameButton(a, b)
		return choiceGroups[a] == choiceGroups[b]
	end

	---@param roll Roll
	---@param name string
	---@param choiceType RollChoiceType
	---@return boolean moved
	local function TakeGuessFromSibling(roll, name, choiceType)
		for _, sibling in pairs(rolls) do
			if sibling ~= roll and sibling.itemKey == roll.itemKey then
				local choice = sibling.choices[name]
				if choice and choice.source == "chat" and Rolls:IsSameButton(choice.type, choiceType) then
					sibling.choices[name] = nil
					printDebug("%s moved from roll %d to roll %d by the loot history.", name, sibling.rollID, roll.rollID)
					return true
				end
			end
		end
		return false
	end

	---@param roll Roll
	---@param name string
	---@param class? string
	---@param choiceType RollChoiceType
	---@param source RollChoiceSource
	---@param offSpec? boolean
	function Rolls:SetChoice(roll, name, class, choiceType, source, offSpec)
		local choice = roll.choices[name]
		local confirmed = source == "chat"
		if choice then
			if source == "chat" and choice.source == "history" then
				choice.confirmed = true
				return
			end
			if choice.source == source and choice.type == choiceType and choice.offSpec == offSpec then
				return
			end
			confirmed = true
		elseif source == "history" then
			confirmed = TakeGuessFromSibling(roll, name, choiceType)
		end
		---@type RollChoice
		roll.choices[name] = {
			name = name,
			class = class or (choice and choice.class) or GetClassByName(name),
			type = choiceType,
			offSpec = offSpec,
			source = source,
			confirmed = confirmed,
		}
		printDebug("%s picked %s on roll %d (%s).", name, choiceType, roll.rollID, source)
		self:Changed()
	end

	RegisterFrameEvent(AddOn, "START_LOOT_ROLL")

	---@param self AddOnFrame
	---@param event WowEvent
	---@param ... any
	AddOn:HookScript("OnEvent", function(self, event, ...)
		if event == "START_LOOT_ROLL" then
			local rollID, rollTime = ... ---@type number, number
			Rolls:Track(rollID, rollTime)
		end
	end)

end

---@class Chat
local Chat do

	---@class ChatMessageArgument
	---@field public index number
	---@field public kind "s"|"d"

	---@class ChatMessageFormat
	---@field public pattern string
	---@field public args ChatMessageArgument[]
	---@field public length number
	---@field public type RollChoiceType
	---@field public offSpec? boolean

	---@class ChatRollMessage
	---@field public time number
	---@field public id? number
	---@field public name string
	---@field public itemKey string
	---@field public itemID? number
	---@field public type RollChoiceType
	---@field public offSpec? boolean

	Chat = {}

	local PENDING_SECONDS = 5

	---@type { [1]: string, [2]: RollChoiceType, [3]: boolean? }[]
	local MESSAGES = {
		{ "LOOT_ROLL_NEED", "need" },
		{ "LOOT_ROLL_NEED_SELF", "need" },
		{ "LOOT_ROLL_NEED_SELF_OFF_SPEC", "need", true },
		{ "LOOT_ROLL_GREED", "greed" },
		{ "LOOT_ROLL_GREED_SELF", "greed" },
		{ "LOOT_ROLL_DISENCHANT", "disenchant" },
		{ "LOOT_ROLL_DISENCHANT_SELF", "disenchant" },
		{ "LOOT_ROLL_PASSED", "pass" },
		{ "LOOT_ROLL_PASSED_AUTO", "pass" },
		{ "LOOT_ROLL_PASSED_AUTO_FEMALE", "pass" },
		{ "LOOT_ROLL_PASSED_SELF", "pass" },
		{ "LOOT_ROLL_PASSED_SELF_AUTO", "pass" },
	}

	---@param text string
	---@return string
	local function EscapePattern(text)
		return (gsub(text, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
	end

	---@param text string
	---@return string pattern
	---@return ChatMessageArgument[] args
	local function CompileFormat(text)
		local parts = {} ---@type string[]
		local args = {} ---@type ChatMessageArgument[]
		local position = 1
		while true do
			local from, to, index, kind = text:find("%%(%d*)%$?([sd])", position)
			if not from or not to then
				break
			end
			parts[#parts + 1] = EscapePattern(strsub(text, position, from - 1))
			parts[#parts + 1] = kind == "d" and "(%-?%d+)" or "(.-)"
			args[#args + 1] = { index = tonumber(index) or (#args + 1), kind = kind }
			position = to + 1
		end
		parts[#parts + 1] = EscapePattern(strsub(text, position))
		return format("^%s$", table.concat(parts)), args
	end

	local formats = {} ---@type ChatMessageFormat[]

	for _, message in ipairs(MESSAGES) do
		local text = _G[message[1]] ---@type string?
		if type(text) == "string" then
			local pattern, args = CompileFormat(text)
			formats[#formats + 1] = {
				pattern = pattern,
				args = args,
				length = #text,
				type = message[2],
				offSpec = message[3],
			}
		end
	end

	---@param a ChatMessageFormat
	---@param b ChatMessageFormat
	table.sort(formats, function(a, b)
		return a.length > b.length
	end)

	---@param name string
	---@return string? name
	local function CleanName(name)
		name = name
			:gsub("|H.-|h(.-)|h", "%1")
			:gsub("|c%x%x%x%x%x%x%x%x", "")
			:gsub("|r", "")
			:trim()
		if name == "" or name:find("|", 1, true) then
			return
		end
		return name
	end

	---@param text string
	---@param messageFormat ChatMessageFormat
	---@return ChatRollMessage?
	local function ReadFormat(text, messageFormat)
		local captures = { text:match(messageFormat.pattern) }
		if not captures[1] then
			return
		end
		local args = messageFormat.args
		local values = {} ---@type table<number, string>
		local kinds = {} ---@type table<number, "s"|"d">
		for i = 1, #args do
			local arg = args[i]
			values[arg.index] = captures[i]
			kinds[arg.index] = arg.kind
		end
		local id ---@type number?
		local strings = {} ---@type string[]
		for index = 1, #args do
			local value = values[index]
			if value then
				if kinds[index] == "d" then
					id = id or tonumber(value)
				else
					strings[#strings + 1] = value
				end
			end
		end
		local name, itemLink ---@type string?, string?
		if #strings == 2 then
			name, itemLink = CleanName(strings[1]), strings[2]
			if not name then
				return
			end
			name = NormalizeName(name)
		elseif #strings == 1 then
			name, itemLink = NormalizeName(UnitName("player")), strings[1]
		else
			return
		end
		local itemKey, itemID = GetItemKey(itemLink)
		if not itemKey then
			return
		end
		---@type ChatRollMessage
		return {
			time = GetTime(),
			id = id,
			name = name,
			itemKey = itemKey,
			itemID = itemID,
			type = messageFormat.type,
			offSpec = messageFormat.offSpec,
		}
	end

	---@param text nosecret<string>
	---@return ChatRollMessage?
	function Chat:Read(text)
		for _, messageFormat in ipairs(formats) do
			local message = ReadFormat(text, messageFormat)
			if message then
				return message
			end
		end
	end

	---@param message ChatRollMessage
	---@return boolean handled
	local function Apply(message)
		local candidates = Rolls:GetByItem(message.itemKey, message.itemID)
		if not candidates[1] then
			return false
		end
		local name = message.name
		local byID = Rolls:Get(message.id)
		if byID and tablecontains(candidates, byID) then
			Rolls:SetChoice(byID, name, nil, message.type, "chat", message.offSpec)
			return true
		end
		for _, roll in ipairs(candidates) do
			local choice = roll.choices[name]
			if choice and choice.source == "history" and not choice.confirmed and Rolls:IsSameButton(choice.type, message.type) then
				choice.confirmed = true
				return true
			end
		end
		for _, roll in ipairs(candidates) do
			if not roll.choices[name] then
				Rolls:SetChoice(roll, name, nil, message.type, "chat", message.offSpec)
				return true
			end
		end
		return true
	end

	local pending = {} ---@type ChatRollMessage[]

	local function ApplyPending()
		local now = GetTime()
		for i = #pending, 1, -1 do
			local message = pending[i]
			if now - message.time > PENDING_SECONDS or Apply(message) then
				table.remove(pending, i)
			end
		end
	end

	Rolls:OnTracked(ApplyPending)

	RegisterFrameEvent(AddOn, "CHAT_MSG_LOOT")

	---@param self AddOnFrame
	---@param event WowEvent
	---@param ... any
	AddOn:HookScript("OnEvent", function(self, event, ...)
		if event ~= "CHAT_MSG_LOOT" then
			return
		end
		local text = ... ---@type secret<string>
		if issecretvalue(text) or type(text) ~= "string" then
			return
		end
		local message = Chat:Read(text)
		if not message then
			return
		end
		if not Apply(message) then
			printDebug("%s picked %s for an item with no roll yet.", message.name, message.type)
			pending[#pending + 1] = message
		end
	end)

end

---@class History
local History do

	History = {}

	function History:Sync() end

	if C_LootHistory and C_LootHistory.GetSortedDropsForEncounter then

		local RollState = Enum.EncounterLootDropRollState

		---@type table<Enum.EncounterLootDropRollState, RollChoiceType>
		local stateToChoice = {
			[RollState.NeedMainSpec] = "need",
			[RollState.NeedOffSpec] = "need",
			[RollState.Transmog] = "transmog",
			[RollState.Greed] = "greed",
			[RollState.Pass] = "pass",
			-- [RollState.NoRoll] = "pass",
		}

		local dropToRoll = {} ---@type table<string, number>

		---@param drop EncounterLootDropInfo & { lootListKey?: number }
		---@return number
		local function GetLootListKey(drop)
			return drop.lootListKey or drop.lootListID
		end

		---@param roll Roll
		---@param drop EncounterLootDropInfo
		local function ApplyDrop(roll, drop)
			local roster = {} ---@type table<string, string|false>
			for _, info in ipairs(drop.rollInfos) do
				local name = info.playerName
				if name and not issecretvalue(name) then
					name = NormalizeName(name)
					roster[name] = info.playerClass or false
					local choiceType = stateToChoice[info.state]
					if choiceType then
						Rolls:SetChoice(roll, name, info.playerClass, choiceType, "history", info.state == RollState.NeedOffSpec or nil)
					end
				end
			end
			if next(roster) then
				roll.roster = roster
				Rolls:Changed()
			end
		end

		---@param a EncounterLootDropInfo
		---@param b EncounterLootDropInfo
		local function SortByLootListKey(a, b)
			return GetLootListKey(a) < GetLootListKey(b)
		end

		---@param encounterID nosecret<number>
		local function SyncEncounter(encounterID)
			local drops = C_LootHistory.GetSortedDropsForEncounter(encounterID)
			if not drops then
				return
			end
			local unbound = {} ---@type table<string, EncounterLootDropInfo[]>
			for _, drop in ipairs(drops) do
				local dropKey = format("%d:%d", encounterID, GetLootListKey(drop))
				local rollID = dropToRoll[dropKey]
				if rollID then
					local roll = Rolls:Get(rollID)
					if roll then
						ApplyDrop(roll, drop)
					end
				elseif not drop.winner and not drop.allPassed then
					local itemKey = GetItemKey(drop.itemHyperlink)
					if itemKey then
						local list = unbound[itemKey]
						if not list then
							list = {}
							unbound[itemKey] = list
						end
						list[#list + 1] = drop
					end
				end
			end
			for itemKey, list in pairs(unbound) do
				table.sort(list, SortByLootListKey)
				local index = 0
				for _, roll in ipairs(Rolls:GetByItem(itemKey, tonumber(itemKey:match("^item:(%d+)")))) do
					if not roll.dropKey then
						index = index + 1
						local drop = list[index]
						if not drop then
							break
						end
						local dropKey = format("%d:%d", encounterID, GetLootListKey(drop))
						roll.dropKey = dropKey
						dropToRoll[dropKey] = roll.rollID
						printDebug("Roll %d is drop %s of the loot history.", roll.rollID, dropKey)
						ApplyDrop(roll, drop)
					end
				end
			end
		end

		function History:Sync()
			local latest ---@type EncounterLootInfo?
			for _, info in ipairs(C_LootHistory.GetAllEncounterInfos()) do
				if not latest or info.startTime > latest.startTime then
					latest = info
				end
			end
			if latest then
				SyncEncounter(latest.encounterID)
			end
		end

		RegisterFrameEvent(AddOn, "LOOT_HISTORY_UPDATE_DROP")
		RegisterFrameEvent(AddOn, "LOOT_HISTORY_CLEAR_HISTORY")

		---@param self AddOnFrame
		---@param event WowEvent
		---@param ... any
		AddOn:HookScript("OnEvent", function(self, event, ...)
			if event == "LOOT_HISTORY_UPDATE_DROP" then
				local encounterID = ... ---@type secret<number>
				if not issecretvalue(encounterID) then
					SyncEncounter(encounterID)
				end
			elseif event == "LOOT_HISTORY_CLEAR_HISTORY" then
				table.wipe(dropToRoll)
			end
		end)

	elseif C_LootHistory and C_LootHistory.GetItem then

		---@type table<number, RollChoiceType>
		local rollTypeToChoice = {
			[LOOT_ROLL_TYPE_NEED] = "need",
			[LOOT_ROLL_TYPE_GREED] = "greed",
			[LOOT_ROLL_TYPE_DISENCHANT] = "disenchant",
			[LOOT_ROLL_TYPE_PASS] = "pass",
		}

		function History:Sync()
			for itemIndex = 1, C_LootHistory.GetNumItems() do
				---@type number?, string?, number?
				local rollID, _, numPlayers = C_LootHistory.GetItem(itemIndex)
				local roll = Rolls:Get(rollID)
				if roll and numPlayers then
					local roster = {} ---@type table<string, ClassFile|false>
					for playerIndex = 1, numPlayers do
						---@type string?, ClassFile?, number?
						local name, class, rollType = C_LootHistory.GetPlayerInfo(itemIndex, playerIndex)
						if name then
							name = NormalizeName(name)
							roster[name] = class or false
							local choiceType = rollType and rollTypeToChoice[rollType]
							if choiceType then
								Rolls:SetChoice(roll, name, class, choiceType, "history")
							end
						end
					end
					if next(roster) then
						roll.roster = roster
						Rolls:Changed()
					end
				end
			end
		end

		RegisterFrameEvent(AddOn, "LOOT_HISTORY_FULL_UPDATE")
		RegisterFrameEvent(AddOn, "LOOT_HISTORY_ROLL_CHANGED")
		RegisterFrameEvent(AddOn, "LOOT_HISTORY_ROLL_COMPLETE")
		RegisterFrameEvent(AddOn, "LOOT_HISTORY_AUTO_SHOW")

		---@param self AddOnFrame
		---@param event WowEvent
		---@param ... any
		AddOn:HookScript("OnEvent", function(self, event, ...)
			if event == "LOOT_HISTORY_FULL_UPDATE"
				or event == "LOOT_HISTORY_ROLL_CHANGED"
				or event == "LOOT_HISTORY_ROLL_COMPLETE"
				or event == "LOOT_HISTORY_AUTO_SHOW" then
				History:Sync()
			end
		end)

	end

	Rolls:OnTracked(function()
		History:Sync()
	end)

end

---@class Display
local Display do

	---@class RollFrameButton : Button
	---@field public tooltipText? string

	---@class RollFrameButtons
	---@field public NeedButton? RollFrameButton
	---@field public GreedButton? RollFrameButton
	---@field public TransmogButton? RollFrameButton
	---@field public PassButton? RollFrameButton

	---@class RollFrame : Frame, RollFrameButtons
	---@field public rollID? number
	---@field public LootButtonContainer? RollFrameButtons

	---@class RollFrameButtonInfo
	---@field public frame RollFrame
	---@field public text FontString
	---@field public types RollChoiceType[]

	Display = {}

	---@type table<keyof RollFrameButtons, RollChoiceType[]>
	local BUTTON_TYPES = {
		NeedButton = { "need" },
		GreedButton = { "greed", "transmog", "disenchant" },
		TransmogButton = { "transmog", "greed", "disenchant" },
		PassButton = { "pass" },
	}

	---@type table<RollChoiceType, string>
	local TYPE_LABELS = {
		need = NEED or "Need",
		greed = GREED or "Greed",
		transmog = TRANSMOGRIFICATION or "Transmogrification",
		disenchant = ROLL_DISENCHANT or "Disenchant",
		pass = PASS or "Pass",
	}

	local OFF_SPEC_FORMAT = LOOT_HISTORY_OFF_SPEC_FMT or "%s |cnDISABLED_FONT_COLOR:(Off-Spec)|r"
	local WAITING_ON = LOOT_HISTORY_WAITING_ON or "Waiting on: "
	local DELIMITER = LOOT_HISTORY_PLAYER_DELIMITER or ", "

	local buttons = {} ---@type table<RollFrameButton, RollFrameButtonInfo>
	local frames = {} ---@type table<RollFrame, boolean>

	---@param name string
	---@param class? string|false
	---@return string
	local function ColorName(name, class)
		local color = class and (CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS)[class]
		if color and color.colorStr then
			return format("|c%s%s|r", color.colorStr, name)
		end
		return name
	end

	---@return table<string, string|false>
	local function GetGroupRoster()
		local roster = {} ---@type table<string, ClassFile|false>
		---@param unit string
		local function Add(unit)
			local name = GetFullUnitName(unit)
			if not name then
				return
			end
			local _, class = UnitClass(unit)
			roster[name] = not issecretvalue(class) and class or false
		end
		Add("player")
		local prefix = IsInRaid() and "raid" or "party"
		for i = 1, GetNumGroupMembers() do
			Add(format("%s%d", prefix, i))
		end
		return roster
	end

	---@param roll Roll
	---@param choiceType RollChoiceType
	---@return RollChoice[]
	local function GetChoices(roll, choiceType)
		local choices = {} ---@type RollChoice[]
		for _, choice in pairs(roll.choices) do
			if choice.type == choiceType then
				choices[#choices + 1] = choice
			end
		end
		---@param a RollChoice
		---@param b RollChoice
		table.sort(choices, function(a, b)
			return a.name < b.name
		end)
		return choices
	end

	---@param roll Roll
	---@return string? text
	local function GetWaitingText(roll)
		local roster = roll.roster or GetGroupRoster()
		local names = {} ---@type string[]
		for name in pairs(roster) do
			if not roll.choices[name] then
				names[#names + 1] = name
			end
		end
		if not names[1] then
			return
		end
		table.sort(names)
		for i, name in ipairs(names) do
			names[i] = ColorName(name, roster[name])
		end
		return format("%s%s", WAITING_ON, table.concat(names, DELIMITER))
	end

	---@param button RollFrameButton
	---@return Roll?
	local function GetRoll(button)
		local info = buttons[button]
		local frame = info.frame
		if not frame:IsShown() then
			return
		end
		local rollID = frame.rollID
		if not rollID or issecretvalue(rollID) then
			return
		end
		return Rolls:Get(rollID) or Rolls:Track(rollID)
	end

	---@param button RollFrameButton
	local function OnEnter(button)
		local roll = GetRoll(button)
		if not roll then
			return
		end
		local info = buttons[button]
		local lines = {} ---@type { [1]: string, [2]: boolean }[]
		for i, choiceType in ipairs(info.types) do
			local choices = GetChoices(roll, choiceType)
			if choices[1] then
				local names = {} ---@type string[]
				for j, choice in ipairs(choices) do
					local name = ColorName(choice.name, choice.class)
					names[j] = choice.offSpec and format(OFF_SPEC_FORMAT, name) or name
				end
				if i > 1 then
					lines[#lines + 1] = { format("%s (%d)", TYPE_LABELS[choiceType], #choices), true }
				end
				lines[#lines + 1] = { table.concat(names, DELIMITER), false }
			end
		end
		local waiting = GetWaitingText(roll)
		if not lines[1] and not waiting then
			return
		end
		if GameTooltip:GetOwner() ~= button or not GameTooltip:IsShown() then
			GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
			GameTooltip:AddLine(button.tooltipText or TYPE_LABELS[info.types[1]], 1, 1, 1, false)
		end
		for _, line in ipairs(lines) do
			if line[2] then
				GameTooltip:AddLine(line[1], nil, nil, nil, true)
			else
				GameTooltip:AddLine(line[1], 1, 1, 1, true)
			end
		end
		if waiting then
			if lines[1] then
				GameTooltip:AddLine(" ")
			end
			GameTooltip:AddLine(waiting, nil, nil, nil, true)
		end
		GameTooltip:Show()
	end

	---@param button RollFrameButton
	local function OnLeave(button)
		if GameTooltip:GetOwner() == button then
			GameTooltip:Hide()
		end
	end

	---@param button RollFrameButton
	local function UpdateButton(button)
		local info = buttons[button]
		local roll = GetRoll(button)
		local count = 0
		if roll then
			for _, choice in pairs(roll.choices) do
				if tablecontains(info.types, choice.type) then
					count = count + 1
				end
			end
		end
		info.text:SetText(count > 0 and tostring(count) or "")
		if roll and GameTooltip:IsShown() and GameTooltip:GetOwner() == button then
			local onEnter = button:GetScript("OnEnter")
			if onEnter then
				onEnter(button)
			end
		end
	end

	local refreshRequested = false

	function Display:RequestRefresh()
		if refreshRequested then
			return
		end
		refreshRequested = true
		C_Timer.After(0, function()
			refreshRequested = false
			self:Refresh()
		end)
	end

	---@param frame RollFrame
	function Display:Attach(frame)
		if frames[frame] then
			return
		end
		frames[frame] = true
		local container = frame.LootButtonContainer or frame
		for key, types in pairs(BUTTON_TYPES) do
			local button = container[key] ---@type RollFrameButton?
			if button then
				local text = button:CreateFontString(nil, "OVERLAY")
				text:SetFont(STANDARD_TEXT_FONT, 16, "THICKOUTLINE")
				text:SetPoint("CENTER")
				text:SetIgnoreParentAlpha(true)
				buttons[button] = { frame = frame, text = text, types = types }
				button:HookScript("OnEnter", OnEnter)
				button:HookScript("OnLeave", OnLeave)
			end
		end
		frame:HookScript("OnShow", function()
			self:Refresh()
		end)
	end

	function Display:Refresh()
		local index = 1
		while true do
			local frame = _G[format("GroupLootFrame%d", index)] ---@type RollFrame?
			if not frame then
				break
			end
			self:Attach(frame)
			index = index + 1
		end
		for button in pairs(buttons) do
			UpdateButton(button)
		end
	end

	Rolls:OnChanged(function()
		Display:RequestRefresh()
	end)

	if GroupLootFrame_SetupItemDisplay then
		---@param frame RollFrame
		hooksecurefunc("GroupLootFrame_SetupItemDisplay", function(frame)
			Display:Attach(frame)
			Display:RequestRefresh()
		end)
	end

	RegisterFrameEvent(AddOn, "PLAYER_ENTERING_WORLD")
	RegisterFrameEvent(AddOn, "CANCEL_LOOT_ROLL")
	RegisterFrameEvent(AddOn, "CANCEL_ALL_LOOT_ROLLS")

	---@param self AddOnFrame
	---@param event WowEvent
	---@param ... any
	AddOn:HookScript("OnEvent", function(self, event, ...)
		if event == "PLAYER_ENTERING_WORLD"
			or event == "CANCEL_LOOT_ROLL"
			or event == "CANCEL_ALL_LOOT_ROLLS" then
			Display:RequestRefresh()
		end
	end)

end

_G[format("SLASH_%s1", addonName)] = "/rollhistory"

---@param message string?
SlashCmdList[addonName] = function(message)
	---@type "debug"|"rolls"?
	local command = (message or ""):lower():match("^%s*(%S+)")
	if command == "debug" then
		debug = not debug
		print("%s debug %s.", addonName, debug and "enabled" or "disabled")
		return
	elseif command == "rolls" then
		local rolls = Rolls:GetAll()
		print("%s has %d rolls.", addonName, #rolls)
		for _, roll in ipairs(rolls) do
			local choices = {} ---@type string[]
			for name, choice in pairs(roll.choices) do
				choices[#choices + 1] = format("%s %s (%s)", name, choice.type, choice.source)
			end
			table.sort(choices)
			print("    |cffFFFFFF%d|r %s %s: %s", roll.rollID, roll.itemLink, roll.dropKey and format("(drop %s)", roll.dropKey) or "", table.concat(choices, ", "))
		end
		return
	end
	print("%s commands:", addonName)
	print("    |cffFFFFFFdebug|r (|cffFFFFFF%s|r) Show what data is being processed during rolls, just for this session.", tostring(debug))
	print("    |cffFFFFFFrolls|r List all rolls and their votes.")
end
