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
    ['ReferenceRow'] = {
      ['id'] = { kind = 'id' },
      ['ref_index'] = { kind = 'number' },
      ['line'] = { kind = 'text' },
    },
    ['InfoLensModel'] = {
      ['id'] = { kind = 'id' },
      ['has_hover'] = { kind = 'bool' },
      ['hover_lines'] = { kind = 'list', item = { kind = 'model', name = 'LineRow' } },
      ['hover_truncated'] = { kind = 'bool' },
      ['has_refs'] = { kind = 'bool' },
      ['refs_heading'] = { kind = 'text' },
      ['refs'] = { kind = 'list', item = { kind = 'model', name = 'ReferenceRow' } },
      ['has_more_refs'] = { kind = 'bool' },
      ['more_refs_text'] = { kind = 'text' },
    },
  },
  ports = {
    ['InfoLensPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'InfoLensModel' },
      },
      intents = {
        ['open_ref'] = { { name = 'ref_index', type = { kind = 'number' } } },
      },
    },
  },
  views = {
    ['InfoLens'] = { ports = { { param = 'info', port = 'InfoLensPort' } } },
  },
}

local InfoLens = state.define({
  name = 'InfoLens',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'info', port = 'InfoLensPort' } },
  params = { 'info' },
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
          ['key'] = props.info:read('model').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'column',
              ['gap'] = 0,
            },
            children = {
              scene.build_branch(props.info:read('model').has_hover, function()
                return {
                  scene.build_repeat(props.info:read('model').hover_lines, function(loop_0, _index_0)
                    local key_0 = loop_0.id
                    return scene.build_keyed(key_0, {
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(loop_0.line),
                        },
                      }),
                    })
                  end),
                  scene.build_branch(props.info:read('model').hover_truncated, function()
                    return {
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text('…'),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                }
              end, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    children = {
                      scene.build_text('*No hover information*'),
                    },
                  }),
                }
              end),
              scene.build_element('text', {
                tag = 'text',
              }),
              scene.build_branch(props.info:read('model').has_refs, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    children = {
                      scene.build_text(props.info:read('model').refs_heading),
                    },
                  }),
                  scene.build_repeat(props.info:read('model').refs, function(loop_0, _index_0)
                    local key_0 = loop_0.id
                    return scene.build_keyed(key_0, {
                      scene.build_element('text', {
                        tag = 'text',
                        events = {
                          ['open'] = function(event, value)
                            return props.info:emit('open_ref', { loop_0.ref_index })
                          end,
                        },
                        children = {
                          scene.build_text(loop_0.line),
                        },
                      }),
                    })
                  end),
                  scene.build_branch(props.info:read('model').has_more_refs, function()
                    return {
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text(props.info:read('model').more_refs_text),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                }
              end, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    children = {
                      scene.build_text('*Not used anywhere else*'),
                    },
                  }),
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
exported.InfoLens = InfoLens
return exported
