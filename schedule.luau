local Schedule = {}
local daySeconds = 86400

-- Luau's os.time(table) and os.date("!*t") use UTC. Treat these numbers as
-- calendar coordinates until they are mapped back to Unix time by fromLocal.
local function civil(text)
  local year, month, day, hour, minute, second =
    text:match("^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+):(%d+)$")
  return os.time({
    year = tonumber(year), month = tonumber(month), day = tonumber(day),
    hour = tonumber(hour), min = tonumber(minute), sec = tonumber(second),
  })
end

local function localTime(unix)
  return civil(noctalia.formatTime("%Y-%m-%dT%H:%M:%S", unix))
end

local function fromLocal(wall)
  local before = wall - daySeconds
  local after = wall + daySeconds
  local first = wall - (localTime(before) - before)
  local second = wall - (localTime(after) - after)
  if first == second or localTime(first) == wall then return first end
  if localTime(second) == wall then return second end
  -- Shift nonexistent times forward by the size of the clock change.
  return math.max(first, second)
end

function Schedule.today(now)
  local wall = localTime(now)
  return wall - wall % daySeconds, wall - now
end

local function matches(task, date)
  if task.rule == "daily" then return true end
  local day = os.date("!*t", date)
  if task.rule == "weekly" then return day.wday == task.day end
  if task.rule == "monthly" then return day.day == task.day end
  local weekend = day.wday == 1 or day.wday == 7
  return (task.rule == "weekends" and weekend) or (task.rule == "weekdays" and not weekend)
end

local function findDate(task, date, step)
  while not matches(task, date) do date = date + step end
  return date
end

local function occurrence(task, date)
  local start = fromLocal(date + task.start)
  local endDay = date + (task.finish < task.start and daySeconds or 0)
  return {
    date = date,
    key = os.date("!%Y-%m-%d", date),
    start = start,
    finish = math.max(start, fromLocal(endDay + task.finish)),
  }
end

function Schedule.around(task, today)
  local current = findDate(task, today, -daySeconds)
  local previous = findDate(task, current - daySeconds, -daySeconds)
  return {
    beforePrevious = occurrence(task, findDate(task, previous - daySeconds, -daySeconds)),
    previous = occurrence(task, previous),
    current = occurrence(task, current),
    next = occurrence(task, findDate(task, today + daySeconds, daySeconds)),
  }
end

return Schedule
