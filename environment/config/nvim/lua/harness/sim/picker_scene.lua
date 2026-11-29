-- Boots the session picker in a real Neovim screen for the look tests: one look per colourscheme,
-- one state per screen the picker can show. Everything is driven the way a user would see it.
local Look = require('ui.sim.Look')
local Terminal = require('core.testing.Terminal')

local Scene = {}

Scene.ROOT = vim.fn.getcwd()

Scene.LOOKS = {
  { name = 'default dark', theme = 'default', background = 'dark' },
  { name = 'default light', theme = 'default', background = 'light' },
  { name = 'habamax', theme = 'habamax', background = 'dark' },
  { name = 'quiet light', theme = 'quiet', background = 'light' },
  { name = 'your config', real = true },
}

Scene.SIZES = {
  { width = 80, height = 24 },
  { width = 100, height = 28 },
  { width = 120, height = 40 },
}

-- The states worth seeing: both modes, the compose prompt, a filter that matches nothing, and a
-- stored session opening.
Scene.STATES = {
  { name = 'sessions', code = nil },
  { name = 'agents', code = 'PICKER:set_mode(\'agents\')' },
  { name = 'compose', code = 'PICKER:set_mode(\'sessions\'); PICKER:compose()' },
  { name = 'no-match', code = 'PICKER:query(\'zzzz\')' },
  { name = 'loading', code = 'PICKER:_begin_loading({ id = \'stored-1\', title = \'an old session\' })' },
}

function Scene.open(look, size)
  size = size or {}

  local width, height = size.width or 100, size.height or 28

  if look.real then return Terminal.open({ width = width, height = height, init = Scene.ROOT .. '/init.lua' }) end

  return Terminal.open({
    width = width,
    height = height,
    cmds = {
      'set rtp^=' .. Scene.ROOT,
      'set termguicolors',
      'set background=' .. look.background,
      'colorscheme ' .. look.theme,
    },
  })
end

function Scene.boot(look, size)
  local terminal = Scene.open(look, size)

  terminal:exec([[require('harness.sim.scene').start()]])
  terminal:settle()
  Scene.launch(terminal)

  return terminal
end

function Scene.launch(terminal)
  terminal:exec([[PICKER = require('harness.picker.SessionPicker').launch({ dir = '/w' })]])
  terminal:settle()
end

function Scene.state(terminal, name)
  local state

  for _, candidate in ipairs(Scene.STATES) do
    if candidate.name == name then state = candidate end
  end

  if not state then error('unknown picker state ' .. tostring(name), 2) end
  if not state.code then return end

  terminal:exec(state.code)
  terminal:settle()
end

-- The screen rectangle the picker covers, borders included, as 1-based inclusive rows and columns.
function Scene.picker_box(terminal)
  local box = terminal:exec([[
    local top, bottom, left, right
    for _, element in pairs(PICKER._body.elements) do
      local window = element:get_window()
      if window and window:is_valid() then
        local rect = window:get_screen_rect()
        top = math.min(top or rect.row, rect.row)
        left = math.min(left or rect.col, rect.col)
        bottom = math.max(bottom or rect.row + rect.height, rect.row + rect.height)
        right = math.max(right or rect.col + rect.width, rect.col + rect.width)
      end
    end
    return { top = top + 1, left = left + 1, bottom = bottom, right = right }
  ]])

  box.bottom = math.min(box.bottom, terminal.height)
  box.right = math.min(box.right, terminal.width)

  return box
end

-- Only the picker, not the transcript behind it: a look regression here is the picker's.
function Scene.grid(terminal)
  local box = Scene.picker_box(terminal)
  local full = terminal:grid()
  local grid = {}

  for row = box.top, box.bottom do
    local cells = {}

    for col = box.left, box.right do
      cells[#cells + 1] = full[row][col]
    end

    grid[#grid + 1] = cells
  end

  return grid
end

function Scene.audit(terminal)
  -- ragged compares the first band of each row from the screen edge inwards. In a centred float
  -- that is the float's own left border, and a selected row legitimately starts its fill one cell
  -- later, so the rule only makes sense on a whole screen (look_spec runs it there).
  return Look.audit(Scene.grid(terminal), { default = terminal.defaults.bg, skip = { ragged = true } })
end

-- Highlight groups the picker itself paints with, checked for a typo. Scoped to the picker so a
-- group another surface uses cannot fail this test.
function Scene.undefined(terminal)
  return terminal:exec([[
    local names = {}
    local function collect(group)
      if type(group) == 'table' then
        for _, name in ipairs(group) do collect(name) end
        return
      end
      if type(group) ~= 'string' or group == '' or group:sub(1, 1) == '@' then return end
      names[group] = true
    end
    local function chunks(list)
      for _, chunk in ipairs(list or {}) do collect(chunk[2]) end
    end
    for _, element in pairs(PICKER._body.elements) do
      local buffer = element:get_buffer()
      local window = element:get_window()
      if buffer and buffer:is_valid() then
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buffer.bufnr, -1, 0, -1, { details = true })) do
          local details = mark[4]
          collect(details.hl_group)
          collect(details.line_hl_group)
          collect(details.sign_hl_group)
          collect(details.number_hl_group)
          chunks(details.virt_text)
          for _, line in ipairs(details.virt_lines or {}) do chunks(line) end
        end
      end
      if window and window:is_valid() then
        for _, pair in ipairs(vim.split(window:get_option('winhl') or '', ',', { plain = true })) do
          local to = pair:match(':(.+)$')
          if to then collect(to) end
        end
      end
    end
    local out = {}
    for name in pairs(names) do
      if next(vim.api.nvim_get_hl(0, { name = name })) == nil then out[#out + 1] = name end
    end
    table.sort(out)
    return out
  ]])
end

function Scene.footer(terminal)
  return terminal:exec([[
    local footer = PICKER._body.elements.footer
    local window = footer:get_window()
    return { line = footer:get_lines()[1] or '', width = window and window:get_width() or 0 }
  ]])
end

-- The row of the screen the footer hint line is on.
function Scene.footer_row(terminal)
  local row

  for index, line in ipairs(terminal:lines()) do
    if line:find('<CR>', 1, true) then row = index end
  end

  return row
end

return Scene
