local vt = require('core.system.vt')
local wire = require('acp.terminal.wire')
local Terminal = require('acp.terminal.Terminal')

local eq = assert.are.same

local DIR = 'lua/acp/terminal/fixtures'

local native = vt.available() and it or pending

local function load(path)
  return vim.json.decode(table.concat(vim.fn.readfile(path), '\n'))
end

local function feed(updates)
  local terminals = {}

  local function apply(update)
    local terminal = terminals[update.id] or Terminal(update.id)

    terminals[update.id] = terminal:apply(update)
  end

  for _, raw in ipairs(updates) do
    if raw.sessionUpdate then
      apply(wire.from_update(raw))
    else
      for _, update in ipairs(wire.from_meta(raw._meta)) do
        apply(update)
      end
    end
  end

  return terminals
end

local function value(expected)
  if expected == vim.NIL then return nil end

  return expected
end

describe('acp.terminal conformance:', function()
  local paths = vim.fn.globpath(DIR, '*.json', false, true)

  it('has fixtures to run', function()
    eq(true, #paths > 0)
  end)

  for _, path in ipairs(paths) do
    local fixture = load(path)
    local name = vim.fn.fnamemodify(path, ':t:r')
    local expect = fixture.expect
    local renders = expect.lines ~= nil or expect.runs ~= nil
    local run = renders and native or it

    run(name .. ': ' .. fixture.about, function()
      local terminal = feed(fixture.updates).t1

      for _, key in ipairs({ 'command', 'cwd' }) do
        if expect[key] ~= nil then eq(value(expect[key]), terminal[key]) end
      end

      if expect.running ~= nil then eq(expect.running, terminal:running()) end
      if expect.exit ~= nil then eq(expect.exit, terminal.exit) end

      if renders then
        local screen = terminal:render()
        local lines, runs = screen and screen.lines, screen and screen.runs

        if expect.lines then eq(expect.lines, lines) end
        if expect.runs then eq(expect.runs, runs) end
      end
    end)
  end
end)
