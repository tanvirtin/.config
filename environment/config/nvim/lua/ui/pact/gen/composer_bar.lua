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
    ['ComposerHint'] = {
      ['id'] = { kind = 'id' },
      ['shortcut'] = { kind = 'text' },
      ['label'] = { kind = 'text' },
    },
    ['ChipBarModel'] = {
      ['id'] = { kind = 'id' },
      ['chips'] = { kind = 'list', item = { kind = 'model', name = 'StyledSpan' } },
    },
    ['ComposerBarModel'] = {
      ['id'] = { kind = 'id' },
      ['has_session'] = { kind = 'bool' },
      ['session_label'] = { kind = 'text' },
      ['has_mode'] = { kind = 'bool' },
      ['mode_label'] = { kind = 'text' },
      ['chips'] = { kind = 'list', item = { kind = 'model', name = 'StyledSpan' } },
      ['has_queue'] = { kind = 'bool' },
      ['queue_label'] = { kind = 'text' },
      ['has_external'] = { kind = 'bool' },
      ['has_answering'] = { kind = 'bool' },
      ['answering_label'] = { kind = 'text' },
      ['has_waiting'] = { kind = 'bool' },
      ['waiting_label'] = { kind = 'text' },
      ['has_spacer'] = { kind = 'bool' },
      ['hints'] = { kind = 'list', item = { kind = 'model', name = 'ComposerHint' } },
    },
  },
  ports = {
    ['ChipBarPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'ChipBarModel' },
      },
      intents = {},
    },
    ['ComposerBarPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'ComposerBarModel' },
      },
      intents = {},
    },
  },
  views = {
    ['ChipBar'] = { ports = { { param = 'bar', port = 'ChipBarPort' } } },
    ['ComposerBar'] = { ports = { { param = 'bar', port = 'ComposerBarPort' } } },
  },
}

local ChipBar = state.define({
  name = 'ChipBar',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'bar', port = 'ChipBarPort' } },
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
              scene.build_repeat(props.bar:read('model').chips, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = loop_0.hl,
                    },
                    children = {
                      scene.build_text(loop_0.text),
                    },
                  }),
                })
              end),
            },
          }),
        },
      }),
    })
  end,
})

local ComposerBar = state.define({
  name = 'ComposerBar',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'bar', port = 'ComposerBarPort' } },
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
              scene.build_branch(props.bar:read('model').has_session, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiTitle',
                    },
                    children = {
                      scene.build_text(props.bar:read('model').session_label),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_branch(props.bar:read('model').has_mode, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiAccent',
                    },
                    children = {
                      scene.build_text(props.bar:read('model').mode_label),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_repeat(props.bar:read('model').chips, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = loop_0.hl,
                    },
                    children = {
                      scene.build_text(loop_0.text),
                    },
                  }),
                })
              end),
              scene.build_branch(props.bar:read('model').has_queue, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text(props.bar:read('model').queue_label),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_branch(props.bar:read('model').has_external, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiWarn',
                    },
                    children = {
                      scene.build_text('⇄ also driven elsewhere: sending forks it '),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_branch(props.bar:read('model').has_answering, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiWarn',
                    },
                    children = {
                      scene.build_text(props.bar:read('model').answering_label),
                    },
                  }),
                }
              end, function()
                return {
                  scene.build_branch(props.bar:read('model').has_waiting, function()
                    return {
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiWarn',
                        },
                        children = {
                          scene.build_text(props.bar:read('model').waiting_label),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                }
              end),
              scene.build_branch(props.bar:read('model').has_spacer, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    children = {
                      scene.build_text(' '),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_repeat(props.bar:read('model').hints, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_component(KeyHint, {
                    ['shortcut'] = loop_0.shortcut,
                    ['label'] = loop_0.label,
                  }, {}, nil),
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
exported.ChipBar = ChipBar
exported.ComposerBar = ComposerBar
return exported
