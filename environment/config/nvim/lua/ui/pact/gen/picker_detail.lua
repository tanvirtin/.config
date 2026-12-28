-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}
local mod_0 = state.load_module('./primitives.pact')
for def_k, def_v in pairs(mod_0.__defs or {}) do
  MODULE_DEFS[def_k] = def_v
end
local KeyValueRow = mod_0.KeyValueRow

local MANIFEST = {
  models = {
    ['LineRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
    },
    ['DetailField'] = {
      ['id'] = { kind = 'id' },
      ['label'] = { kind = 'text' },
      ['value'] = { kind = 'text' },
      ['has_tone'] = { kind = 'bool' },
      ['tone'] = { kind = 'text' },
    },
    ['PickerDetailModel'] = {
      ['id'] = { kind = 'id' },
      ['has_title'] = { kind = 'bool' },
      ['title'] = { kind = 'text' },
      ['paragraphs'] = { kind = 'list', item = { kind = 'model', name = 'LineRow' } },
      ['fields'] = { kind = 'list', item = { kind = 'model', name = 'DetailField' } },
      ['has_warning'] = { kind = 'bool' },
      ['warning'] = { kind = 'text' },
      ['has_empty'] = { kind = 'bool' },
      ['empty_text'] = { kind = 'text' },
    },
  },
  ports = {
    ['PickerDetailPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'PickerDetailModel' },
      },
      intents = {},
    },
  },
  views = {
    ['PickerDetail'] = { ports = { { param = 'detail', port = 'PickerDetailPort' } } },
  },
}

local PickerDetail = state.define({
  name = 'PickerDetail',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'detail', port = 'PickerDetailPort' } },
  params = { 'detail' },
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
          ['key'] = props.detail:read('model').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'column',
              ['gap'] = 0,
            },
            children = {
              scene.build_branch(props.detail:read('model').has_title, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiTitle',
                    },
                    children = {
                      scene.build_text(props.detail:read('model').title),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_repeat(props.detail:read('model').paragraphs, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text(loop_0.line),
                    },
                  }),
                })
              end),
              scene.build_repeat(props.detail:read('model').fields, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_component(KeyValueRow, {
                    ['label'] = loop_0.label,
                    ['value'] = loop_0.value,
                    ['has_tone'] = loop_0.has_tone,
                    ['tone'] = loop_0.tone,
                  }, {}, nil),
                })
              end),
              scene.build_branch(props.detail:read('model').has_warning, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiWarn',
                    },
                    children = {
                      scene.build_text(props.detail:read('model').warning),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_branch(props.detail:read('model').has_empty, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text(props.detail:read('model').empty_text),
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
exported.PickerDetail = PickerDetail
return exported
