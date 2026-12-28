-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}
MODULE_DEFS['card'] = scene.build_element('rect', {
  tag = 'rect',
  attrs = {
    ['id'] = 'card',
    ['stroke'] = '#3b4261',
    ['rx'] = 4,
    ['padding'] = 1,
  },
})
MODULE_DEFS['dot'] = scene.build_element('circle', {
  tag = 'circle',
  attrs = {
    ['id'] = 'dot',
    ['cx'] = 8,
    ['cy'] = 8,
    ['r'] = 5,
  },
})

local MANIFEST = {
  models = {
    ['Diff'] = {
      ['path'] = { kind = 'text' },
    },
    ['ToolCall'] = {
      ['id'] = { kind = 'id' },
      ['title'] = { kind = 'text' },
      ['status'] = { kind = 'union', values = { 'pending', 'running', 'completed', 'failed' } },
      ['diffs'] = { kind = 'list', item = { kind = 'model', name = 'Diff' } },
    },
    ['Thread'] = {
      ['id'] = { kind = 'id' },
      ['tools'] = { kind = 'list', item = { kind = 'model', name = 'ToolCall' } },
    },
  },
  ports = {
    ['AgentSession'] = {
      sources = {
        ['thread'] = { kind = 'model', name = 'Thread' },
      },
      intents = {
        ['inspect_diff'] = { { name = 'call_id', type = { kind = 'id' } }, { name = 'path', type = { kind = 'text' } } },
      },
    },
  },
  views = {
    ['LiveTranscript'] = { ports = { { param = 'session', port = 'AgentSession' } } },
  },
}

local StatusBadge = state.define({
  name = 'StatusBadge',
  is_view = false,
  manifest = MANIFEST,
  ports = {},
  params = { 'status' },
  apply_defaults = function(props, host) end,
  init_state = function(props, host)
    return {}
  end,
  compute_derives = function(props, st, host)
    local dv = {}
    dv.color = (function()
      if props.status == 'failed' then
        return host.theme.error
      else
        return host.theme.success
      end
    end)()
    dv.glyph = (function()
      if props.status == 'failed' then
        return 'x'
      else
        return '*'
      end
    end)()
    return dv
  end,
  collect_defs = function(props, st, dv, host)
    local defs = scene.copy_defs(MODULE_DEFS)
    return defs
  end,
  render = function(props, st, dv, host, instance)
    return scene.build_fragment({
      scene.build_element('group', {
        tag = 'g',
        attrs = {
          ['direction'] = 'row',
          ['gap'] = 1,
        },
        children = {
          scene.build_element('svg', {
            tag = 'svg',
            attrs = {
              ['width'] = 2,
              ['height'] = 1,
              ['viewBox'] = '0 0 16 16',
              ['fallback'] = dv.glyph,
            },
            children = {
              scene.build_element('use_ref', {
                tag = 'use',
                attrs = {
                  ['href'] = '#dot',
                  ['fill'] = dv.color,
                  ['opacity'] = 0.9,
                },
              }),
            },
          }),
          scene.build_element('text', {
            tag = 'text',
            attrs = {
              ['fill'] = dv.color,
              ['font-weight'] = 'bold',
            },
            children = {
              scene.build_text(props.status),
            },
          }),
        },
      }),
    })
  end,
})

local LiveTranscript = state.define({
  name = 'LiveTranscript',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'session', port = 'AgentSession' } },
  params = { 'session' },
  apply_defaults = function(props, host) end,
  init_state = function(props, host)
    return {
      expanded = nil,
    }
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
          ['key'] = props.session:read('thread').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'column',
              ['gap'] = 0,
              ['fill'] = host.theme.normal,
            },
            children = {
              scene.build_repeat(props.session:read('thread').tools, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('rect', {
                    tag = 'rect',
                    attrs = {
                      ['style'] = '#card',
                    },
                    events = {
                      ['activate'] = function(event, value)
                        return instance:set_state(
                          'expanded',
                          (function()
                            if st.expanded == loop_0.id then
                              return nil
                            else
                              return loop_0.id
                            end
                          end)()
                        )
                      end,
                    },
                    children = {
                      scene.build_element('group', {
                        tag = 'g',
                        attrs = {
                          ['direction'] = 'row',
                          ['gap'] = 1,
                        },
                        children = {
                          scene.build_component(StatusBadge, {
                            ['status'] = loop_0.status,
                          }, {}, nil),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['font-weight'] = 'bold',
                            },
                            children = {
                              scene.build_text(loop_0.title),
                            },
                          }),
                        },
                      }),
                      scene.build_branch((st.expanded == loop_0.id), function()
                        return {
                          scene.build_repeat(loop_0.diffs, function(loop_1, _index_1)
                            local key_1 = loop_1.path
                            return scene.build_keyed(key_1, {
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = host.theme.added,
                                },
                                events = {
                                  ['inspect'] = function(event, value)
                                    return props.session:emit('inspect_diff', { loop_0.id, loop_1.path })
                                  end,
                                },
                                children = {
                                  scene.build_text(loop_1.path),
                                },
                              }),
                            })
                          end),
                        }
                      end, function()
                        return {}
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
exported.StatusBadge = StatusBadge
exported.LiveTranscript = LiveTranscript
return exported
