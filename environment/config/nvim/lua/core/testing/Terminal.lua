local Terminal = {}

Terminal.__index = Terminal

Terminal.SETTLE_MS = 40
Terminal.TIMEOUT_MS = 5000

local CALL, REPLY, NOTIFY = 0, 1, 2

function Terminal._format_rgb(value)
  if value == nil or value < 0 then return nil end

  return string.format('#%06x', value)
end

Terminal.NOT_LIVE = 'this checkout is not the active Neovim config, so there is no real config to look at'

function Terminal.live_config(root)
  local config, checkout = vim.uv.fs_realpath(vim.fn.stdpath('config')), vim.uv.fs_realpath(root)

  return config ~= nil and config == checkout
end

function Terminal.open(opts)
  opts = opts or {}

  local socket = vim.fn.tempname()
  local args = { 'nvim', '--headless', '-u', opts.init or 'NONE', '--listen', socket }

  for _, cmd in ipairs(opts.cmds or {}) do
    args[#args + 1] = '--cmd'
    args[#args + 1] = cmd
  end

  local terminal = setmetatable({
    width = opts.width or 100,
    height = opts.height or 30,
    serial = 0,
    replies = {},
    attrs = {},
    infos = {},
    cells = {},
    defaults = {},
    flushes = 0,
    unpacker = vim.mpack.Unpacker(),
    job = vim.fn.jobstart(args),
  }, Terminal)

  vim.wait(Terminal.TIMEOUT_MS, function()
    return vim.uv.fs_stat(socket) ~= nil
  end, 10)

  local connected = false

  vim.wait(Terminal.TIMEOUT_MS, function()
    terminal.pipe = vim.uv.new_pipe(false)

    local done = false

    terminal.pipe:connect(socket, function(err)
      connected, done = err == nil, true
    end)
    vim.wait(200, function()
      return done
    end, 2)

    if not connected then terminal.pipe:close() end

    return connected
  end, 100)
  assert(connected, 'Terminal: the child Neovim did not accept a connection')

  terminal.pipe:read_start(function(err, data)
    if err or not data then return end

    terminal:receive(data)
  end)

  terminal:call(
    'nvim_ui_attach',
    { terminal.width, terminal.height, { rgb = true, ext_linegrid = true, ext_hlstate = true } }
  )

  return terminal
end

function Terminal:_blank()
  return { char = ' ', hl = 0 }
end

function Terminal:_resize(width, height)
  self.width, self.height = width, height
  self.cells = {}

  for row = 1, height do
    self.cells[row] = {}

    for col = 1, width do
      self.cells[row][col] = self:_blank()
    end
  end
end

function Terminal:_scroll(args)
  local top, bot, left, right, rows = args[2] + 1, args[3], args[4] + 1, args[5], args[7]
  local first, last, step = top, bot, 1

  if rows < 0 then
    first, last, step = bot, top, -1
  end

  for row = first, last, step do
    local from = row + rows

    for col = left, right do
      if from >= top and from <= bot then
        self.cells[row][col] = self.cells[from][col]
      else
        self.cells[row][col] = self:_blank()
      end
    end
  end
end

function Terminal:_apply(event)
  local name = event[1]

  for index = 2, #event do
    local args = event[index]

    if name == 'default_colors_set' then
      self.defaults =
        { fg = Terminal._format_rgb(args[1]), bg = Terminal._format_rgb(args[2]), sp = Terminal._format_rgb(args[3]) }
    elseif name == 'hl_attr_define' then
      self.attrs[args[1]] = args[2]
      self.infos[args[1]] = args[4]
    elseif name == 'grid_resize' then
      self:_resize(args[2], args[3])
    elseif name == 'grid_clear' then
      self:_resize(self.width, self.height)
    elseif name == 'grid_line' then
      local row, col, hl = args[2] + 1, args[3] + 1, 0

      for _, cell in ipairs(args[4]) do
        hl = cell[2] or hl

        for _ = 1, cell[3] or 1 do
          if self.cells[row] and self.cells[row][col] then self.cells[row][col] = { char = cell[1], hl = hl } end

          col = col + 1
        end
      end
    elseif name == 'grid_scroll' then
      self:_scroll(args)
    elseif name == 'flush' then
      self.flushes = self.flushes + 1
    end
  end
end

function Terminal:receive(data)
  local at = 1

  while at <= #data do
    local message, next_at = self.unpacker(data, at)

    if message == nil then break end

    at = next_at

    if message[1] == REPLY then
      self.replies[message[2]] = message
    elseif message[1] == NOTIFY and message[2] == 'redraw' then
      for _, event in ipairs(message[3]) do
        self:_apply(event)
      end
    end
  end
end

function Terminal:call(method, params)
  self.serial = self.serial + 1

  local id = self.serial

  self.pipe:write(vim.mpack.encode({ CALL, id, method, params }))

  vim.wait(Terminal.TIMEOUT_MS, function()
    return self.replies[id] ~= nil
  end, 2)

  local reply = self.replies[id]

  self.replies[id] = nil
  assert(reply, 'Terminal: no reply to ' .. method)

  if reply[3] ~= vim.NIL and reply[3] ~= nil then error('Terminal: ' .. vim.inspect(reply[3]), 0) end

  return reply[4]
end

function Terminal:exec(code, args)
  return self:call('nvim_exec_lua', { code, args or {} })
end

function Terminal:settle()
  local last

  repeat
    last = self.flushes
    self:call('nvim_eval', { '1' })
    vim.wait(Terminal.SETTLE_MS)
  until self.flushes == last
end

function Terminal:cell(row, col)
  local cell = self.cells[row] and self.cells[row][col]

  if not cell then return nil end

  local attr = self.attrs[cell.hl] or {}
  local fg = Terminal._format_rgb(attr.foreground) or self.defaults.fg
  local bg = Terminal._format_rgb(attr.background) or self.defaults.bg

  if attr.reverse then
    fg, bg = bg, fg
  end

  local names = {}

  for _, info in ipairs(self.infos[cell.hl] or {}) do
    names[#names + 1] = info.hi_name or info.ui_name
  end

  return {
    group = names[#names],
    groups = names,
    char = cell.char,
    fg = fg,
    bg = bg,
    bold = attr.bold == true,
    italic = attr.italic == true,
    underline = attr.underline == true,
    hl = cell.hl,
  }
end

function Terminal:grid()
  local out = {}

  for row = 1, self.height do
    out[row] = {}

    for col = 1, self.width do
      out[row][col] = self:cell(row, col)
    end
  end

  return out
end

function Terminal:text(row)
  local chars = {}

  for col = 1, self.width do
    chars[col] = self.cells[row][col].char
  end

  return (table.concat(chars):gsub('%s+$', ''))
end

function Terminal:lines()
  local out = {}

  for row = 1, self.height do
    out[row] = self:text(row)
  end

  return out
end

local UNDEFINED = [[
local out, seen = {}, {}
local function check(group)
  if type(group) == 'table' then
    for _, name in ipairs(group) do check(name) end
    return
  end
  if type(group) ~= 'string' or group == '' or group:sub(1, 1) == '@' or seen[group] then return end
  seen[group] = true
  if next(vim.api.nvim_get_hl(0, { name = group })) == nil then out[#out + 1] = group end
end
local function chunks(list)
  for _, chunk in ipairs(list or {}) do check(chunk[2]) end
end
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.api.nvim_buf_is_loaded(buf) then
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
      local d = mark[4]
      check(d.hl_group)
      check(d.sign_hl_group)
      check(d.line_hl_group)
      check(d.number_hl_group)
      chunks(d.virt_text)
      for _, line in ipairs(d.virt_lines or {}) do chunks(line) end
    end
  end
end
table.sort(out)
return out
]]

function Terminal:undefined_groups()
  return self:exec(UNDEFINED)
end

function Terminal:close()
  if self.pipe and not self.pipe:is_closing() then self.pipe:close() end

  pcall(vim.fn.jobstop, self.job)
end

return Terminal
