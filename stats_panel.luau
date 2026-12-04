local Config = require("./stats_config.luau")
local StatsPanel = {}
local fields, message
local redraw = function() end
local revision = 0

local function requestRefresh(trigger)
  revision = revision + 1
  noctalia.state.set("statsRefresh", { at = noctalia.nowMs(), revision = revision, trigger = trigger })
end

local function refresh()
  requestRefresh("manual")
end

local function configure()
  local current = Config.read()
  fields = {
    url = current and current.url or "",
    username = current and current.username or "",
    password = "",
    language = current and current.language or "ja",
    connected = current ~= nil,
  }
  message = nil
  redraw()
end

local function editForm()
  local function input(key, label, placeholder)
    return ui.column({ gap = 4 }, {
      ui.label({ text = label, fontWeight = "medium" }),
      ui.input({ key = key, value = fields[key], placeholder = placeholder,
        password = key == "password", onChange = function(value) fields[key] = value end }),
    })
  end
  local buttons = {
    ui.button({ text = "Cancel", variant = "ghost", onClick = function()
      StatsPanel.close()
      redraw()
    end }),
    ui.button({ text = "Save", variant = "primary", onClick = function()
      local ok, err = Config.save(fields)
      if ok then
        StatsPanel.close()
        refresh()
      else
        message = err or "Could not save the connection settings."
      end
      redraw()
    end }),
  }
  if fields.connected then
    table.insert(buttons, 1, ui.button({ glyph = "unlink", tooltip = "Disconnect",
      variant = "ghost", onClick = function()
        local ok, err = Config.disconnect()
        if ok then
          StatsPanel.close()
          refresh()
        else
          message = err or "Could not remove the connection settings."
        end
        redraw()
      end }))
  end
  return ui.scroll({ key = "connectionForm", gap = 8, flexGrow = 1 }, {
    input("url", "Server URL", "https://…"),
    input("username", "Username", ""),
    input("password", "Password", fields.connected and "Leave blank to keep saved password" or ""),
    input("language", "Language", "Account language"),
    ui.row({ gap = 6, justify = "end" }, buttons),
  })
end

local function label(text, color, size)
  return ui.label({ text = text, color = color, fontSize = size })
end

function StatsPanel.build()
  local view = noctalia.state.get("statsView") or {}
  local heading = {
    ui.label({ text = fields and "Connection" or "Shinchoku", fontSize = 16,
      fontWeight = "bold", flexGrow = 1 }),
  }
  if not fields then
    if view.status ~= "setup" then
      table.insert(heading, ui.button({ glyph = "refresh", tooltip = "Refresh statistics",
        variant = "ghost", enabled = view.status ~= "loading", onClick = refresh }))
    end
    table.insert(heading, ui.button({ glyph = "settings", tooltip = "Configure Shinchoku",
      variant = "ghost", onClick = configure }))
  end

  local body = { ui.row({ align = "center", gap = 6 }, heading) }
  if message then table.insert(body, ui.label({ text = message, color = "error", maxLines = 3 })) end
  if fields then
    table.insert(body, editForm())
    return ui.column({ key = "stats", width = 270, gap = 10, align = "stretch" }, body)
  end
  local stats = view.summary
  if stats then
    local function metric(title, value)
      return ui.column({ gap = 3, padding = 10, fill = "surface/0.6", radius = 10, flexGrow = 1 }, {
        ui.label({ text = tostring(value), fontSize = 27, fontWeight = "bold", color = "primary" }),
        label(title, "on_surface_variant", 13),
      })
    end
    local difference = stats.change == 0 and "Same as last week to date"
      or string.format("%+d vs last week to date", stats.change)
    table.insert(body, label("Vocabulary · " .. view.language, "on_surface_variant", 13))
    table.insert(body, ui.row({ gap = 8 }, {
      metric("Today", stats.today), metric("This week", stats.week),
    }))
    table.insert(body, label(difference, "primary"))
    table.insert(body, label("Last week · " .. stats.lastWeek, "on_surface_variant"))
    table.insert(body, label("Days with activity this week · " .. stats.activeDays, "on_surface_variant"))
    table.insert(body, label("UTC · Weeks start Monday", "on_surface_variant", 12))
    if view.private then
      table.insert(body, ui.label({ text = "Counts cover server-readable activity.",
        color = "on_surface_variant", maxLines = 2 }))
    end
  end
  if view.status == "error" then
    table.insert(body, ui.label({
      text = (stats and "Saved view from this session. " or "") .. (view.message or "Could not load statistics."),
      color = "error", maxLines = 3,
    }))
  elseif view.status == "loading" then
    table.insert(body, label("Refreshing…", "on_surface_variant"))
  elseif view.status == "setup" then
    table.insert(body, ui.button({ text = "Connect to Shinchoku", variant = "primary", onClick = configure }))
  end
  return ui.column({ key = "stats", width = 270, gap = 10, align = "stretch" }, body)
end

function StatsPanel.setup(render)
  redraw = render
  noctalia.state.watch("statsView", function() if not fields then redraw() end end)
end

function StatsPanel.open()
  requestRefresh("open")
end

function StatsPanel.close()
  fields, message = nil, nil
end

return StatsPanel
