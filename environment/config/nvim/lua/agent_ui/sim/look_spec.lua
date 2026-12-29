local Look = require('ui.sim.Look')
local Terminal = require('core.testing.Terminal')

local eq = assert.are.same

local ROOT = vim.fn.getcwd()

local LOOKS = {
  { name = 'default dark', theme = 'default', background = 'dark' },
  { name = 'default light', theme = 'default', background = 'light' },
  { name = 'habamax', theme = 'habamax', background = 'dark' },
  { name = 'quiet light', theme = 'quiet', background = 'light' },
  { name = 'your config', real = true },
  { name = 'default dark narrow', theme = 'default', background = 'dark', width = 80, height = 24 },
  { name = 'default light narrow', theme = 'default', background = 'light', width = 80, height = 24 },
}

local LONG_OUTPUT = table.concat({
  '2026-01-01 12:00:00 INFO boot: loading agent_ui',
  '2026-01-01 12:00:00 INFO transcript: mounted in window 1001',
  '2026-01-01 12:00:00 INFO composer: split below the transcript',
  '2026-01-01 12:00:01 WARN queue: waiting for the agent',
  '2026-01-01 12:00:01 DEBUG fold: preview keeps three lines',
  '2026-01-01 12:00:02 INFO tools: read init.lua',
  '2026-01-01 12:00:02 INFO tools: read scene.lua',
  '2026-01-01 12:00:03 INFO tools: read look_spec.lua',
  '2026-01-01 12:00:03 INFO transcript: redecorated the last turn',
  '2026-01-01 12:00:04 INFO status: drew the working card',
  '2026-01-01 12:00:04 INFO composer: decorated two lines',
  '2026-01-01 12:00:05 INFO boot: ready',
}, '\n')

local FAILED_OUTPUT = table.concat({
  'FAIL lua/agent_ui/sim/look_spec.lua',
  '  agent_ui.sim look: shows nothing unreadable',
  '    expected no findings, got 2',
  '    at line 141: contrast 2.4 below 3.0',
  '  agent_ui.sim look: draws the composer',
  '    expected the composer to stay open',
  'FAILED: 3 tests failed',
}, '\n')

local TYPED = table.concat({
  'explain lua/agent_ui/sim/scene.lua and why the composer',
  'draws its placeholder on the last line, then wraps',
  'across the narrow window without a ragged band',
}, '\n')

local STAGES = {
  { name = 'streaming', 'send(\'edit the file\')', 'say(\'working on it\')', 'advance(1500)' },
  {
    name = 'tools',
    'tool(\'t1\', \'Read init.lua\', \'read\')',
    'tool_done(\'t1\', \'line one\\nline two\')',
    'tool(\'t2\', \'Run tests\', \'execute\')',
    'tool_done(\'t2\', \'boom\', \'failed\')',
    'advance(600)',
  },
  {
    name = 'long output',
    'tool(\'t3\', \'tail -n 20 app.log\', \'execute\')',
    'tool_done(\'t3\', ' .. string.format('%q', LONG_OUTPUT) .. ')',
    'advance(600)',
    'unfold()',
  },
  {
    name = 'failed tool',
    'tool(\'t4\', \'Run tests\', \'execute\')',
    'tool_done(\'t4\', ' .. string.format('%q', FAILED_OUTPUT) .. ', \'failed\')',
    'advance(600)',
    'unfold()',
  },
  { name = 'asking', 'ask(\'Bash\')', 'advance(1500)' },
  { name = 'question', 'answer(\'1\')', 'elicit()', 'advance(1500)' },
  { name = 'composing', 'compose()' },
  { name = 'composer text', 'compose(' .. string.format('%q', TYPED) .. ')', 'advance(1200)' },
  { name = 'crashed', 'crash()', 'advance(1500)' },
}

local function look_named(name)
  for _, look in ipairs(LOOKS) do
    if look.name == name then return look end
  end
end

local COVERED = {
  'default dark',
  'default light',
  'default dark narrow',
  'default light narrow',
}

local KNOWN = {}

local function open(look)
  local width, height = look.width or 100, look.height or 28

  if look.real then return Terminal.open({ width = width, height = height, init = ROOT .. '/init.lua' }) end

  return Terminal.open({
    width = width,
    height = height,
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
  terminal:exec('local Scene = require(\'agent_ui.sim.scene\'); return Scene.' .. code)
end

local function boot(look)
  local terminal = open(look)

  terminal:exec('require(\'agent_ui.sim.scene\').start()')
  terminal:settle()

  return terminal
end

local function stage(terminal, steps)
  for _, code in ipairs(steps) do
    call(terminal, code)
  end

  terminal:settle()
end

local function audit(terminal)
  return Look.audit(terminal:grid(), { default = terminal.defaults.bg })
end

local function unknown(found)
  return vim.tbl_filter(function(item)
    return KNOWN[item.signature] == nil
  end, found)
end

describe('agent_ui.sim look:', function()
  local terminal

  after_each(function()
    if terminal then terminal:close() end

    terminal = nil
  end)

  it('reads the real screen the user would see', function()
    terminal = boot(LOOKS[1])

    stage(terminal, STAGES[1])

    local screen = table.concat(terminal:lines(), '\n')

    assert.is_truthy(screen:find('edit the file', 1, true))
    assert.is_truthy(screen:find('working on it', 1, true))
  end)

  describe('the auditor, on a real screen', function()
    local function mark(extra)
      terminal = boot(LOOKS[1])
      stage(terminal, { 'send(\'hi\')', 'say(\'plain words for the canary to sit on\')', 'advance(300)' })
      terminal:exec(string.format(
        [[
          vim.api.nvim_set_hl(0, 'SimBand', { fg = '#ffffff', bg = '#202020' })
          vim.api.nvim_set_hl(0, 'SimChip', { fg = '#ffffff', bg = '#505050' })
          local buf = vim.api.nvim_get_current_buf()
          local ns = vim.api.nvim_create_namespace('sim')
          local last = vim.api.nvim_buf_line_count(buf) - 1
          local text = vim.api.nvim_buf_get_lines(buf, last, last + 1, false)[1]
          vim.api.nvim_buf_set_extmark(buf, ns, last, 0, { end_col = #text, hl_group = 'SimBand', hl_eol = true, priority = 100 })
          %s
        ]],
        extra
      ))
      terminal:settle()
    end

    it('catches a patch of the wrong background inside a band', function()
      mark('vim.api.nvim_buf_set_extmark(buf, ns, last, 2, { end_col = 4, hl_group = "SimChip", priority = 9000 })')

      local found = vim.tbl_filter(function(item)
        return item.rule == 'holes' and vim.tbl_contains(item.groups, 'SimChip')
      end, audit(terminal))

      assert.is_true(#found > 0)
    end)

    it('catches a highlight group nothing defines', function()
      mark('vim.api.nvim_buf_set_extmark(buf, ns, last, 2, { end_col = 4, hl_group = "SimTypo" })')

      assert.is_true(vim.tbl_contains(terminal:undefined_groups(), 'SimTypo'))
    end)
  end)

  describe('the states the ratchet covers:', function()
    it('keeps a question and its actions on screen at every width', function()
      for _, name in ipairs(COVERED) do
        if terminal then terminal:close() end

        terminal = boot(look_named(name))
        stage(terminal, { 'send(\'hi\')', 'elicit()', 'advance(1200)' })

        local text = table.concat(terminal:lines(), '\n')

        assert.is_truthy(text:find('decline', 1, true), name .. ' hides the decline row')
        assert.is_truthy(text:find('interrupt', 1, true), name .. ' hides the interrupt row')

        stage(terminal, { 'compose()', 'advance(600)' })

        text = table.concat(terminal:lines(), '\n')

        assert.is_truthy(text:find('Which database?', 1, true), name .. ' hides the question under the composer')
        assert.is_truthy(text:find('decline', 1, true), name .. ' hides the decline row under the composer')
      end
    end)

    it('draws the thinking label legibly on every frame of its sweep', function()
      local function label_row(target)
        for row, line in ipairs(target:lines()) do
          if line:find('Thinking', 1, true) then return { row = row, column = line:find('Thinking', 1, true) } end
        end
      end

      local function check(target, where)
        local row = label_row(target).row

        assert.is_truthy(row, where .. ' hides the thinking label')

        local found = vim.tbl_filter(function(item)
          return item.row == row
        end, audit(target))

        eq('', Look.report(found, 6), where)
      end

      for _, name in ipairs(COVERED) do
        if terminal then terminal:close() end

        terminal = boot(look_named(name))
        stage(terminal, { 'send(\'hi\')', 'think(\'I should read the file first.\')', 'advance(800)' })

        check(terminal, name)
      end

      if terminal then terminal:close() end

      terminal = boot(look_named('default dark'))
      stage(terminal, { 'send(\'hi\')', 'think(\'I should read the file first.\')', 'advance(800)' })

      local colors = {}

      for frame = 1, 17 do
        stage(terminal, { 'advance(100)' })

        local row_result = label_row(terminal)
        local row, col = row_result.row, row_result.column

        assert.is_truthy(row, 'the thinking label left the screen at frame ' .. frame)
        colors[terminal:cell(row, col).fg] = true

        check(terminal, 'frame ' .. frame)
      end

      assert.is_true(vim.tbl_count(colors) > 4, 'the thinking label never brightened')
    end)

    it('draws the composer on a blank surface and keeps its counts in view', function()
      for _, name in ipairs(COVERED) do
        if terminal then terminal:close() end

        terminal = boot(look_named(name))

        stage(terminal, { 'send(\'hi\')', 'compose(' .. string.format('%q', TYPED) .. ')', 'advance(600)' })

        local text = table.concat(terminal:lines(), '\n')

        assert.is_truthy(text:find('explain lua/agent_ui/sim/scene.lua', 1, true), name .. ' hides the typed text')
        assert.is_nil(text:find('~', 1, true), name .. ' shows a tilde filler in the composer')
        assert.is_truthy(text:find('%d+c 3l'), name .. ' cuts the composer counts off the winbar')
      end
    end)
  end)

  for _, look in ipairs(LOOKS) do
    it('shows nothing unreadable, mismatched, ragged or undefined in ' .. look.name, function()
      if look.real and not Terminal.live_config(ROOT) then return pending(Terminal.NOT_LIVE) end

      terminal = boot(look)

      local report = {}

      for _, steps in ipairs(STAGES) do
        stage(terminal, steps)

        local text = Look.report(unknown(audit(terminal)), 6)

        if text ~= '' then report[#report + 1] = '[' .. steps.name .. ']\n' .. text end
      end

      local undefined = terminal:undefined_groups()

      if #undefined > 0 then report[#report + 1] = 'undefined groups: ' .. table.concat(undefined, ', ') end

      eq('', table.concat(report, '\n'))
    end)
  end
end)
