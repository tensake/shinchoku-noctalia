local TasksPanel = {}
local redraw = function() end
local editing, pending, message
local sequence = 0

local function request(task, action, fields, occurrence, timerState)
  sequence = sequence + 1
  local now = noctalia.nowMs()
  local token = tostring(now) .. ":" .. sequence
  if action == "edit" or action == "add" then
    pending, message = token, nil
  end
  noctalia.state.set("action", {
    id = task and task.id, action = action, fields = fields, expected = task and task.settings,
    occurrence = occurrence, timerState = timerState, source = "menu", time = now, sequence = sequence, token = token,
  })
end

local function editFile()
  local path = noctalia.state.get("configPath")
  if path and noctalia.fileExists(path) then
    noctalia.openPath(path)
  end
end

local function openEditor(task)
  local values = {}
  if task then
    for key, value in pairs(task.settings) do values[key] = value end
  else
    values = { enabled = true, hide_when_completed = true, icon = "checkbox", ["repeat"] = "daily" }
  end
  editing, message = { task = task, values = values }, nil
  redraw()
end

local function saveTask()
  local task, values = editing.task, editing.values
  local fields = {}
  for key, value in pairs(values) do fields[key] = value end
  for _, key in ipairs({ "launch_command", "completion_check_command", "show_before_start" }) do
    if type(fields[key]) == "string" and not fields[key]:find("%S") then fields[key] = false end
  end
  if fields.id and not fields.id:find("%S") then fields.id = "" end
  if task then
    for key, value in pairs(task.settings) do
      if fields[key] == value then fields[key] = nil end
    end
  end
  request(task, task and "edit" or "add", fields)
  redraw()
end

local function editForm()
  local function field(label, key)
    return ui.column({ gap = 4, flexGrow = 1 }, {
      ui.label({ text = label }),
      ui.input({
        key = key, value = editing.values[key] or "",
        onChange = function(value) editing.values[key] = value end,
      }),
    })
  end

  local function switch(label, key)
    return ui.row({ gap = 8, align = "center" }, {
      ui.toggle({
        checked = editing.values[key], onChange = function(value)
          editing.values[key] = value == "true"
          redraw()
        end,
      }),
      ui.label({ text = label }),
    })
  end

  return ui.column({ key = "edit", gap = 12, flexGrow = 1 }, {
    ui.scroll({ key = "fields", gap = 12, flexGrow = 1 }, {
      field("Name", "name"),
      ui.row({ gap = 10 }, { field("Start (HH:MM)", "start"), field("End (HH:MM)", "end") }),
      ui.row({ gap = 10 }, { field("Repeat", "repeat"), field("Preview (e.g. 5m)", "show_before_start") }),
      ui.row({ gap = 10 }, { field("Icon", "icon"), field("Task ID (optional)", "id") }),
      switch("Enabled", "enabled"),
      switch("Hide when completed", "hide_when_completed"),
      field("Launch command (optional)", "launch_command"),
      field("Completion check command (optional)", "completion_check_command"),
    }),
    ui.row({ gap = 8 }, {
      ui.button({ text = "Cancel", variant = "ghost", enabled = not pending, onClick = function()
        editing, message = nil, nil
        redraw()
      end }),
      ui.button({ text = editing.task and "Save" or "Add task", variant = "primary",
        enabled = not pending, onClick = saveTask }),
    }),
  })
end

local function taskList(tasks)
  if #tasks == 0 then
    return ui.label({
      text = "No tasks configured",
      color = "on_surface_variant",
    })
  end

  local occurrences = {}
  for _, item in ipairs(noctalia.state.get("rows") or {}) do
    occurrences[item.id] = occurrences[item.id] or {}
    table.insert(occurrences[item.id], item)
  end
  local children = {}
  for _, task in ipairs(tasks) do
    local settings = task.settings
    local detail = settings.start .. "–" .. settings["end"] .. " · " .. settings["repeat"]
    local group = { ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = settings.icon == "book-open" and "book" or settings.icon }),
      ui.column({ gap = 2, flexGrow = 1 }, {
        ui.label({ text = settings.name, fontWeight = "medium", maxLines = 1 }),
        ui.label({ text = detail, color = "on_surface_variant", maxLines = 1 }),
      }),
      ui.button({ glyph = "edit", tooltip = "Edit task", variant = "ghost", enabled = not pending,
        onClick = function() openEditor(task) end }),
      ui.toggle({ checked = settings.enabled, enabled = not pending, onChange = function(value)
        request(task, "edit", { enabled = value == "true" })
        redraw()
      end }),
    }) }
    local items = occurrences[task.id] or {}
    if #items == 0 then
      table.insert(group, ui.label({
        text = settings.enabled and "Scheduled" or "Disabled", color = "on_surface_variant",
      }))
    end
    for _, item in ipairs(items) do
      local status = item.stage
      if item.timer then status = status .. " · " .. item.timer end
      if item.carryover then status = item.occurrence .. " · " .. status end
      local row = { ui.label({ text = status, color = item.color, flexGrow = 1, maxLines = 1 }) }
      if item.action and not item.carryover then
        table.insert(row, ui.button({
          glyph = item.timerState == "running" and "player-pause" or "player-play",
          tooltip = item.action, variant = "ghost",
          onClick = function() request(task, "timer", nil, item.occurrence, item.timerState) end,
        }))
      end
      if item.canComplete then
        table.insert(row, ui.button({
          glyph = "check", tooltip = "Mark complete", variant = "ghost",
          onClick = function() request(task, "complete", nil, item.occurrence) end,
        }))
      end
      if item.canDismiss then
        table.insert(row, ui.button({
          glyph = "x", tooltip = "Dismiss overdue occurrence", variant = "ghost",
          onClick = function() request(task, "dismiss", nil, item.occurrence) end,
        }))
      end
      table.insert(group, ui.row({ key = item.occurrence, gap = 4, align = "center" }, row))
    end
    table.insert(children, ui.column({
      key = task.id, gap = 6, padding = 10, fill = "surface/0.6", radius = 10,
    }, group))
  end
  return ui.scroll({ key = "list", gap = 10, flexGrow = 1 }, children)
end

function TasksPanel.build()
  local path = noctalia.state.get("configPath")
  local header = {
    ui.label({ text = editing and (editing.task and ("Edit " .. editing.task.settings.name) or "New task") or "Tasks",
      fontSize = 16, fontWeight = "bold", flexGrow = 1, maxLines = 1 }),
  }
  if not editing and path and noctalia.fileExists(path) then
    table.insert(header, ui.button({
      glyph = "file-settings", tooltip = "Edit configuration file", variant = "ghost",
      onClick = editFile,
    }))
  end
  if not editing then
    table.insert(header, ui.button({
      glyph = "plus", tooltip = "Add task", variant = "ghost", enabled = not pending,
      onClick = function() openEditor(nil) end,
    }))
  end
  local content = { ui.row({ align = "center", gap = 8 }, header) }
  if message then
    table.insert(content, ui.label({ text = message, color = "error", maxLines = 3 }))
  end
  table.insert(content, editing and editForm() or taskList(noctalia.state.get("menuTasks") or {}))
  return ui.column({ key = "tasks", gap = 10, flexGrow = 1 }, content)
end

function TasksPanel.setup(render)
  redraw = render
  noctalia.state.watch("rows", function()
    if not editing then redraw() end
  end)
  noctalia.state.watch("menuTasks", function() redraw() end)
  noctalia.state.watch("menuResult", function(result)
    if not result or not pending or result.token ~= pending then return end
    pending, message = nil, result.error
    if not message then editing = nil end
    redraw()
  end)
end

function TasksPanel.close()
  editing, pending, message = nil, nil, nil
end

return TasksPanel
