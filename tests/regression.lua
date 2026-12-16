-- Run from the repository root with TZ=UTC lua tests/regression.lua.
local nativeRequire = require
function require(path)
  if not path:match("^%./") then return nativeRequire(path) end
  if not package.loaded[path] then package.loaded[path] = assert(loadfile(path))() end
  return package.loaded[path]
end

local Summary = require("./stats_summary.luau")
local function date(day)
  return os.time({ year = 2026, month = 12, day = day, hour = 0 })
end

local window = Summary.window(date(4))
assert(window.from == "2026-11-23" and window.to == "2026-12-05")
local days = { 1, 2, 3, 4, 5, 90, 100, 5, 0, 4, 1, 8 }
local payload = { from = window.from, to = window.to, points = {} }
for index, value in ipairs(days) do
  payload.points[index] = { date = os.date("!%Y-%m-%d", date(-7) + (index - 1) * 86400), value = tostring(value) }
end
local stats = assert(Summary.fromDaily(payload, window))
assert(stats.today == 8 and stats.week == 18 and stats.activeDays == 4)
assert(stats.lastWeek == 205 and stats.lastWeekToDate == 15 and stats.change == 3)
payload.points[4].date = payload.points[3].date
assert(Summary.fromDaily(payload, window) == nil)
assert(Summary.window(date(7)).from == "2026-11-30")

local now = date(3) + 18 * 3600
local fields, watchers, objects = {}, {}, {}
local files = {
  ["~/.config/shinchoku-noctalia/config.toml"] = [=[
[[task]]
name = "Anki"
start = "17:00"
end = "19:00"
repeat = "daily"
]=],
}
local configPath = "~/.config/shinchoku-noctalia/config.toml"
local disabled = {}
for i = 1, 128 do
  disabled[i] = string.format([=[

[[task]]
name = "Paused task %d"
id = "paused-%d"
start = "17:00"
end = "19:00"
repeat = "daily"
enabled = false
]=], i, i)
end
files[configPath] = files[configPath] .. table.concat(disabled)

local jsonSequence = 0
local function clone(value)
  if type(value) ~= "table" then return value end
  local copy = {}
  for key, item in pairs(value) do copy[key] = clone(item) end
  return copy
end

noctalia = {
  getenv = function() end,
  expandPath = function(path) return path end,
  pluginDataDir = function() return "/state" end,
  formatTime = function(format, unix) return os.date("!" .. format, unix) end,
  nowMs = function() return now * 1000 end,
  mkdirAll = function() return true end,
  fileExists = function(path) return files[path] ~= nil end,
  readFile = function(path) return files[path] end,
  readFileAsync = function(path, cb) cb(files[path]); return true end,
  writeFile = function(path, content) files[path] = content; return true end,
  renameFile = function(old, new) files[new], files[old] = files[old], nil; return true end,
  runAsync = function(_, cb) cb({ exitCode = 0 }); return true end,
  setUpdateInterval = function() end,
  log = error,
  notifyError = error,
  json = {
    encode = function(value)
      if type(value) == "boolean" then return tostring(value) end
      jsonSequence = jsonSequence + 1
      local key = tostring(jsonSequence)
      objects[key] = clone(value)
      return key
    end,
    decode = function(raw)
      if raw:match('^"') then return raw:sub(2, -2) end
      return clone(objects[raw])
    end,
  },
  state = {
    get = function(key) return fields[key] end,
    set = function(key, value)
      fields[key] = clone(value)
      if watchers[key] then watchers[key](value) end
    end,
    watch = function(key, cb) watchers[key] = cb end,
  },
}
assert(loadfile("task_service.luau"))()
local function find(occurrence)
  for _, row in ipairs(fields.rows) do
    if row.occurrence == occurrence then return row end
  end
end
local function dismiss(occurrence)
  noctalia.state.set("action", { action = "dismiss", id = "Anki", occurrence = occurrence,
    source = "test", time = now, sequence = now })
end

local yesterday, today = "2026-12-03", "2026-12-04"
assert(find(yesterday) and not find(yesterday).canDismiss)
assert(#fields.menuTasks == 129 and #fields.rows == 1)
assert(fields.menuTasks[2].id == "paused-1" and not fields.menuTasks[2].settings.enabled)
assert(not objects[files["/state/state.json"]].tasks["paused-1"])
dismiss(yesterday)
assert(find(yesterday).stage ~= "Dismissed")
now = date(4) + 8 * 3600
update()
assert(find(yesterday).canDismiss and not find(yesterday).canComplete)
now = date(4) + 18 * 3600
update()
assert(find(yesterday).carryover and find(yesterday).canDismiss)
assert(not find(today).canDismiss)
dismiss(yesterday)
assert(not find(yesterday) and find(today).stage ~= "Dismissed")
assert(objects[files["/state/state.json"]].tasks.Anki.occurrences[yesterday].dismissed)
assert(loadfile("task_service.luau"))()
assert(not find(yesterday))
now = date(4) + 20 * 3600
update()
dismiss(today)
assert(find(today).stage == "Dismissed" and not find(today).visible and not find(today).action)

now = now + 1
noctalia.state.set("action", { action = "edit", id = "paused-1", fields = { enabled = true },
  expected = { enabled = false }, token = "enable-paused-1", source = "test", time = now, sequence = now })
assert(fields.menuResult.token == "enable-paused-1" and not fields.menuResult.error, fields.menuResult.error)
assert(#fields.menuTasks == 129 and fields.menuTasks[2].settings.enabled)
assert(#fields.rows == 2 and objects[files["/state/state.json"]].tasks["paused-1"])
assert(not objects[files["/state/state.json"]].tasks["paused-2"])

print("Vocabulary comparisons, overdue dismissal and disabled-task activation passed.")
