local Config = require("./task_config.luau")
local Storage = require("./storage.luau")
local Schedule = require("./schedule.luau")

local configDir = Storage.configDir
local configPath = configDir .. "/config.toml"
local dataDir = noctalia.pluginDataDir()
local statePath = dataDir and (dataDir .. "/state.json")
local state = { version = 1, tasks = {} }
local activeTasks, enabledTasks, periods, controls = {}, {}, {}, {}
local queue = {}
local dirty, blocked, readingConfig = false, false, false
local lastConfig, configError, saveError, lastView
local configRevision = 0
local lastAction = noctalia.state.get("action")
local periodDay, periodOffset, nextRead

local function report(title, message)
  noctalia.log(title .. ": " .. message)
  noctalia.notifyError(title, message)
end

local function validState(saved)
  if type(saved) ~= "table" or saved.version ~= 1 or type(saved.tasks) ~= "table" then
    return false
  end
  for _, entry in pairs(saved.tasks) do
    if type(entry) ~= "table" or type(entry.since) ~= "number" or type(entry.occurrences) ~= "table" then
      return false
    end
    for _, record in pairs(entry.occurrences) do
      if type(record) ~= "table" or type(record.date) ~= "number" or type(record.elapsed) ~= "number"
        or type(record.notifications) ~= "table" or (record.running and type(record.running) ~= "number") then
        return false
      end
    end
  end
  return true
end

if not statePath then
  blocked = true
  report("Shinchoku tasks state unavailable", "Could not open the plugin data directory.")
elseif noctalia.fileExists(statePath) then
  local raw = noctalia.readFile(statePath)
  local saved = raw and noctalia.json.decode(raw)
  if validState(saved) then
    state = saved
    -- A committed command may have run before shell shutdown. Keep its claim.
    for _, entry in pairs(state.tasks) do
      for _, record in pairs(entry.occurrences) do
        if record.check == "pending" then
          record.check = "interrupted"
          dirty = true
        end
      end
    end
  else
    blocked = true
    report("Shinchoku tasks state unavailable", "Cannot read " .. statePath .. ". Restore or move the file and reload Shinchoku tasks.")
  end
end

local function flush()
  if not dirty then return true end
  local raw, err = noctalia.json.encode(state)
  local ok
  if raw then ok, err = Storage.replace(statePath, raw) end
  if not ok then
    local message = tostring(err or "could not save task state")
    if message ~= saveError then report("Shinchoku tasks could not save state", message) end
    saveError = message
    return false
  end
  dirty, saveError = false, nil
  local pending = queue
  queue = {}
  for _, effect in ipairs(pending) do effect() end
  return true
end

local function nowSeconds()
  return math.floor(noctalia.nowMs() / 1000)
end

local function notify(task, record, event, message, level)
  if not enabledTasks[task.id] or record.notifications[event] then return end
  record.notifications[event] = nowSeconds()
  dirty = true
  table.insert(queue, function()
    if not enabledTasks[task.id] then return end
    local fallback = level == "critical" and noctalia.notifyError or noctalia.notify
    local title = "Shinchoku tasks · " .. task.settings.name
    local accepted = noctalia.runAsync({
      "notify-send", "--app-name=Shinchoku tasks", "--urgency=" .. (level or "normal"), "--", title, message,
    }, function(result)
      if result.exitCode ~= 0 and not result.timedOut then fallback(title, message) end
    end)
    if not accepted then fallback(title, message) end
  end)
end

local function elapsed(record, now)
  return record.elapsed + (record.running and math.max(0, now - record.running) or 0)
end

local function complete(task, record, now)
  if record.completed or record.dismissed then return end
  record.elapsed = elapsed(record, now)
  record.running, record.completed = nil, true
  dirty = true
  notify(task, record, "completed", "Task completed.")
end

-- Give quick failures an exit status while letting a GUI process outlive the
-- command runner and its timeout. The configured shell program is passed as data.
local launchScript = [[
sh -c "$1" </dev/null >/dev/null 2>&1 &
child=$!
sleep 1
if kill -0 "$child" 2>/dev/null; then
  exit 0
fi
wait "$child"
]]

local function execute(task, record, kind)
  local command = task.settings[kind == "launch" and "launch_command" or "completion_check_command"]
  table.insert(queue, function()
    if not enabledTasks[task.id] then
      record[kind] = nil
      dirty = true
      return
    end
    if kind == "launch" then
      local function settle(result)
        if not result or result.timedOut or result.exitCode ~= 0 then
          local reason = not result and "could not start"
            or result.timedOut and "timed out" or ("exit " .. tostring(result.exitCode))
          notify(task, record, "launch-error", "Launch command failed (" .. reason .. ").", "critical")
        end
      end
      if not noctalia.runAsync({ "sh", "-c", launchScript, "shinchoku-noctalia", command }, settle) then settle(nil) end
      return
    end

    local function settle(result)
      if result and result.exitCode == 0 and not result.timedOut then
        record.check = "completed"
        complete(task, record, nowSeconds())
      elseif result and result.exitCode == 1 and not result.timedOut then
        record.check = "incomplete"
      else
        record.check = "failed"
        local reason = not result and "could not start"
          or result.timedOut and "timed out" or ("exit " .. tostring(result.exitCode))
        noctalia.log("Completion check for " .. task.settings.name .. ": " .. reason
          .. (result and result.stderr ~= "" and (" — " .. tostring(result.stderr):sub(1, 300)) or ""))
        notify(task, record, "check-error", "Completion check failed (" .. reason .. ").", "critical")
      end
      dirty = true
    end

    if not noctalia.runAsync(command, settle) then settle(nil) end
  end)
end

local function getRecord(entry, period)
  local record = entry.occurrences[period.key]
  if not record then
    record = { date = period.date, elapsed = 0, notifications = {} }
    entry.occurrences[period.key] = record
    dirty = true
  end
  return record
end

local function advance(task, period, record, now)
  if now < period.start or record.completed or record.dismissed then return end
  if now < period.finish then
    notify(task, record, "available", "Scheduled window is open.")
    if task.settings.launch_command and not record.launch then
      record.launch = true
      dirty = true
      execute(task, record, "launch")
    end
    return
  end
  if task.settings.completion_check_command and not record.check then
    record.check = "pending"
    dirty = true
    execute(task, record, "check")
  elseif record.check == "interrupted" then
    record.check = "failed"
    dirty = true
    notify(task, record, "check-error", "The previous completion check was interrupted.", "critical")
  end
  if record.check ~= "pending" then
    notify(task, record, "overdue", "The scheduled window has ended.", "critical")
  end
end

local function duration(seconds, compact)
  if seconds >= 86400 then return math.floor(seconds / 86400) .. "d" end
  if compact and seconds >= 60 then
    if seconds >= 3600 then return math.floor(seconds / 3600) .. "h" end
    return math.floor(seconds / 60) .. "m"
  end
  if seconds >= 3600 then
    return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds / 60) % 60)
  end
  if seconds >= 60 then return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60) end
  return seconds .. "s"
end

local function row(task, period, record, now, carryover)
  local stage, detail, compact, rank, deadline
  if record.dismissed then
    stage, compact, rank, deadline = "Dismissed", "Dismissed", 4, period.finish
  elseif record.completed then
    stage, compact, rank, deadline = "Completed", "Done", 4, period.finish
  elseif now < period.start then
    detail = period.start - now
    stage, compact, rank, deadline = "Starts in " .. duration(detail), duration(detail, true), 3, period.start
  elseif now >= period.finish then
    detail = now - period.finish
    if record.check == "pending" then
      stage, compact, rank, deadline = "Checking…", "Check…", 2, period.finish
    else
      stage, compact, rank, deadline = "+" .. duration(detail) .. " overdue", "+" .. duration(detail, true), 1, period.finish
    end
  else
    detail = period.finish - now
    stage, compact, rank, deadline = duration(detail) .. " left", duration(detail, true), 2, period.finish
  end

  local timer, timerCompact
  if record.started and not record.completed and not record.dismissed then
    local spent = elapsed(record, now)
    timer = duration(spent) .. (record.running and " elapsed" or " paused")
    timerCompact = (record.running and "" or "Ⅱ ") .. duration(spent, true)
  elseif rank == 2 and record.check ~= "pending" then
    timer, timerCompact = "Not Started", "Idle"
  end
  local actionable = not record.completed and not record.dismissed
  local action = record.running and "Pause timer" or record.started and "Resume timer" or "Start timer"
  return {
    id = task.id, occurrence = period.key, icon = task.settings.icon, name = task.settings.name,
    stage = stage, compact = compact, timer = timer, timerCompact = timerCompact,
    rank = rank, deadline = deadline, color = rank == 1 and "error" or record.dismissed and "on_surface_variant" or "primary",
    visible = not carryover and not record.dismissed and not (record.completed and task.settings.hide_when_completed),
    carryover = carryover,
    canComplete = actionable and now >= period.start and record.started == true,
    canDismiss = actionable and now >= period.finish and record.check ~= "pending",
    action = actionable and action or nil,
    timerState = record.running and "running" or record.started and "paused" or "idle",
  }
end

local function addRow(rows, task, record, period, now, carryover)
  if not blocked and not carryover then advance(task, period, record, now) end
  local item = row(task, period, record, now, carryover)
  table.insert(rows, item)
  if item.action then
    controls[task.id] = controls[task.id] or {}
    controls[task.id][period.key] = { task = task, record = record, item = item }
  end
end

local function refresh(now)
  local today, offset = Schedule.today(now)
  if today ~= periodDay or offset ~= periodOffset then
    periods = {}
    periodDay, periodOffset = today, offset
    -- Keep recent history, including month-end rules that may skip a month.
    for id, entry in pairs(state.tasks) do
      local newest = entry.since
      for key, record in pairs(entry.occurrences) do
        newest = math.max(newest, record.date)
        if record.date < today - 120 * 86400 then
          entry.occurrences[key] = nil
          dirty = true
        end
      end
      if newest < today - 120 * 86400 then
        state.tasks[id] = nil
        dirty = true
      end
    end
  end

  local rows = {}
  controls = {}
  for _, task in ipairs(activeTasks) do
    local plan = periods[task.id] or Schedule.around(task, today)
    periods[task.id] = plan
    local current, nextPeriod = plan.current, plan.next
    if now < current.start then current, nextPeriod = plan.previous, current end

    local entry = state.tasks[task.id]
    if not entry then
      entry = { since = now < current.finish and current.date or today, occurrences = {} }
      state.tasks[task.id] = entry
      dirty = true
    end
    if current.date >= entry.since then
      addRow(rows, task, getRecord(entry, current), current, now)
    end
    if task.preview > 0 and now >= nextPeriod.start - task.preview then
      addRow(rows, task, getRecord(entry, nextPeriod), nextPeriod, now)
    end
    -- Keep the immediately preceding recorded occurrence actionable after rollover.
    local preceding = current == plan.current and plan.previous or plan.beforePrevious
    local previous = entry.occurrences[preceding.key]
    if previous and not previous.completed and not previous.dismissed and now >= preceding.finish then
      addRow(rows, task, previous, preceding, now, true)
    end
  end
  table.sort(rows, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.deadline ~= b.deadline then return a.deadline < b.deadline end
    return a.id < b.id
  end)
  if not blocked then flush() end
  local encoded = noctalia.json.encode(rows)
  if encoded ~= lastView then
    lastView = encoded
    noctalia.state.set("rows", rows)
  end
end

local function applyConfig(parsed, raw)
  local now = nowSeconds()
  enabledTasks = {}
  -- Disabled tasks still belong in the menu, but never in the one-second scheduler loop.
  local active, menuTasks = {}, {}
  for _, task in ipairs(parsed) do
    if task.settings.enabled then
      enabledTasks[task.id] = true
      table.insert(active, task)
    end
    table.insert(menuTasks, { id = task.id, settings = task.settings })
  end
  for id, entry in pairs(state.tasks) do
    if not enabledTasks[id] then
      for _, record in pairs(entry.occurrences) do
        if record.running then
          record.elapsed = elapsed(record, now)
          record.running = nil
          dirty = true
        end
      end
    end
  end
  activeTasks, periods, lastConfig, configError = active, {}, raw, nil
  refresh(now)
  noctalia.state.set("menuTasks", menuTasks)
end

local function reloadConfig()
  if readingConfig then return end
  local revision = configRevision
  readingConfig = noctalia.readFileAsync(configPath, function(raw, err)
    readingConfig = false
    if revision ~= configRevision then return end
    if raw ~= nil and raw == lastConfig then
      configError = nil
      return
    end

    local parsed, message
    if raw ~= nil then
      parsed, message = Config.parse(raw, noctalia.json.decode)
    elseif not lastConfig and not noctalia.fileExists(configPath) then
      return
    else
      message = err or "could not read the file"
    end
    if not parsed then
      if message ~= configError then report("Shinchoku tasks configuration error", configPath .. ": " .. message) end
      configError = message
      return
    end
    applyConfig(parsed, raw)
  end)
end

local function editConfig(request)
  local adding = request.action == "add"
  if type(request.fields) ~= "table" then return "Invalid task settings." end
  local raw, err = noctalia.readFile(configPath)
  if raw == nil and (not adding or noctalia.fileExists(configPath)) then
    return err or "Could not read the Shinchoku tasks configuration."
  end
  local updated
  if adding then
    updated, err = Config.append(raw or "", request.fields, noctalia.json)
  else
    if type(request.expected) ~= "table" then return "Invalid task settings." end
    updated, err = Config.edit(raw, request.id, request.fields, request.expected, noctalia.json)
  end
  if not updated then return err end
  local parsed
  parsed, err = Config.parse(updated, noctalia.json.decode)
  if not parsed then return err end
  if updated ~= raw then
    if raw == nil then
      local ok
      ok, err = noctalia.mkdirAll(configDir)
      if not ok then return err or "Could not create the Shinchoku tasks configuration directory." end
    end
    if noctalia.readFile(configPath) ~= raw or (raw == nil and noctalia.fileExists(configPath)) then
      return "The configuration changed on disk. Try again."
    end
    local ok
    ok, err = Storage.replace(configPath, updated)
    if not ok then return err or "Could not save the Shinchoku tasks configuration." end
  end
  configRevision = configRevision + 1
  applyConfig(parsed, updated)
end

local function act(request)
  if type(request) ~= "table" then return end
  if lastAction and request.source == lastAction.source and request.time == lastAction.time
    and request.sequence == lastAction.sequence then return end
  lastAction = request
  if request.action == "add" or (request.action == "edit" and type(request.id) == "string") then
    noctalia.state.set("menuResult", { token = request.token, error = editConfig(request) })
    return
  end
  if blocked or type(request.id) ~= "string" or type(request.occurrence) ~= "string" then return end
  local now = nowSeconds()
  refresh(now)
  local group = controls[request.id]
  local target = group and group[request.occurrence]
  if not target or target.record.completed then return end
  local task, record, item = target.task, target.record, target.item
  if request.action == "complete" and item.canComplete then
    complete(task, record, now)
  elseif request.action == "dismiss" and item.canDismiss then
    record.elapsed = elapsed(record, now)
    record.running, record.dismissed = nil, true
    dirty = true
  elseif request.action == "timer" and request.timerState == item.timerState and not item.carryover then
    if record.running then
      record.elapsed = elapsed(record, now)
      record.running = nil
    else
      record.started, record.running = true, now
    end
    dirty = true
  end
  refresh(now)
end

noctalia.state.watch("action", act)
noctalia.state.set("configPath", noctalia.expandPath(configPath))
noctalia.setUpdateInterval(1000)

function update()
  local now = nowSeconds()
  if not nextRead or now >= nextRead or now < nextRead - 3 then
    nextRead = now + 2
    reloadConfig()
  end
  refresh(now)
end

function onResume()
  nextRead = nil
  update()
end

update()
