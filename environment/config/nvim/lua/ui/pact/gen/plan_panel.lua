-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}

local MANIFEST = {
  models = {
    ['PlanStep'] = {
      ['id'] = { kind = 'id' },
      ['prefix'] = { kind = 'text' },
      ['prefix_hl'] = { kind = 'text' },
      ['content'] = { kind = 'text' },
      ['completed'] = { kind = 'bool' },
    },
    ['PlanPanelModel'] = {
      ['id'] = { kind = 'id' },
      ['title'] = { kind = 'text' },
      ['steps'] = { kind = 'list', item = { kind = 'model', name = 'PlanStep' } },
    },
  },
  ports = {
    ['PlanPanelPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'PlanPanelModel' },
      },
      intents = {},
    },
  },
  views = {
    ['PlanPanel'] = { ports = { { param = 'panel', port = 'PlanPanelPort' } } },
  },
}

local PlanPanel = state.define({
  name = 'PlanPanel',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'panel', port = 'PlanPanelPort' } },
  params = { 'panel' },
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
          ['key'] = props.panel:read('model').id,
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
                  scene.build_text(props.panel:read('model').title),
                },
              }),
              scene.build_repeat(props.panel:read('model').steps, function(loop_0, _index_0)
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
                        attrs = {
                          ['fill'] = loop_0.prefix_hl,
                        },
                        children = {
                          scene.build_text(loop_0.prefix),
                        },
                      }),
                      scene.build_branch(loop_0.completed, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiMuted',
                            },
                            children = {
                              scene.build_text(loop_0.content),
                            },
                          }),
                        }
                      end, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text(loop_0.content),
                            },
                          }),
                        }
                      end),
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
exported.PlanPanel = PlanPanel
return exported
