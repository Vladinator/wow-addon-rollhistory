---@meta

---The chat window that messages go to.
---@type MessageFrame
DEFAULT_CHAT_FRAME = nil

---The slash commands, by the name an addon gives its command.
---@type table<string, fun(message: string?)>
SlashCmdList = {}

---The class colors an addon may replace the ones of the game with.
---@type table<string, ColorMixin|{ colorStr: string }>?
CUSTOM_CLASS_COLORS = {}

---The class colors of the game.
---@type table<string, ColorMixin|{ colorStr: string }>
RAID_CLASS_COLORS = {}

---The font of the game for the language it is in.
---@type string
STANDARD_TEXT_FONT = nil

--
-- MARK: Roll frames
--

---Sets up a roll frame for its roll, where the game has the gamepad roll frames.
---@type (fun(frame: Frame): boolean)?
GroupLootFrame_SetupItemDisplay = nil

---The kinds of roll of the loot history that is by roll.
---@type number
LOOT_ROLL_TYPE_PASS = 0
---@type number
LOOT_ROLL_TYPE_NEED = 1
---@type number
LOOT_ROLL_TYPE_GREED = 2
---@type number
LOOT_ROLL_TYPE_DISENCHANT = 3

--
-- MARK: Global strings
--

---@type string?
NEED = nil
---@type string?
GREED = nil
---@type string?
PASS = nil
---@type string?
TRANSMOGRIFICATION = nil
---@type string?
ROLL_DISENCHANT = nil
---@type string?
LOOT_HISTORY_OFF_SPEC_FMT = nil
---@type string?
LOOT_HISTORY_WAITING_ON = nil
---@type string?
LOOT_HISTORY_PLAYER_DELIMITER = nil
