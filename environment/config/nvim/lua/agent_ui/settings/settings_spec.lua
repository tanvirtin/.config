local object = require('core.utils.object')
local settings = require('agent_ui.settings')

local eq = assert.are.same

describe('agent_ui.settings:', function()
  local saved

  before_each(function()
    saved = {}

    for _, name in ipairs(settings.NAMES) do
      saved[name] = object.deep_copy(settings[name].data)
    end
  end)

  after_each(function()
    for _, name in ipairs(settings.NAMES) do
      settings[name].data = saved[name]
    end
  end)

  it('merges per-feature tables and hands back the rest', function()
    local rest = settings.assign({
      transcript = { fade_ms = 50 },
      keymaps = { transcript = { yank = 'Y' } },
      max_running = 2,
    })

    eq(50, settings.transcript:get('fade_ms'))
    eq('Y', settings.keymaps:get('transcript').yank)
    eq('gf', settings.keymaps:get('transcript').open)
    eq({ max_running = 2 }, rest)
  end)

  it('applies theme overrides to the transcript theme at once', function()
    local theme = require('agent_ui.transcript.theme')

    settings.assign({ theme = { prompt_icon = '>' } })

    eq('>', theme.PROMPT_ICON)
  end)

  it('reads every default without error', function()
    for _, name in ipairs(settings.NAMES) do
      settings[name]:for_each(function(key)
        assert.is_not_nil(settings[name]:get(key))
      end)
    end
  end)
end)
