local text = require('core.text')
local compact = require('compact')
local pact_render = require('ui.pact.render')
local theme = require('agent_ui.transcript.theme')
local plan_panel = require('ui.pact.gen.plan_panel')
local Block = require('agent_ui.transcript.model.Block')

local plan_summary = {}

plan_summary.MAX_WIDTH = 50

function plan_summary.mark(status)
  local icons = theme.PLAN_ICONS

  return icons[status] or icons.pending
end

function plan_summary.done(entries)
  local count = 0

  for _, entry in ipairs(entries) do
    if entry.status == Block.STATUS.completed then count = count + 1 end
  end

  return count
end

function plan_summary.unfinished(entries)
  return entries ~= nil and #entries > 0 and plan_summary.done(entries) < #entries
end

plan_summary.BAR = { full = '▰', empty = '▱', width = 8 }

function plan_summary.bar(done, total, width)
  width = width or plan_summary.BAR.width

  local filled = total > 0 and math.floor(done / total * width + 0.5) or 0

  return string.rep(plan_summary.BAR.full, filled) .. string.rep(plan_summary.BAR.empty, width - filled)
end

function plan_summary.render(entries)
  local done = plan_summary.done(entries)
  local head = string.format(' Plan  %d/%d ', done, #entries)
  local title = head .. plan_summary.bar(done, #entries)
  local steps = {}
  local width = text.width(title)

  for i, entry in ipairs(entries) do
    local mark = plan_summary.mark(entry.status)
    local prefix = ' ' .. mark[1]
    local content = compact.line(entry.content or '', plan_summary.MAX_WIDTH - text.width(prefix) - 1)

    steps[#steps + 1] = {
      id = tostring(i),
      prefix = prefix,
      prefix_hl = mark[2],
      content = content,
      completed = entry.status == Block.STATUS.completed,
    }
    width = math.max(width, text.width(prefix .. content))
  end

  local projected, err = pact_render.build_view(plan_panel.PlanPanel, {
    initial_ports = {
      panel = {
        model = {
          id = 'plan-panel',
          title = title,
          steps = steps,
        },
      },
    },
  })
  if err then error(err) end

  local bar = {
    row = 0,
    col = #head,
    done = done,
    total = #entries,
    width = plan_summary.BAR.width,
  }

  return {
    lines = projected.plan.lines,
    highlights = pact_render.build_highlights(projected.plan),
    width = width + 1,
    bar = bar,
  }
end

return plan_summary
