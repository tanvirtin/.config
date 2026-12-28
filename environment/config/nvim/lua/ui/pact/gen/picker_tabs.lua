-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}

local MANIFEST = {
  models = {
    ['PickerTabsModel'] = {
      ['id'] = { kind = 'id' },
      ['sessions_label'] = { kind = 'text' },
      ['sessions_hl'] = { kind = 'text' },
      ['agents_label'] = { kind = 'text' },
      ['agents_hl'] = { kind = 'text' },
    },
  },
  ports = {
    ['PickerTabsPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'PickerTabsModel' },
      },
      intents = {},
    },
  },
  views = {
    ['PickerTabs'] = { ports = { { param = 'tabs', port = 'PickerTabsPort' } } },
  },
}

local PickerTabs = state.define({
  name = 'PickerTabs',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'tabs', port = 'PickerTabsPort' } },
  params = { 'tabs' },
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
          ['key'] = props.tabs:read('model').id,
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
                children = {
                  scene.build_text(' '),
                },
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiTitle',
                },
                children = {
                  scene.build_text('Agent  '),
                },
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = props.tabs:read('model').sessions_hl,
                },
                children = {
                  scene.build_text(props.tabs:read('model').sessions_label),
                },
              }),
              scene.build_element('text', {
                tag = 'text',
                children = {
                  scene.build_text('    '),
                },
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = props.tabs:read('model').agents_hl,
                },
                children = {
                  scene.build_text(props.tabs:read('model').agents_label),
                },
              }),
            },
          }),
        },
      }),
    })
  end,
})

local exported = { __defs = MODULE_DEFS, __manifest = MANIFEST }
exported.PickerTabs = PickerTabs
return exported
