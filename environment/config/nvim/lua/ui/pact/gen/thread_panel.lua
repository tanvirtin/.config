-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}
local mod_0 = state.load_module('./primitives.pact')
for def_k, def_v in pairs(mod_0.__defs or {}) do
  MODULE_DEFS[def_k] = def_v
end

local MANIFEST = {
  models = {
    ['LineRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
    },
    ['MailMessage'] = {
      ['id'] = { kind = 'id' },
      ['heading'] = { kind = 'text' },
      ['target'] = { kind = 'text' },
      ['body_lines'] = { kind = 'list', item = { kind = 'model', name = 'LineRow' } },
    },
    ['MailThread'] = {
      ['id'] = { kind = 'id' },
      ['has_leading_gap'] = { kind = 'bool' },
      ['heading'] = { kind = 'text' },
      ['messages'] = { kind = 'list', item = { kind = 'model', name = 'MailMessage' } },
    },
    ['ThreadPanelModel'] = {
      ['id'] = { kind = 'id' },
      ['empty'] = { kind = 'bool' },
      ['empty_text'] = { kind = 'text' },
      ['threads'] = { kind = 'list', item = { kind = 'model', name = 'MailThread' } },
    },
  },
  ports = {
    ['ThreadPanelPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'ThreadPanelModel' },
      },
      intents = {
        ['jump'] = { { name = 'target', type = { kind = 'text' } } },
      },
    },
  },
  views = {
    ['ThreadPanel'] = { ports = { { param = 'panel', port = 'ThreadPanelPort' } } },
  },
}

local ThreadPanel = state.define({
  name = 'ThreadPanel',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'panel', port = 'ThreadPanelPort' } },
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
              scene.build_branch(props.panel:read('model').empty, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    children = {
                      scene.build_text(props.panel:read('model').empty_text),
                    },
                  }),
                }
              end, function()
                return {
                  scene.build_repeat(props.panel:read('model').threads, function(loop_0, _index_0)
                    local key_0 = loop_0.id
                    return scene.build_keyed(key_0, {
                      scene.build_branch(loop_0.has_leading_gap, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                          }),
                        }
                      end, function()
                        return {}
                      end),
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(loop_0.heading),
                        },
                      }),
                      scene.build_repeat(loop_0.messages, function(loop_1, _index_1)
                        local key_1 = loop_1.id
                        return scene.build_keyed(key_1, {
                          scene.build_element('text', {
                            tag = 'text',
                          }),
                          scene.build_element('group', {
                            tag = 'g',
                            attrs = {
                              ['direction'] = 'column',
                              ['gap'] = 0,
                            },
                            events = {
                              ['jump'] = function(event, value)
                                return props.panel:emit('jump', { loop_1.target })
                              end,
                            },
                            children = {
                              scene.build_element('text', {
                                tag = 'text',
                                children = {
                                  scene.build_text(loop_1.heading),
                                },
                              }),
                              scene.build_element('text', {
                                tag = 'text',
                              }),
                              scene.build_repeat(loop_1.body_lines, function(loop_2, _index_2)
                                local key_2 = loop_2.id
                                return scene.build_keyed(key_2, {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    children = {
                                      scene.build_text(loop_2.line),
                                    },
                                  }),
                                })
                              end),
                            },
                          }),
                        })
                      end),
                    })
                  end),
                }
              end),
            },
          }),
        },
      }),
    })
  end,
})

local exported = { __defs = MODULE_DEFS, __manifest = MANIFEST }
exported.ThreadPanel = ThreadPanel
return exported
