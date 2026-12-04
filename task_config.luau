local Config = {}

local weekdays = {
  sunday = 1, monday = 2, tuesday = 3, wednesday = 4,
  thursday = 5, friday = 6, saturday = 7,
}

local fieldOrder = {
  "id", "name", "icon", "enabled", "repeat", "start", "end", "launch_command",
  "completion_check_command", "hide_when_completed", "show_before_start",
}
local fields = {}
for _, key in ipairs(fieldOrder) do fields[key] = true end

local defaults = {
  id = "", icon = "checkbox", enabled = true, ["repeat"] = "daily",
  launch_command = false, completion_check_command = false,
  hide_when_completed = true, show_before_start = false,
}

local function clock(value)
  local hour, minute = value:match("^(%d%d):(%d%d)$")
  hour, minute = tonumber(hour), tonumber(minute)
  if hour and hour < 24 and minute < 60 then
    return hour * 3600 + minute * 60
  end
end

local function recurrence(value)
  local rule = value:lower()
  local weekday = weekdays[rule:match("^every%s+(%a+)$") or rule]
  local monthDay = tonumber(rule:match("^monthly%s+on%s+(%d+)$"))
  if rule == "daily" or rule == "weekdays" or rule == "weekends" then
    return rule
  elseif weekday or rule == "weekly" then
    return "weekly", weekday or 2
  elseif rule == "monthly" or (monthDay and monthDay >= 1 and monthDay <= 31) then
    return "monthly", monthDay or 1
  end
end

local function validate(values)
  for key, value in pairs(values) do
    if key == "hide_when_completed" or key == "enabled" then
      if type(value) ~= "boolean" then return nil, key .. " must be a boolean" end
    elseif not ((type(value) == "string" and value:find("%S")) or
      (value == false and (key == "launch_command" or key == "completion_check_command"
        or key == "show_before_start"))) then
      return nil, key .. " must be a nonempty string (or false for optional commands and preview)"
    elseif type(value) == "string" and (value:find("[%z\r\n]") or not utf8.len(value)) then
      return nil, key .. " must be valid UTF-8 on one line"
    end
  end

  if not values.name then return nil, "name is required" end
  local start = clock(values.start or "")
  local finish = clock(values["end"] or "")
  if not start or not finish or start == finish then
    return nil, "start and end must be different HH:MM values"
  end
  local rule, day = recurrence(values["repeat"] or "daily")
  if not rule then return nil, "invalid repeat rule" end

  local preview = 0
  if values.show_before_start then
    local count, unit = values.show_before_start:match("^(%d+)([smh])$")
    local units = { s = 1, m = 60, h = 3600 }
    if not count or tonumber(count) * units[unit] >= 86400 then
      return nil, "show_before_start must be false or a duration under 24 hours (e.g. 5m)"
    end
    preview = tonumber(count) * units[unit]
  end

  local settings = {}
  for key, value in pairs(defaults) do settings[key] = value end
  for key, value in pairs(values) do settings[key] = value end
  return {
    id = values.id or values.name,
    settings = settings,
    rule = rule,
    day = day,
    start = start,
    finish = finish,
    preview = preview,
  }
end

-- Taskview uses only single-line strings and booleans inside [[task]] blocks.
local function readValue(text, decode)
  local quote = text:sub(1, 1)
  if quote == '"' or quote == "'" then
    local index = 2
    while index <= #text do
      local char = text:sub(index, index)
      if char == quote then
        local rest = text:sub(index + 1)
        if not (rest:match("^%s*$") or rest:match("^%s*#")) then break end
        if quote == "'" then return text:sub(2, index - 1), index end
        local value = decode(text:sub(1, index))
        if type(value) == "string" then return value, index end
        break
      end
      index = index + ((quote == '"' and char == "\\") and 2 or 1)
    end
  else
    local token = text:match("^([^#]*)"):match("^%s*(.-)%s*$")
    if token == "true" then return true, #token end
    if token == "false" then return false, #token end
  end
end

function Config.parse(text, decode)
  local tasks, locations = {}, {}
  local values, block
  local function finishBlock()
    if not values then return true end
    local task, err = validate(values)
    if not task then return nil, "line " .. block.line .. ": " .. err end
    if locations[task.id] then return nil, "line " .. block.line .. ": duplicate task ID " .. task.id end
    locations[task.id] = block
    table.insert(tasks, task)
    return true
  end

  local lineNumber = 0
  for rawLine in (text .. "\n"):gmatch("([^\n]*)\n") do
    lineNumber = lineNumber + 1
    local line = rawLine:match("^%s*(.-)%s*$")
    if line:match("^%[%[%s*task%s*%]%]$") or line:match("^%[%[%s*task%s*%]%]%s*#") then
      local ok, err = finishBlock()
      if not ok then return nil, err end
      values, block = {}, { line = lineNumber, fields = {} }
    elseif line ~= "" and line:sub(1, 1) ~= "#" then
      local key, raw = line:match("^([%w_]+)%s*=%s*(.*)$")
      if not values or not key or not fields[key] or values[key] ~= nil then
        return nil, "line " .. lineNumber .. ": expected a known, unique key inside [[task]]"
      end
      local value = readValue(raw, decode)
      if value == nil then return nil, "line " .. lineNumber .. ": expected a string or boolean" end
      values[key] = value
      block.fields[key] = lineNumber
    end
  end
  local ok, err = finishBlock()
  if not ok then return nil, err end
  return tasks, nil, locations
end

function Config.edit(text, id, fieldsToWrite, expected, json)
  local tasks, err, locations = Config.parse(text, json.decode)
  if not tasks then return nil, err end
  local block = locations[id]
  if not block then return nil, "The task has been removed from the configuration." end
  local task
  for _, entry in ipairs(tasks) do
    if entry.id == id then task = entry; break end
  end

  -- Keep a task's existing identity when its only identifier was its name.
  if task.settings.id == "" and fieldsToWrite.name and fieldsToWrite.name ~= task.settings.name
    and fieldsToWrite.id == nil then
    fieldsToWrite.id = task.id
  end

  local lines, added = {}, {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do table.insert(lines, line) end
  for _, key in ipairs(fieldOrder) do
    local value = fieldsToWrite[key]
    if value ~= nil then
      if expected[key] ~= task.settings[key] then
        return nil, "This task changed on disk. Reopen its settings and try again."
      end
      if value ~= task.settings[key] then
        local encoded, encodeError = json.encode(value)
        if not encoded then return nil, encodeError or "Invalid setting value." end
        local index = block.fields[key]
        if index then
          local prefix, raw = lines[index]:match("^(%s*[%w_]+%s*=%s*)(.*)$")
          local _, length = readValue(raw, json.decode)
          local suffix = raw:sub(length + 1)
          if key == "id" and value == "" then
            lines[index] = (prefix:match("^%s*") or "") .. suffix
          else
            lines[index] = prefix .. encoded .. suffix
          end
        else
          local ending = lines[block.line]:sub(-1) == "\r" and "\r" or ""
          table.insert(added, key .. " = " .. encoded .. ending)
        end
      end
    end
  end
  for index, line in ipairs(added) do table.insert(lines, block.line + index, line) end
  return table.concat(lines, "\n")
end

function Config.append(text, values, json)
  local ending = text:find("\r\n", 1, true) and "\r\n" or "\n"
  local block = { "[[task]]" }
  for _, key in ipairs(fieldOrder) do
    local value = values[key]
    if value ~= nil and not (key == "id" and value == "") then
      local encoded, err = json.encode(value)
      if not encoded then return nil, err or "Invalid setting value." end
      table.insert(block, key .. " = " .. encoded)
    end
  end
  local separator = text == "" and "" or (text:sub(-1) == "\n" and ending or ending .. ending)
  return text .. separator .. table.concat(block, ending) .. ending
end

return Config
