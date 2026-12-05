-- On-demand server hook profiling. Wrappers are installed only for a short,
-- bounded recording and are removed only while their hook slots remain owned.
if not SERVER then error("Server hook profiling requires the server realm") end

AgentBridge = AgentBridge or {}
local A = AgentBridge
if A.ServerPerformance and type(A.ServerPerformance.Stop) == "function" then
    pcall(A.ServerPerformance.Stop, "reloaded")
end

local P = {version = 1}
A.ServerPerformance = P

local sysTime = SysTime
local pack = table.Pack
local unpackValues = unpack
local round = math.Round
local safeTraceback = debug and debug.traceback or function(err) return err end
local activeJob, lastReport
local timerSequence = 0
local maxDuration = 30
local maxMetrics = 256
-- Leave room for GTerm's 4 KiB package-result limit and its response envelope.
local maxReturnedMetrics = 8
local maxResponseBytes = 3000
local maxWrappedCallbacks = 4096
local maxReportBytes = 128 * 1024
local internalHookPrefix = "AgentBridge.ServerHookProfile"

local function boundedText(value, maxBytes)
    local text = tostring(value or "?"):gsub("[%c]", " ")
    if #text > maxBytes then return string.sub(text, 1, maxBytes) end
    return text
end

local function sourceFile(callback)
    if not debug or type(debug.getinfo) ~= "function" then return "?" end
    local ok, info = pcall(debug.getinfo, callback, "S")
    if not ok or not istable(info) then return "?" end

    local source = info.source
    local path = tostring(isstring(source) and source:sub(1, 1) == "@" and source or info.short_src or source or "?")
        :gsub("^@", ""):gsub("\\", "/")
    local _, rootEnd = path:lower():find("/garrysmod/")
    if rootEnd then
        path = string.sub(path, rootEnd + 1)
    elseif path:sub(1, 1) == "/" or path:match("^%a:/") then
        -- Do not return an unknown absolute host path to the GTerm caller.
        path = path:match("([^/]+)$") or "?"
    end
    return boundedText(path, 160)
end

local function metricFor(job, event, source)
    local bySource = job.metricLookup[event]
    if bySource and bySource[source] then return bySource[source] end
    if job.metricCount >= maxMetrics then
        job.omittedMetricCallbacks = job.omittedMetricCallbacks + 1
        return nil
    end

    bySource = bySource or {}
    job.metricLookup[event] = bySource
    local metric = {
        hook = boundedText(event, 80),
        source = source,
        callCount = 0,
        completedCallCount = 0,
        totalSeconds = 0,
        maxSeconds = 0
    }
    if #event > 80 then metric.hook_hash = util.SHA256(event):sub(1, 12) end
    bySource[source] = metric
    job.metrics[#job.metrics + 1] = metric
    job.metricCount = job.metricCount + 1
    return metric
end

local function isInternalHook(identifier)
    return isstring(identifier) and identifier:sub(1, #internalHookPrefix) == internalHookPrefix
end

local function hookRegistry()
    if isfunction(hook.GetULibTable) then
        local ok, registry = pcall(hook.GetULibTable)
        if ok and istable(registry) then return registry, "ULib" end
    end

    return hook.GetTable(), "GMod"
end

local function dispatchedHookRegistry()
    if not debug or not isfunction(debug.getupvalue) or not isfunction(hook.Call) then return nil end

    for index = 1, 32 do
        local name, value = debug.getupvalue(hook.Call, index)
        if not name then break end
        if name == "Hooks" and istable(value) then return value end
    end
end

local function callbackSlot(registry, registryKind, event, identifier)
    local eventHooks = istable(registry) and registry[event]
    if not istable(eventHooks) then return end

    if registryKind == "ULib" then
        local backwardsHooks = hook.GetTable()
        local mirror = istable(backwardsHooks) and backwardsHooks[event] or nil
        for _, hooksByPriority in pairs(eventHooks) do
            if istable(hooksByPriority) then
                local record = hooksByPriority[identifier]
                if istable(record) and isfunction(record.fn) then
                    return hooksByPriority, identifier, "fn", mirror
                end
            end
        end
        return
    end

    if isfunction(eventHooks[identifier]) then return eventHooks, identifier end
end

local function callbackAt(slotTable, slotKey, slotField)
    local value = slotTable and slotTable[slotKey]
    if slotField then return istable(value) and value[slotField] or nil end
    return value
end

local function setCallbackAt(slotTable, slotKey, slotField, callback)
    if slotField then
        local record = slotTable[slotKey]
        assert(istable(record), "Hook callback record changed during profiling")
        record[slotField] = callback
    else
        slotTable[slotKey] = callback
    end
end

local function wrapCallback(job, event, identifier, callback, slotTable, slotKey, slotField, mirrorTable)
    local currentById = job.currentEntries[event]
    if currentById and currentById[identifier] then
        currentById[identifier].enabled = false
        currentById[identifier] = nil
    end

    local previousWrapper = job.entryByWrapper[callback]
    if previousWrapper then
        previousWrapper.enabled = false
        callback = previousWrapper.original
    end

    if #job.wrappers >= maxWrappedCallbacks then
        job.untrackedCallbacks = job.untrackedCallbacks + 1
        return callback
    end

    local entry = {
        event = event,
        identifier = identifier,
        original = callback,
        source = sourceFile(callback),
        slotTable = slotTable,
        slotKey = slotKey,
        slotField = slotField,
        mirrorTable = mirrorTable,
        enabled = true
    }
    local wrapped = function(...)
        if activeJob ~= job or not job.active or not entry.enabled then
            return callback(...)
        end

        -- Dedicated servers may hibernate with no players, pausing the timer.
        -- Expire on the first hook dispatch after the wall-clock deadline.
        if RealTime() >= job.deadline then
            P.Stop("completed")
            return callback(...)
        end

        if entry.omitted then return callback(...) end
        local metric = entry.metric
        if not metric then
            metric = metricFor(job, event, entry.source)
            if not metric then
                entry.omitted = true
                job.untrackedCallbacks = job.untrackedCallbacks + 1
                return callback(...)
            end
            entry.metric = metric
        end
        metric.callCount = metric.callCount + 1
        job.profiledCalls = job.profiledCalls + 1
        local started = sysTime()
        local results = pack(callback(...))
        local elapsed = math.max(0, sysTime() - started)
        metric.completedCallCount = metric.completedCallCount + 1
        job.completedCalls = job.completedCalls + 1
        metric.totalSeconds = metric.totalSeconds + elapsed
        if elapsed > metric.maxSeconds then metric.maxSeconds = elapsed end
        return unpackValues(results, 1, results.n)
    end

    entry.wrapper = wrapped
    job.wrappers[#job.wrappers + 1] = entry
    job.entryByWrapper[wrapped] = entry
    local byId = job.currentEntries[event] or {}
    job.currentEntries[event] = byId
    byId[identifier] = entry
    return wrapped
end

local function compactMetrics(job)
    local rows = {}
    for _, metric in ipairs(job.metrics) do
        if metric.callCount > 0 then
            rows[#rows + 1] = {
                hook = metric.hook,
                hook_hash = metric.hook_hash,
                source = metric.source,
                call_count = metric.callCount,
                completed_call_count = metric.completedCallCount,
                total_time_ms = round(metric.totalSeconds * 1000, 3),
                max_time_ms = round(metric.maxSeconds * 1000, 3)
            }
        end
    end
    table.sort(rows, function(a, b)
        if a.total_time_ms == b.total_time_ms then return a.max_time_ms > b.max_time_ms end
        return a.total_time_ms > b.total_time_ms
    end)
    return rows
end

local function persist(report, path)
    local json = util.TableToJSON(report, true)
    assert(isstring(json) and #json <= maxReportBytes, "Server hook report exceeded the 128 KiB limit")
    file.CreateDir("agent_bridge")
    file.CreateDir("agent_bridge/performance")
    file.CreateDir("agent_bridge/performance/server")
    local directory = path:match("^(.*)/[^/]+$")
    assert(isstring(directory), "Invalid server hook report path")
    file.CreateDir(directory)
    file.Write(path, json)
    assert(file.Read(path, "DATA") == json, "Server hook report write verification failed")
end

local function stopInternal(job, reason)
    job.active = false
    local cleanupErrors = 0
    if not pcall(timer.Remove, job.timerName) then cleanupErrors = cleanupErrors + 1 end

    for _, entry in ipairs(job.wrappers) do
        entry.enabled = false
    end

    if hook.Add == job.addWrapper then
        if not pcall(function() hook.Add = job.originalAdd end) then
            cleanupErrors = cleanupErrors + 1
        end
    end

    local registryOk, registry, registryKind = pcall(hookRegistry)
    if not registryOk or not istable(registry) or registryKind ~= job.registryKind then
        cleanupErrors = cleanupErrors + 1
        registry = nil
    end
    local restoredCallbacks = 0
    for _, entry in ipairs(job.wrappers) do
        local slotTable, slotKey, slotField, mirrorTable
        if registry then
            slotTable, slotKey, slotField, mirrorTable = callbackSlot(
                registry, job.registryKind, entry.event, entry.identifier)
        end
        if slotTable and callbackAt(slotTable, slotKey, slotField) == entry.wrapper then
            local restoreOk = pcall(function()
                setCallbackAt(slotTable, slotKey, slotField, entry.original)
            end)
            if restoreOk then
                restoredCallbacks = restoredCallbacks + 1
            else
                cleanupErrors = cleanupErrors + 1
            end
        end
        if mirrorTable and mirrorTable[entry.identifier] == entry.wrapper then
            local mirrorOk = pcall(function() mirrorTable[entry.identifier] = entry.original end)
            if not mirrorOk then cleanupErrors = cleanupErrors + 1 end
        end
    end

    local rows = compactMetrics(job)
    local report = {
        schema = 1,
        tool = "AgentBridgeServerHookProfile",
        tool_version = P.version,
        name = job.name,
        realm = "server",
        map = game.GetMap(),
        started_utc = job.startedUtc,
        finished_utc = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        started_real_time = job.startedRealTime,
        finished_real_time = RealTime(),
        duration_seconds = math.max(0, RealTime() - job.startedRealTime),
        reason = reason or "stopped",
        profiled_call_count = job.profiledCalls,
        completed_call_count = job.completedCalls,
        untracked_callbacks = job.untrackedCallbacks,
        scanned_callback_slots = job.scannedCallbacks,
        registry_kind = job.registryKind,
        omitted_metric_callbacks = job.omittedMetricCallbacks,
        cleanup_errors = cleanupErrors,
        restored_callback_slots = restoredCallbacks,
        hook_add_restored = hook.Add == job.originalAdd,
        limits = "hook.Add callbacks only; completed calls timed with SysTime; errored calls have no duration; instrumentation overhead is included",
        metrics = rows
    }

    local reportPath = job.reportPath
    local saveOk, saveError = pcall(persist, report, reportPath)
    local returnedRows = {}
    for i = 1, math.min(#rows, maxReturnedMetrics) do
        returnedRows[i] = rows[i]
    end

    lastReport = {
        available = true,
        version = P.version,
        active = false,
        stopped = true,
        name = job.name,
        map = report.map,
        reason = report.reason,
        duration_seconds = report.duration_seconds,
        report_path = reportPath,
        saved = saveOk,
        error = not saveOk and boundedText(saveError, 512) or nil,
        profiled_call_count = job.profiledCalls,
        completed_call_count = job.completedCalls,
        tracked_source_groups = job.metricCount,
        returned_source_groups = #returnedRows,
        untracked_callbacks = job.untrackedCallbacks,
        scanned_callback_slots = job.scannedCallbacks,
        registry_kind = job.registryKind,
        omitted_metric_callbacks = job.omittedMetricCallbacks,
        cleanup_errors = cleanupErrors,
        restored_callback_slots = restoredCallbacks,
        hook_add_restored = hook.Add == job.originalAdd,
        results_truncated = #rows > maxReturnedMetrics or job.untrackedCallbacks > 0
            or job.omittedMetricCallbacks > 0,
        metrics = returnedRows
    }
    -- Bound the serialized response too: escaped names can exceed the row budget.
    local encoded = util.TableToJSON(lastReport)
    while #returnedRows > 0 and (not isstring(encoded) or #encoded > maxResponseBytes) do
        returnedRows[#returnedRows] = nil
        lastReport.returned_source_groups = #returnedRows
        lastReport.results_truncated = true
        encoded = util.TableToJSON(lastReport)
    end
    return lastReport
end

function P.Status()
    if not activeJob then
        return table.Copy(lastReport or {available = true, version = P.version, active = false, stopped = false})
    end
    if RealTime() >= activeJob.deadline then
        return P.Stop("completed")
    end
    return {
        available = true,
        version = P.version,
        active = true,
        name = activeJob.name,
        map = game.GetMap(),
        duration_seconds = activeJob.duration,
        elapsed_seconds = math.max(0, RealTime() - activeJob.startedRealTime),
        remaining_seconds = math.max(0, activeJob.deadline - RealTime()),
        wrapped_callbacks = #activeJob.wrappers,
        profiled_call_count = activeJob.profiledCalls,
        completed_call_count = activeJob.completedCalls,
        scanned_callback_slots = activeJob.scannedCallbacks,
        registry_kind = activeJob.registryKind,
        tracked_source_groups = activeJob.metricCount,
        untracked_callbacks = activeJob.untrackedCallbacks,
        hook_add_wrapper_current = hook.Add == activeJob.addWrapper
    }
end

function P.Stop(reason)
    if not activeJob then
        return {available = true, version = P.version, active = false, stopped = false, reason = "not_running"}
    end
    local job = activeJob
    activeJob = nil
    return table.Copy(stopInternal(job, reason or "cancelled"))
end

function P.Start(args)
    args = args or {}
    assert(istable(args), "Arguments must be a table")
    if activeJob and RealTime() >= activeJob.deadline then
        P.Stop("completed")
    end
    assert(not activeJob, "Server hook profiling is already active")
    assert(isstring(args.name) and #args.name >= 1 and #args.name <= 80
        and args.name:match("^[%w_-]+$"), "Specify a safe profile name")

    local duration = args.duration == nil and 10 or args.duration
    assert(isnumber(duration) and duration == duration and duration >= 1 and duration <= maxDuration,
        "Duration must be from 1 to 30 seconds")
    assert(istable(hook.GetTable()) and isfunction(hook.Add), "GMod hook registry is unavailable")
    local registry, registryKind = hookRegistry()
    assert(istable(registry), "GMod hook registry is unavailable")
    assert(dispatchedHookRegistry() == registry,
        "Unsupported hook registry: hook.Call does not use the exposed callback table")
    assert(istable(timer) and isfunction(timer.Create) and isfunction(timer.Remove)
        and isfunction(timer.Exists), "GMod timer library is unavailable")

    local timerName
    repeat
        timerSequence = timerSequence + 1
        timerName = internalHookPrefix .. ".AutoStop." .. timerSequence
    until not timer.Exists(timerName)
    local now = RealTime()
    local job = {
        name = args.name,
        duration = duration,
        startedRealTime = now,
        startedUtc = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        deadline = now + duration,
        reportPath = "agent_bridge/performance/server/latest.json",
        registryKind = registryKind,
        timerName = timerName,
        active = true,
        wrappers = {},
        entryByWrapper = setmetatable({}, {__mode = "k"}),
        currentEntries = {},
        metricLookup = {},
        metrics = {},
        metricCount = 0,
        profiledCalls = 0,
        completedCalls = 0,
        scannedCallbacks = 0,
        untrackedCallbacks = 0,
        omittedMetricCallbacks = 0
    }
    activeJob, lastReport = job, nil

    local ok, failure = xpcall(function()
        local scanLimitReached = false
        local function scanSlot(event, identifier, slotTable, slotKey, slotField, mirrorTable)
            if scanLimitReached then return end
            local callback = callbackAt(slotTable, slotKey, slotField)
            if isstring(event) and isfunction(callback) and identifier ~= nil and not isInternalHook(identifier) then
                job.scannedCallbacks = job.scannedCallbacks + 1
                if job.scannedCallbacks > maxWrappedCallbacks then
                    job.untrackedCallbacks = job.untrackedCallbacks + 1
                    scanLimitReached = true
                    return
                end
                local wrapped = wrapCallback(job, event, identifier, callback,
                    slotTable, slotKey, slotField, mirrorTable)
                if wrapped ~= callback then
                    setCallbackAt(slotTable, slotKey, slotField, wrapped)
                    if mirrorTable and mirrorTable[identifier] == callback then
                        mirrorTable[identifier] = wrapped
                    end
                end
            end
        end

        for event, callbacks in pairs(registry) do
            if scanLimitReached then break end
            if registryKind == "ULib" and istable(callbacks) then
                for _, hooksByPriority in pairs(callbacks) do
                    if scanLimitReached then break end
                    if istable(hooksByPriority) then
                        for identifier, record in pairs(hooksByPriority) do
                            if istable(record) then
                                scanSlot(event, identifier, hooksByPriority, identifier, "fn", hook.GetTable()[event])
                            end
                            if scanLimitReached then break end
                        end
                    end
                end
            elseif registryKind == "GMod" and istable(callbacks) then
                for identifier in pairs(callbacks) do
                    scanSlot(event, identifier, callbacks, identifier)
                    if scanLimitReached then break end
                end
            end
        end

        job.originalAdd = hook.Add
        job.addWrapper = function(event, identifier, callback, ...)
            if activeJob == job and job.active and RealTime() >= job.deadline then
                P.Stop("completed")
                return job.originalAdd(event, identifier, callback, ...)
            end
            if activeJob == job and job.active and isfunction(callback)
                and event ~= nil and identifier ~= nil and not isInternalHook(identifier) then
                local result = pack(job.originalAdd(event, identifier, callback, ...))
                local ok, registryNow, registryKindNow = pcall(function()
                    return hookRegistry()
                end)
                local slotTable, slotKey, slotField, mirrorTable
                if ok and registryKindNow == job.registryKind then
                    slotTable, slotKey, slotField, mirrorTable = callbackSlot(
                        registryNow, job.registryKind, event, identifier)
                end
                local registered = slotTable and callbackAt(slotTable, slotKey, slotField) or nil
                if isfunction(registered) then
                    local wrapped = wrapCallback(job, event, identifier, registered,
                        slotTable, slotKey, slotField, mirrorTable)
                    if wrapped ~= registered then
                        local wrapOk = pcall(function()
                            setCallbackAt(slotTable, slotKey, slotField, wrapped)
                            if mirrorTable and mirrorTable[identifier] == registered then
                                mirrorTable[identifier] = wrapped
                            end
                        end)
                        if not wrapOk then job.untrackedCallbacks = job.untrackedCallbacks + 1 end
                    end
                else
                    job.untrackedCallbacks = job.untrackedCallbacks + 1
                end
                return unpackValues(result, 1, result.n)
            end
            return job.originalAdd(event, identifier, callback, ...)
        end
        hook.Add = job.addWrapper

        timer.Create(job.timerName, duration, 1, function()
            if activeJob == job then P.Stop("completed") end
        end)
    end, safeTraceback)

    if not ok then
        P.Stop("start_error")
        error(failure, 0)
    end

    return {
        started = true,
        name = args.name,
        map = game.GetMap(),
        duration_seconds = duration,
        registry_kind = registryKind,
        report_path = job.reportPath,
        scanned_callback_slots = job.scannedCallbacks,
        wrapped_callbacks = #job.wrappers,
        max_tracked_source_groups = maxMetrics,
        max_returned_source_groups = maxReturnedMetrics,
        max_wrapped_callbacks = maxWrappedCallbacks,
        max_scanned_callback_slots = maxWrappedCallbacks
    }
end
