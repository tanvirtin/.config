local breath = require('ui.breath')

local eq = assert.are.same

describe('ui.breath:', function()
  it('rests on its brightest step when there is no time', function()
    eq('UiBreathWarn1', breath.group('Warn', nil))
  end)

  it('cycles its steps over one period, and repeats', function()
    local seen = {}

    for now = 0, breath.PERIOD - 1, breath.PERIOD / breath.STEPS do
      seen[#seen + 1] = breath.step(now)
    end

    eq({ 1, 2, 3, 4, 5, 6, 7, 8 }, seen)
    eq(breath.step(0), breath.step(breath.PERIOD))
  end)

  it('cycles running text between the configured success and muted colors', function()
    local hl = require('ui.hl')

    hl.override({ UiToolDone = { fg = 0x00ff00 }, UiMuted = { fg = 0x808080 } })
    eq(0x00ff00, vim.api.nvim_get_hl(0, { name = 'UiBreathRunning1' }).fg)
    eq(0x808080, vim.api.nvim_get_hl(0, { name = 'UiBreathRunning5' }).fg)
    hl.clear_overrides()
  end)

  it('defines every step of every tone, dimmest halfway through', function()
    local hl = require('ui.hl')

    for _, tint in ipairs({ 'Accent', 'Warn', 'Error', 'Info', 'Thought' }) do
      for step = 1, breath.STEPS do
        eq(false, vim.tbl_isempty(vim.api.nvim_get_hl(0, { name = 'UiBreath' .. tint .. step })))
      end
    end

    vim.api.nvim_set_hl(0, 'Normal', { fg = 0xffffff, bg = 0x000000 })
    hl.define()

    local bright = vim.api.nvim_get_hl(0, { name = 'UiBreathWarn1' }).fg
    local dim = vim.api.nvim_get_hl(0, { name = 'UiBreathWarn5' }).fg

    assert.is_true(bright % 256 >= dim % 256 and math.floor(bright / 65536) > math.floor(dim / 65536))
  end)
end)
