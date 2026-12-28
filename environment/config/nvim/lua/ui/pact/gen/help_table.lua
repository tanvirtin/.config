-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}

local MANIFEST = {
  models = {
    ['HelpRow'] = {
      ['id'] = { kind = 'id' },
      ['lhs'] = { kind = 'text' },
      ['desc'] = { kind = 'text' },
    },
    ['HelpTableModel'] = {
      ['id'] = { kind = 'id' },
      ['rows'] = { kind = 'list', item = { kind = 'model', name = 'HelpRow' } },
    },
  },
  ports = {
    ['HelpTablePort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'HelpTableModel' },
      },
      intents = {},
    },
  },
  views = {
    ['HelpTable'] = { ports = { { param = 'help_port', port = 'HelpTablePort' } } },
  },
}

local HelpTable = state.define({
  name = 'HelpTable',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'help_port', port = 'HelpTablePort' } },
  params = { 'help_port' },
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
          ['key'] = props.help_port:read('model').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'column',
              ['gap'] = 0,
            },
            children = {
              scene.build_element('text', {
                tag = 'text',
                children = {
                  scene.build_text('| Key | Does |'),
                },
              }),
              scene.build_element('text', {
                tag = 'text',
                children = {
                  scene.build_text('| --- | --- |'),
                },
              }),
              scene.build_repeat(props.help_port:read('model').rows, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('group', {
                    tag = 'g',
                    attrs = {
                      ['direction'] = 'row',
                      ['gap'] = 0,
                    },
                    children = {
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text('| `'),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(loop_0.lhs),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text('` | '),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(loop_0.desc),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(' |'),
                        },
                      }),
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

local exported = { __defs = MODULE_DEFS, __manifest = MANIFEST }
exported.HelpTable = HelpTable
return exported
