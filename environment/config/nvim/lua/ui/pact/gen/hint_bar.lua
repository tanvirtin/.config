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
    ['HintEntry'] = {
      ['id'] = { kind = 'id' },
      ['has_gap'] = { kind = 'bool' },
      ['shortcut'] = { kind = 'text' },
      ['label'] = { kind = 'text' },
    },
    ['HintBarModel'] = {
      ['id'] = { kind = 'id' },
      ['gap_text'] = { kind = 'text' },
      ['trailing_space'] = { kind = 'bool' },
      ['hints'] = { kind = 'list', item = { kind = 'model', name = 'HintEntry' } },
    },
  },
  ports = {
    ['HintBarPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'HintBarModel' },
      },
      intents = {},
    },
  },
  views = {
    ['HintBar'] = { ports = { { param = 'bar', port = 'HintBarPort' } } },
  },
}

local HintBar = state.define({
  name = 'HintBar',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'bar', port = 'HintBarPort' } },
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
                  ['fill'] = 'UiMuted',
                },
                children = {
                  scene.build_text(' '),
                },
              }),
              scene.build_repeat(props.bar:read('model').hints, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_branch(loop_0.has_gap, function()
                    return {
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiMuted',
                        },
                        children = {
                          scene.build_text(props.bar:read('model').gap_text),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                  scene.build_component(KeyHint, {
                    ['shortcut'] = loop_0.shortcut,
                    ['label'] = loop_0.label,
                  }, {}, nil),
                })
              end),
              scene.build_branch(props.bar:read('model').trailing_space, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text(' '),
                    },
                  }),
                }
              end, function()
                return {}
              end),
            },
          }),
        },
      }),
    })
  end,
})

local exported = { __defs = MODULE_DEFS, __manifest = MANIFEST }
exported.HintBar = HintBar
return exported
