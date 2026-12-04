local StatsPanel = require("./stats_panel.luau")
local TasksPanel = require("./tasks_panel.luau")

local opened = false

local function render()
  if not opened then return end
  panel.render(ui.row({ gap = 16, align = "stretch", flexGrow = 1 }, {
    StatsPanel.build(),
    ui.separator({ orientation = "vertical" }),
    TasksPanel.build(),
  }))
end

function onOpen()
  opened = true
  StatsPanel.open()
  render()
end

function onClose()
  opened = false
  StatsPanel.close()
  TasksPanel.close()
end

StatsPanel.setup(render)
TasksPanel.setup(render)
