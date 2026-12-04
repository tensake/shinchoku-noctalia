local rows = {}
local hovered
local sequence = 0

local function toggleTimer(item)
  sequence = sequence + 1
  noctalia.state.set("action", {
    id = item.id, occurrence = item.occurrence, action = "timer",
    timerState = item.timerState,
    source = barWidget.outputName(), time = noctalia.nowMs(), sequence = sequence,
  })
end

local function keyFor(item)
  return #item.id .. ":" .. item.id .. item.occurrence
end

function onTaskHover(inside, key)
  if inside == "true" then
    hovered = key
  elseif hovered == key then
    hovered = nil
  end
end

local function render()
  local vertical = barWidget.isVertical()
  local layout = vertical and ui.column or ui.row
  local children = {}
  for _, item in ipairs(rows) do
    if item.visible ~= false then
      local tooltip = item.name .. "\n" .. item.stage
      if item.timer then tooltip = tooltip .. " · " .. item.timer end
      if item.action then tooltip = tooltip .. "\nRight-click · " .. item.action end
      tooltip = tooltip .. "\nLeft-click · Open Shinchoku"
      local content = {
        ui.glyph({ name = item.icon == "book-open" and "book" or item.icon }),
        ui.label({ text = vertical and item.compact or item.stage, color = item.color,
          maxWidth = vertical and 26 or nil, maxLines = 1 }),
      }
      if item.timer then
        table.insert(content, ui.label({
          text = vertical and item.timerCompact or item.timer,
          color = "primary", maxWidth = vertical and 26 or nil, maxLines = 1,
        }))
      end
      table.insert(content, ui.label({
        text = item.name, maxWidth = vertical and 26 or 200, maxLines = 1,
      }))
      table.insert(children, layout({
        key = keyFor(item), gap = vertical and 2 or 5, align = "center", tooltip = tooltip,
        onHover = "onTaskHover",
      }, content))
    end
  end
  if #children == 0 then
    table.insert(children, layout({ key = "idle", onHover = "onTaskHover", tooltip = "Open Shinchoku" }, {
      ui.glyph({ name = "book" }),
    }))
  end
  barWidget.render(layout({ gap = 10, align = "center" }, children))
end

local function activeItem()
  for _, item in ipairs(rows) do
    if keyFor(item) == hovered then return item end
  end
end

function onRightClick()
  local item = activeItem()
  if item and item.action then toggleTimer(item) end
end

function onClick()
  noctalia.togglePanel("tensake/shinchoku-noctalia:menu")
end

noctalia.state.watch("rows", function(value)
  rows = value or {}
  render()
end)

function update()
  rows = noctalia.state.get("rows") or {}
  render()
end

update()
