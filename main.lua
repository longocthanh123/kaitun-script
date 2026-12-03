local function deepCopy(value, seen)
    if type(value) ~= "table" then
        return value
    end

    seen = seen or {}
    if seen[value] then
        return seen[value]
    end

    local copy = {}
    seen[value] = copy
    for key, child in pairs(value) do
        copy[deepCopy(key, seen)] = deepCopy(child, seen)
    end

    return setmetatable(copy, getmetatable(value))
end

local function applyOverrides(base, overrides, seen)
    if type(base) ~= "table" or type(overrides) ~= "table" then
        return deepCopy(overrides)
    end

    seen = seen or {}
    if seen[overrides] then
        return seen[overrides]
    end
    seen[overrides] = base

    for key, value in pairs(overrides) do
        if type(value) == "table" and type(base[key]) == "table" then
            applyOverrides(base[key], value, seen)
        else
            base[key] = deepCopy(value)
        end
    end

    return base
end

local logOnceKeys = {}
local function LogOnce(key, message)
    if logOnceKeys[key] then
        return
    end
    logOnceKeys[key] = true

    local output = warn or print
    if type(output) == "function" then
        output("[Kaitun] " .. tostring(message))
    end
end

local function safeLoopDelay(value, fallback)
    local delay = tonumber(value)
    if not delay or delay ~= delay or delay == math.huge or delay == -math.huge then
        delay = fallback
    end
    return math.max(0.05, delay)
end

local DefaultConfig = {
    LoopDelay = 0.25,
    Tasks = {
        FarmLevel = { Enabled = false },
        BuyItems = { Enabled = false },
        GrindItems = { Enabled = false },
        FarmRaceV4 = { Enabled = false },
        SeaEventsItems = { Enabled = false },
        TrainStyles = { Enabled = false },
        UpgradeStyleV2 = { Enabled = false },
    },
    RaceV4Config = {
        Enabled = false,
        Handler = nil, -- [CHƯA NỐI] Cần handler đã được xác minh trong file nền.
    },
    SeaEventsConfig = {
        Enabled = false,
        Handler = nil, -- [CHƯA NỐI] Cần handler đã được xác minh trong file nền.
    },
    Handlers = {
        FarmLevel = nil,
        BuyItems = nil,
        GrindItems = nil,
        FarmRaceV4 = nil,
        SeaEventsItems = nil,
        TrainStyles = nil,
        UpgradeStyleV2 = nil,
    },
    StyleRequirements = {},
}

local TaskOrder = {
    "FarmLevel",
    "BuyItems",
    "GrindItems",
    "FarmRaceV4",
    "SeaEventsItems",
    "TrainStyles",
    "UpgradeStyleV2",
}

local Config = applyOverrides(deepCopy(DefaultConfig), {})
Config.LoopDelay = safeLoopDelay(Config.LoopDelay, DefaultConfig.LoopDelay)
local RaceV4Config = Config.RaceV4Config
local SeaEventsConfig = Config.SeaEventsConfig

local GameAdapter = {}

function GameAdapter.getAliveCharacter(character)
    local ok, result, humanoidResult, rootPartResult = pcall(function()
        if character == nil then
            local players = game:GetService("Players")
            local localPlayer = players and players.LocalPlayer
            character = localPlayer and localPlayer.Character
        end

        if not character then
            return nil
        end

        local humanoid = character:FindFirstChildOfClass("Humanoid")
        local rootPart = character:FindFirstChild("HumanoidRootPart")
        if not humanoid or humanoid.Health <= 0 or not rootPart then
            return nil
        end

        return character, humanoid, rootPart
    end)

    if not ok then
        LogOnce("adapter:getAliveCharacter", "[CẦN KIỂM CHỨNG GAME] Không thể lấy character sống: " .. tostring(result))
        return nil
    end

    return result, humanoidResult, rootPartResult
end

function GameAdapter.MoveToCFrame(targetCFrame)
    local aliveCharacter, _, rootPart = GameAdapter.getAliveCharacter()
    if not aliveCharacter then
        return false, "[CHƯA NỐI] Không có character đang sống."
    end

    local ok, err = pcall(function()
        if typeof(targetCFrame) ~= "CFrame" then
            error("targetCFrame phải là CFrame")
        end
        rootPart.CFrame = targetCFrame
    end)

    if not ok then
        LogOnce("adapter:MoveToCFrame", "[CẦN KIỂM CHỨNG GAME] MoveToCFrame thất bại: " .. tostring(err))
        return false, err
    end

    return true
end

function GameAdapter.findNearestEnemy(origin, candidates)
    if type(candidates) ~= "table" then
        return nil, "[CHƯA NỐI] Cần truyền danh sách enemy đã xác minh; không tự đoán đường dẫn game."
    end

    local ok, nearest, nearestDistance = pcall(function()
        local originPosition = origin
        if typeof(origin) == "CFrame" then
            originPosition = origin.Position
        elseif origin == nil then
            local _, _, rootPart = GameAdapter.getAliveCharacter()
            originPosition = rootPart and rootPart.Position
        end

        if not originPosition then
            return nil, nil
        end

        local selected, selectedDistance
        for _, candidate in pairs(candidates) do
            local character, humanoid, rootPart = GameAdapter.getAliveCharacter(candidate)
            if character and humanoid and rootPart then
                local distance = (rootPart.Position - originPosition).Magnitude
                if not selectedDistance or distance < selectedDistance then
                    selected = character
                    selectedDistance = distance
                end
            end
        end

        return selected, selectedDistance
    end)

    if not ok then
        LogOnce("adapter:findNearestEnemy", "[CẦN KIỂM CHỨNG GAME] Tìm enemy thất bại: " .. tostring(nearest))
        return nil, tostring(nearest)
    end

    if not nearest then
        return nil, "[CHƯA NỐI] Không có enemy hợp lệ trong danh sách được truyền vào."
    end
    return nearest, nearestDistance
end

function GameAdapter.AttackEnemyStep(enemy)
    local handler = type(Config.Handlers) == "table" and Config.Handlers.AttackEnemyStep
    if type(handler) ~= "function" then
        LogOnce("adapter:AttackEnemyStep", "[CHƯA NỐI] AttackEnemyStep cần handler đã xác minh; không tự đoán Remote.")
        return false, "[CHƯA NỐI]"
    end

    local ok, result, detail = pcall(handler, enemy)
    if not ok then
        LogOnce("adapter:AttackEnemyStep:error", "AttackEnemyStep gặp lỗi: " .. tostring(result))
        return false, result
    end
    return result ~= false, detail
end

local function CheckStyleRequirements(styleKey, requirements)
    if requirements == nil then
        requirements = Config.StyleRequirements[styleKey]
    end
    if requirements == nil then
        return false, "[CHƯA NỐI] Chưa có yêu cầu style đã xác minh cho " .. tostring(styleKey)
    end
    if type(requirements) ~= "table" then
        return false, "Style requirements phải là table."
    end

    for index, requirement in ipairs(requirements) do
        if type(requirement) ~= "function" then
            return false, "Requirement #" .. tostring(index) .. " không phải function."
        end
        local ok, met, detail = pcall(requirement)
        if not ok then
            return false, "Requirement #" .. tostring(index) .. " gặp lỗi: " .. tostring(met)
        end
        if not met then
            return false, detail or ("Chưa đạt requirement #" .. tostring(index))
        end
    end

    return true
end

local function invokeHandler(taskName, ...)
    local handlers = type(Config.Handlers) == "table" and Config.Handlers or {}
    local handler = handlers[taskName]
    if taskName == "FarmRaceV4" and type(RaceV4Config.Handler) == "function" then
        handler = RaceV4Config.Handler
    elseif taskName == "SeaEventsItems" and type(SeaEventsConfig.Handler) == "function" then
        handler = SeaEventsConfig.Handler
    end

    if type(handler) ~= "function" then
        LogOnce(
            "task:" .. taskName,
            "[CHƯA NỐI] Task_" .. taskName .. " chưa có handler từ file nền đã xác minh."
        )
        return false
    end

    local ok, result, detail = pcall(handler, Config, GameAdapter, ...)
    if not ok then
        LogOnce("task:error:" .. taskName, "Task_" .. taskName .. " gặp lỗi: " .. tostring(result))
        return false
    end
    if result == false and detail then
        LogOnce("task:result:" .. taskName, tostring(detail))
    end
    return result ~= false
end

local function Task_FarmLevel()
    return invokeHandler("FarmLevel")
end

local function Task_BuyItems()
    return invokeHandler("BuyItems")
end

local function Task_GrindItems()
    return invokeHandler("GrindItems")
end

local function Task_FarmRaceV4()
    if not RaceV4Config.Enabled then
        return false
    end
    return invokeHandler("FarmRaceV4")
end

local function Task_SeaEventsItems()
    if not SeaEventsConfig.Enabled then
        return false
    end
    return invokeHandler("SeaEventsItems")
end

local function Task_TrainStyles()
    local ready, reason = CheckStyleRequirements("TrainStyles")
    if not ready then
        LogOnce("style:TrainStyles", reason)
        return false
    end
    return invokeHandler("TrainStyles")
end

local function Task_UpgradeStyleV2()
    local ready, reason = CheckStyleRequirements("UpgradeStyleV2")
    if not ready then
        LogOnce("style:UpgradeStyleV2", reason)
        return false
    end
    return invokeHandler("UpgradeStyleV2")
end

local TaskHandlers = {
    FarmLevel = Task_FarmLevel,
    BuyItems = Task_BuyItems,
    GrindItems = Task_GrindItems,
    FarmRaceV4 = Task_FarmRaceV4,
    SeaEventsItems = Task_SeaEventsItems,
    TrainStyles = Task_TrainStyles,
    UpgradeStyleV2 = Task_UpgradeStyleV2,
}

local Enabled = false
local RunId = 0
local Main

local function RunEntryQueue()
    local tasks = type(Config.Tasks) == "table" and Config.Tasks or {}
    for _, taskName in ipairs(TaskOrder) do
        local taskConfig = tasks[taskName]
        local handler = TaskHandlers[taskName]
        if taskConfig and taskConfig.Enabled == true and type(handler) == "function" then
            local ok, err = pcall(handler)
            if not ok then
                LogOnce("queue:error:" .. taskName, "Task " .. taskName .. " gặp lỗi: " .. tostring(err))
            end
        end
    end
end

local function MainLoop(runId)
    local scheduler = task
    if type(scheduler) ~= "table" or type(scheduler.wait) ~= "function" then
        LogOnce("runtime:scheduler", "[CHƯA NỐI] Runtime không cung cấp task.wait; MainLoop không thể chạy.")
        return
    end

    while Enabled and RunId == runId do
        local ok, err = pcall(RunEntryQueue)
        if not ok then
            LogOnce("loop:error", "MainLoop gặp lỗi: " .. tostring(err))
        end
        local waitOk, waitError = pcall(scheduler.wait, safeLoopDelay(Config.LoopDelay, DefaultConfig.LoopDelay))
        if not waitOk then
            Enabled = false
            RunId = RunId + 1
            Main.Enabled = Enabled
            Main.RunId = RunId
            LogOnce("runtime:wait", "MainLoop dừng vì task.wait gặp lỗi: " .. tostring(waitError))
        end
    end
end

Main = {
    Config = Config,
    GameAdapter = GameAdapter,
    RaceV4Config = RaceV4Config,
    SeaEventsConfig = SeaEventsConfig,
    TaskOrder = deepCopy(TaskOrder),
    TaskHandlers = TaskHandlers,
    CheckStyleRequirements = CheckStyleRequirements,
    RunEntryQueue = RunEntryQueue,
    MainLoop = MainLoop,
    LogOnce = LogOnce,
    deepCopy = deepCopy,
    applyOverrides = applyOverrides,
    Enabled = false,
    RunId = 0,
}

function Main.Enable()
    if Enabled then
        return true
    end

    local scheduler = task
    if type(scheduler) ~= "table" or type(scheduler.spawn) ~= "function" then
        LogOnce("runtime:spawn", "[CHƯA NỐI] Runtime không cung cấp task.spawn; không bật MainLoop.")
        return false
    end

    Enabled = true
    RunId = RunId + 1
    Main.Enabled = Enabled
    Main.RunId = RunId
    local currentRunId = RunId
    local ok, err = pcall(function()
        scheduler.spawn(MainLoop, currentRunId)
    end)
    if not ok then
        Enabled = false
        RunId = RunId + 1
        Main.Enabled = Enabled
        Main.RunId = RunId
        LogOnce("runtime:enable", "Không thể khởi chạy MainLoop: " .. tostring(err))
        return false
    end
    return true
end

function Main.Disable()
    Enabled = false
    RunId = RunId + 1
    Main.Enabled = Enabled
    Main.RunId = RunId
    return true
end

function Main.Toggle()
    if Enabled then
        Main.Disable()
        return false
    end
    return Main.Enable()
end

function Main.IsEnabled()
    return Enabled
end

function Main.GetRunId()
    return RunId
end

function Main.SetOverrides(overrides)
    if type(overrides) ~= "table" then
        return false, "Overrides phải là table."
    end
    for _, key in ipairs({ "Tasks", "RaceV4Config", "SeaEventsConfig", "Handlers", "StyleRequirements" }) do
        if overrides[key] ~= nil and type(overrides[key]) ~= "table" then
            return false, key .. " phải là table."
        end
    end
    applyOverrides(Config, overrides)
    Config.LoopDelay = safeLoopDelay(Config.LoopDelay, DefaultConfig.LoopDelay)
    return true
end

return Main
