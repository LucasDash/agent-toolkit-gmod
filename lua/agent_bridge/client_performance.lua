-- On-demand client frame-delivery recording. It never changes view or input.
if not CLIENT then error("Client performance recording requires the client realm") end
AgentBridge = AgentBridge or {}
if AgentBridge.ClientPerformance then AgentBridge.ClientPerformance.Stop("reloaded") end

local P = {version = 1}
AgentBridge.ClientPerformance = P
local job, last
local hookName = "AgentBridge.ClientPerformance"
local maxIntervals = 10000
local maxReportBytes = 4 * 1024 * 1024

local function summarize(frames, captureIntervals)
    local values = {}
    for _, frame in ipairs(frames) do
        if frame.capture_interval == captureIntervals then
            values[#values + 1] = frame.interval_seconds
        end
    end
    table.sort(values)
    local count = #values
    if count == 0 then return {count = 0} end

    local above50ms, above100ms = 0, 0
    for _, value in ipairs(values) do
        if value > 0.05 then above50ms = above50ms + 1 end
        if value > 0.1 then above100ms = above100ms + 1 end
    end
    return {
        count = count,
        median_seconds = values[math.ceil(count * 0.5)],
        p95_seconds = values[math.ceil(count * 0.95)],
        max_seconds = values[count],
        above_50ms = above50ms,
        above_100ms = above100ms
    }
end

local function reportSummary(frames)
    return {
        without_capture = summarize(frames, false),
        capture_adjacent = summarize(frames, true)
    }
end

local function captureStatus()
    local capture = AgentBridge.Capture
    if not istable(capture) or type(capture.Status) ~= "function" then return nil end
    local ok, status = pcall(capture.Status)
    if ok and istable(status) then return status end
end

local function sessionIdentity()
    if type(AgentBridge.GetClientSessionIdentity) ~= "function" then return nil end
    local ok, identity = pcall(AgentBridge.GetClientSessionIdentity)
    if not ok or not istable(identity) or identity.schema ~= 1 or identity.realm ~= "client"
        or not isstring(identity.map) or identity.map ~= game.GetMap()
        or not isnumber(identity.created_real_time) or identity.created_real_time ~= identity.created_real_time
        or identity.created_real_time < 0 or identity.created_real_time > 1e15
        or not isstring(identity.id) or #identity.id ~= 64 or not identity.id:match("^[a-f0-9]+$") then
        return nil
    end
    return {schema = 1, realm = "client", map = identity.map,
        created_real_time = identity.created_real_time, id = identity.id}
end

local function persist(report, path)
    local data = util.TableToJSON(report, true)
    assert(isstring(data) and #data <= maxReportBytes, "Performance report exceeds 4 MiB or cannot serialize")
    file.Write(path, data)
    assert(file.Read(path, "DATA") == data, "Performance report write failed")
end

function P.Status()
    if not job then return table.Copy(last or {available = true, version = P.version, active = false}) end
    local now = RealTime()
    return {
        available = true,
        version = P.version,
        active = true,
        name = job.name,
        report_path = job.path .. "/report.json",
        intervals = #job.report.frames,
        duration_seconds = job.duration,
        elapsed_seconds = math.max(0, now - job.startedRealTime),
        remaining_seconds = math.max(0, job.deadline - now),
        capture_correlation_available = AgentBridge.Capture ~= nil
    }
end

function P.Stop(reason, observationError)
    if not job then
        return {available = true, version = P.version, stopped = false, reason = "not_running"}
    end

    local current = job
    job = nil
    hook.Remove("PostRender", hookName)
    hook.Remove("Think", hookName)

    current.report.reason = reason or "cancelled"
    if observationError then current.report.observation_error = tostring(observationError):sub(1, 1024) end
    current.report.finished_real_time = RealTime()
    current.report.summary = reportSummary(current.report.frames)

    local flushStarted = SysTime()
    local ok, failure = pcall(persist, current.report, current.path .. "/report.json")
    last = {
        available = true,
        version = P.version,
        active = false,
        stopped = true,
        name = current.name,
        report_path = current.path .. "/report.json",
        intervals = #current.report.frames,
        saved = ok,
        reason = current.report.reason,
        flush_seconds = SysTime() - flushStarted,
        summary = current.report.summary,
        error = not ok and tostring(failure):sub(1, 512) or nil
    }
    return table.Copy(last)
end

function P.Start(args)
    args = args or {}
    assert(istable(args), "Arguments must be a table")
    assert(not job, "Client performance recording is already active")
    assert(isstring(args.name) and #args.name >= 1 and #args.name <= 80
        and args.name:match("^[%w_-]+$"), "Specify a safe unique name")

    local duration = args.duration == nil and 15 or args.duration
    assert(isnumber(duration) and duration == duration and duration >= 1 and duration <= 60,
        "Duration must be from 1 to 60 seconds")

    local directory = "agent_bridge/performance/" .. args.name
    assert(not file.Exists(directory, "DATA"), "Performance report exists; choose another name")

    local now = RealTime()
    local path = directory .. "/report.json"
    local current = {
        name = args.name,
        path = directory,
        duration = duration,
        startedRealTime = now,
        startedSysTime = SysTime(),
        deadline = now + duration,
        report = {
            schema = 1,
            tool = "ModWorkbenchPerformance",
            tool_version = 2,
            producer = "AgentBridgeClientPerformance",
            name = args.name,
            realm = "client",
            map = game.GetMap(),
            session_identity = sessionIdentity(),
            started_utc = os.date("!%Y-%m-%dT%H:%M:%SZ"),
            started_real_time = now,
            screen = {width = ScrW(), height = ScrH()},
            duration = duration,
            limits = "PostRender delivery intervals, not GPU-present time or input latency; capture-adjacent intervals are approximate; final flush excluded",
            frames = {}
        }
    }

    file.CreateDir(directory)
    persist(current.report, path)
    job, last = current, nil

    hook.Add("PostRender", hookName, function()
        if job ~= current then return end
        local ok, failure = xpcall(function()
            local frameNumber = FrameNumber()
            if frameNumber == current.previousFrame then return end
            current.previousFrame = frameNumber

            local nowSys = SysTime()
            local realtime = RealTime()
            local capture = captureStatus()
            local captureActive = capture and capture.active == true or false
            if not current.previousTime then
                current.report.startup_observation = {
                    frame = frameNumber,
                    real_time = realtime,
                    elapsed_seconds = nowSys - current.startedSysTime,
                    capture_active = captureActive
                }
            else
                local captureInterval = captureActive or current.previousCapture
                local sample = {
                    frame = frameNumber,
                    real_time = realtime,
                    game_time = CurTime(),
                    interval_seconds = nowSys - current.previousTime,
                    capture_active = captureActive,
                    capture_interval = captureInterval
                }
                if captureActive and capture then
                    sample.captured = isnumber(capture.captured) and capture.captured or nil
                    sample.capture_path = isstring(capture.path) and capture.path or nil
                end
                current.report.frames[#current.report.frames + 1] = sample
            end

            current.previousTime = nowSys
            current.previousCapture = captureActive
            if #current.report.frames >= maxIntervals then P.Stop("frame_limit") end
        end, debug.traceback)
        if not ok and job == current then P.Stop("observation_error", failure) end
    end)

    hook.Add("Think", hookName, function()
        if job == current and RealTime() >= current.deadline then P.Stop("completed") end
    end)

    return {
        started = true,
        name = args.name,
        report_path = path,
        duration_seconds = duration,
        max_intervals = maxIntervals
    }
end
