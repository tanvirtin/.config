-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}
local mod_0 = state.load_module('./primitives.pact')
for def_k, def_v in pairs(mod_0.__defs or {}) do
  MODULE_DEFS[def_k] = def_v
end
local KeyHint = mod_0.KeyHint

local MANIFEST = {
  models = {
    ['StyledSpan'] = {
      ['id'] = { kind = 'id' },
      ['text'] = { kind = 'text' },
      ['has_hl'] = { kind = 'bool' },
      ['hl'] = { kind = 'text' },
    },
    ['WinbarHintsModel'] = {
      ['id'] = { kind = 'id' },
      ['write_key'] = { kind = 'text' },
      ['sessions_key'] = { kind = 'text' },
      ['help_key'] = { kind = 'text' },
    },
    ['WinbarStickyModel'] = {
      ['id'] = { kind = 'id' },
      ['head'] = { kind = 'text' },
      ['body'] = { kind = 'text' },
    },
    ['WinbarStatusModel'] = {
      ['id'] = { kind = 'id' },
      ['spans'] = { kind = 'list', item = { kind = 'model', name = 'StyledSpan' } },
    },
  },
  ports = {
    ['WinbarHintsPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'WinbarHintsModel' },
      },
      intents = {},
    },
    ['WinbarStickyPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'WinbarStickyModel' },
      },
      intents = {},
    },
    ['WinbarStatusPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'WinbarStatusModel' },
      },
      intents = {},
    },
  },
  views = {
    ['WinbarHints'] = { ports = { { param = 'bar', port = 'WinbarHintsPort' } } },
    ['WinbarSticky'] = { ports = { { param = 'bar', port = 'WinbarStickyPort' } } },
    ['WinbarStatus'] = { ports = { { param = 'bar', port = 'WinbarStatusPort' } } },
  },
}

local WinbarHints = state.define({
  name = 'WinbarHints',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'bar', port = 'WinbarHintsPort' } },
  params = { 'bar' },
  apply_defaults = function(props, host) end,
  init_state = function(props, host)
    return {}
  end,
  compute_derives = function(props, st, host)
    local dv = {}
    return dv
  end,
  collect_defs = function(props, st, dv, host)
    local defs = scene.copy_defs(MODULE_DEFS)
    return defs
  end,
  render = function(props, st, dv, host, instance)
    return scene.build_fragment({
      scene.build_element('buffer', {
        tag = 'buffer',
        attrs = {
          ['mode'] = 'generated',
          ['key'] = props.bar:read('model').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'row',
              ['gap'] = 0,
            },
            children = {
              scene.build_component(KeyHint, {
                ['shortcut'] = props.bar:read('model').write_key,
                ['label'] = 'write to this session   ',
              }, {}, nil),
              scene.build_component(KeyHint, {
                ['shortcut'] = props.bar:read('model').sessions_key,
                ['label'] = 'sessions   ',
              }, {}, nil),
              scene.build_component(KeyHint, {
                ['shortcut'] = props.bar:read('model').help_key,
                ['label'] = 'keys',
              }, {}, nil),
            },
          }),
        },
      }),
    })
  end,
})

local WinbarSticky = state.define({
  name = 'WinbarSticky',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'bar', port = 'WinbarStickyPort' } },
  params = { 'bar' },
  apply_defaults = function(props, host) end,
  init_state = function(props, host)
    return {}
  end,
  compute_derives = function(props, st, host)
    local dv = {}
    return dv
  end,
  collect_defs = function(props, st, dv, host)
    local defs = scene.copy_defs(MODULE_DEFS)
    return defs
  end,
  render = function(props, st, dv, host, instance)
    return scene.build_fragment({
      scene.build_element('buffer', {
        tag = 'buffer',
        attrs = {
          ['mode'] = 'generated',
          ['key'] = props.bar:read('model').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'row',
              ['gap'] = 0,
            },
            children = {
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiPromptBar',
                },
                children = {
                  scene.build_text(props.bar:read('model').head),
                },
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiMuted',
                },
                children = {
                  scene.build_text(props.bar:read('model').body),
                },
              }),
            },
          }),
        },
      }),
    })
  end,
})

local WinbarStatus = state.define({
  name = 'WinbarStatus',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'bar', port = 'WinbarStatusPort' } },
  params = { 'bar' },
  apply_defaults = function(props, host) end,
  init_state = function(props, host)
    return {}
  end,
  compute_derives = function(props, st, host)
    local dv = {}
    return dv
  end,
  collect_defs = function(props, st, dv, host)
    local defs = scene.copy_defs(MODULE_DEFS)
    return defs
  end,
  render = function(props, st, dv, host, instance)
    return scene.build_fragment({
      scene.build_element('buffer', {
        tag = 'buffer',
        attrs = {
          ['mode'] = 'generated',
          ['key'] = props.bar:read('model').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'row',
              ['gap'] = 0,
            },
            children = {
              scene.build_repeat(props.bar:read('model').spans, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_branch(loop_0.has_hl, function()
                    return {
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = loop_0.hl,
                        },
                        children = {
                          scene.build_text(loop_0.text),
                        },
                      }),
                    }
                  end, function()
                    return {
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(loop_0.text),
                        },
                      }),
                    }
                  end),
                })
              end),
            },
          }),
        },
      }),
    })
  end,
})

local exported = { __defs = MODULE_DEFS, __manifest = MANIFEST }
exported.WinbarHints = WinbarHints
exported.WinbarSticky = WinbarSticky
exported.WinbarStatus = WinbarStatus
return exported
