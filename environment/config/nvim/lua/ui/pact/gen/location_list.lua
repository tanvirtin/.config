-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}

local MANIFEST = {
  models = {
    ['LocationEntry'] = {
      ['id'] = { kind = 'id' },
      ['item_index'] = { kind = 'number' },
      ['show_header'] = { kind = 'bool' },
      ['header'] = { kind = 'text' },
      ['where'] = { kind = 'text' },
      ['body'] = { kind = 'text' },
    },
    ['LocationListModel'] = {
      ['id'] = { kind = 'id' },
      ['heading'] = { kind = 'text' },
      ['entries'] = { kind = 'list', item = { kind = 'model', name = 'LocationEntry' } },
    },
  },
  ports = {
    ['LocationListPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'LocationListModel' },
      },
      intents = {
        ['open_item'] = { { name = 'item_index', type = { kind = 'number' } } },
      },
    },
  },
  views = {
    ['LocationList'] = { ports = { { param = 'list_port', port = 'LocationListPort' } } },
  },
}

local LocationList = state.define({
  name = 'LocationList',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'list_port', port = 'LocationListPort' } },
  params = { 'list_port' },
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
          ['key'] = props.list_port:read('model').id,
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
                attrs = {
                  ['fill'] = 'UiTitle',
                },
                children = {
                  scene.build_text(props.list_port:read('model').heading),
                },
              }),
              scene.build_repeat(props.list_port:read('model').entries, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_branch(loop_0.show_header, function()
                    return {
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiPath',
                        },
                        children = {
                          scene.build_text(loop_0.header),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                  scene.build_element('group', {
                    tag = 'g',
                    attrs = {
                      ['direction'] = 'row',
                      ['gap'] = 0,
                    },
                    events = {
                      ['open'] = function(event, value)
                        return props.list_port:emit('open_item', { loop_0.item_index })
                      end,
                    },
                    children = {
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiLineNr',
                        },
                        children = {
                          scene.build_text(loop_0.where),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(loop_0.body),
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
exported.LocationList = LocationList
return exported
