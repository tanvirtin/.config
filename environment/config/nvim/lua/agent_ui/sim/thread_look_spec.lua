local Look = require('ui.sim.Look')
local Terminal = require('core.testing.Terminal')

local eq = assert.are.same

local ROOT = vim.fn.getcwd()

local LOOKS = {
  { name = 'default dark', theme = 'default', background = 'dark' },
  { name = 'default light', theme = 'default', background = 'light' },
  { name = 'habamax', theme = 'habamax', background = 'dark' },
  { name = 'quiet light', theme = 'quiet', background = 'light' },
}

local KNOWN = {}

local function open(look, width, height)
  return Terminal.open({
    width = width or 100,
    height = height or 28,
    cmds = {
      'set rtp^=' .. ROOT,
      'lua require("ui.vex").install_loader()',
      'set termguicolors',
      'set background=' .. look.background,
      'colorscheme ' .. look.theme,
    },
  })
end

local function call(terminal, code)
  return terminal:exec('local ThreadScene = require(\'agent_ui.sim.thread_scene\'); return ThreadScene.' .. code)
end

local function boot(look, width, height)
  local terminal = open(look, width, height)

  call(terminal, 'start()')
  terminal:settle()

  return terminal
end

local function panel_grid(terminal)
  local rect = call(terminal, 'rect()')
  local pad = rect.border or 0
  local grid = terminal:grid()
  local first_row = math.max(1, rect.row - pad + 1)
  local last_row = math.min(#grid, rect.row + rect.height + pad)
  local first_col = math.max(1, rect.col - pad + 1)
  local out = {}

  for row = first_row, last_row do
    local line = {}

    for col = first_col, math.min(#grid[row], rect.col + rect.width + pad) do
      line[#line + 1] = grid[row][col]
    end

    out[#out + 1] = line
  end

  return out
end

local function unknown(found)
  return vim.tbl_filter(function(item)
    return KNOWN[item.signature] == nil
  end, found)
end

local function check(terminal, report, label)
  local default = terminal.defaults.bg
  local text = Look.report(unknown(Look.audit(panel_grid(terminal), { default = default })), 8)

  if text ~= '' then report[#report + 1] = '[' .. label .. ']\n' .. text end

  local undefined = terminal:undefined_groups()

  if #undefined > 0 then
    report[#report + 1] = '[' .. label .. '] undefined groups: ' .. table.concat(undefined, ', ')
  end
end

describe('agent_ui.sim thread look:', function()
  local terminal

  after_each(function()
    if terminal then terminal:close() end

    terminal = nil
  end)

  for _, look in ipairs(LOOKS) do
    it('shows a full thread cleanly in ' .. look.name, function()
      terminal = boot(look)

      local report = {}

      call(terminal, 'thread()')
      call(terminal, 'open(\'lead\')')
      terminal:settle()
      check(terminal, report, 'thread')

      local screen = table.concat(terminal:lines(), '\n')

      assert.is_truthy(screen:find('with h2 · 3 messages', 1, true))
      assert.is_truthy(screen:find('totals.', 1, true))
      assert.is_falsy(screen:find('@@@', 1, true))

      eq('', table.concat(report, '\n'))
    end)

    it('shows an empty mailbox cleanly in ' .. look.name, function()
      terminal = boot(look)

      local report = {}

      call(terminal, 'open(\'lone\')')
      terminal:settle()
      check(terminal, report, 'empty')

      assert.is_truthy(table.concat(terminal:lines(), '\n'):find('No mail yet.', 1, true))

      eq('', table.concat(report, '\n'))
    end)

    it('shows a full thread cleanly on an 80x24 screen in ' .. look.name, function()
      terminal = boot(look, 80, 24)

      local report = {}

      call(terminal, 'thread()')
      call(terminal, 'open(\'lead\')')
      terminal:settle()
      check(terminal, report, 'narrow thread')

      local thread_screen = table.concat(terminal:lines(), '\n')

      assert.is_truthy(thread_screen:find('totals.', 1, true))
      assert.is_falsy(thread_screen:find('@@@', 1, true))

      call(terminal, 'close()')
      call(terminal, 'open(\'lone\')')
      terminal:settle()
      check(terminal, report, 'narrow empty')

      assert.is_truthy(table.concat(terminal:lines(), '\n'):find('No mail yet.', 1, true))

      call(terminal, 'close()')
      call(terminal, 'overflow()')
      call(terminal, 'open(\'lead\')')
      terminal:settle()
      check(terminal, report, 'overflow')

      if #report > 0 then print('screen:\n' .. thread_screen) end

      eq('', table.concat(report, '\n'))
    end)
  end
end)
