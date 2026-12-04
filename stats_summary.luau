local Summary = {}
local day = 86400

function Summary.window(now)
  local today = now - now % day
  local monday = today - ((os.date("!*t", today).wday + 5) % 7) * day
  return {
    from = os.date("!%Y-%m-%d", monday - 7 * day),
    to = os.date("!%Y-%m-%d", today + day),
    today = today,
    monday = monday,
  }
end

function Summary.fromDaily(payload, window)
  if type(payload) ~= "table" or payload.from ~= window.from or payload.to ~= window.to
    or type(payload.points) ~= "table" then return nil end
  local result = { today = 0, week = 0, lastWeek = 0, lastWeekToDate = 0, activeDays = 0 }
  local elapsed = window.today - window.monday
  local expected = window.monday - 7 * day
  for _, point in ipairs(payload.points) do
    if type(point) ~= "table" or point.date ~= os.date("!%Y-%m-%d", expected)
      or expected > window.today then return nil end
    local value = tonumber(point.value)
    if not value or value < 0 or value == math.huge or value ~= math.floor(value) then return nil end
    if expected < window.monday then
      result.lastWeek = result.lastWeek + value
      if expected <= window.monday - 7 * day + elapsed then
        result.lastWeekToDate = result.lastWeekToDate + value
      end
    else
      result.week = result.week + value
      if value > 0 then result.activeDays = result.activeDays + 1 end
      if expected == window.today then result.today = value end
    end
    expected = expected + day
  end
  if expected ~= window.today + day then return nil end
  result.change = result.week - result.lastWeekToDate
  return result
end

return Summary
