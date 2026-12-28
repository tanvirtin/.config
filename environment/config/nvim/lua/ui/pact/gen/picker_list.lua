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
    ['StyledSpan'] = {
      ['id'] = { kind = 'id' },
      ['text'] = { kind = 'text' },
      ['has_hl'] = { kind = 'bool' },
      ['hl'] = { kind = 'text' },
    },
    ['PickerListItem'] = {
      ['id'] = { kind = 'id' },
      ['row_index'] = { kind = 'number' },
      ['show_section'] = { kind = 'bool' },
      ['section_heading'] = { kind = 'text' },
      ['show_columns'] = { kind = 'bool' },
      ['column_heading'] = { kind = 'text' },
      ['has_tree'] = { kind = 'bool' },
      ['tree'] = { kind = 'text' },
      ['icon'] = { kind = 'text' },
      ['icon_hl'] = { kind = 'text' },
      ['label_segments'] = { kind = 'list', item = { kind = 'model', name = 'StyledSpan' } },
      ['has_gap'] = { kind = 'bool' },
      ['gap'] = { kind = 'text' },
      ['tail_segments'] = { kind = 'list', item = { kind = 'model', name = 'StyledSpan' } },
    },
    ['PickerListModel'] = {
      ['id'] = { kind = 'id' },
      ['empty'] = { kind = 'bool' },
      ['items'] = { kind = 'list', item = { kind = 'model', name = 'PickerListItem' } },
    },
  },
  ports = {
    ['PickerListPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'PickerListModel' },
      },
      intents = {
        ['select'] = { { name = 'row_index', type = { kind = 'number' } } },
      },
    },
  },
  views = {
    ['PickerList'] = { ports = { { param = 'list_port', port = 'PickerListPort' } } },
  },
}

local PickerList = state.define({
  name = 'PickerList',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'list_port', port = 'PickerListPort' } },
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
              scene.build_branch(props.list_port:read('model').empty, function()
                return {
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
                          scene.build_text('  '),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiMuted',
                        },
                        children = {
                          scene.build_text('no matches'),
                        },
                      }),
                    },
                  }),
                }
              end, function()
                return {
                  scene.build_repeat(props.list_port:read('model').items, function(loop_0, _index_0)
                    local key_0 = loop_0.id
                    return scene.build_keyed(key_0, {
                      scene.build_branch(loop_0.show_section, function()
                        return {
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
                                  ['fill'] = 'UiMuted',
                                },
                                children = {
                                  scene.build_text(loop_0.section_heading),
                                },
                              }),
                            },
                          }),
                        }
                      end, function()
                        return {}
                      end),
                      scene.build_branch(loop_0.show_columns, function()
                        return {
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
                                  ['fill'] = 'UiMuted',
                                },
                                children = {
                                  scene.build_text(loop_0.column_heading),
                                },
                              }),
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
                          ['select'] = function(event, value)
                            return props.list_port:emit('select', { loop_0.row_index })
                          end,
                        },
                        children = {
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text(' '),
                            },
                          }),
                          scene.build_branch(loop_0.has_tree, function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = 'UiMuted',
                                },
                                children = {
                                  scene.build_text(loop_0.tree),
                                },
                              }),
                            }
                          end, function()
                            return {}
                          end),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = loop_0.icon_hl,
                            },
                            children = {
                              scene.build_text(loop_0.icon),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text(' '),
                            },
                          }),
                          scene.build_repeat(loop_0.label_segments, function(loop_1, _index_1)
                            local key_1 = loop_1.id
                            return scene.build_keyed(key_1, {
                              scene.build_branch(loop_1.has_hl, function()
                                return {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    attrs = {
                                      ['fill'] = loop_1.hl,
                                    },
                                    children = {
                                      scene.build_text(loop_1.text),
                                    },
                                  }),
                                }
                              end, function()
                                return {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    children = {
                                      scene.build_text(loop_1.text),
                                    },
                                  }),
                                }
                              end),
                            })
                          end),
                          scene.build_branch(loop_0.has_gap, function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                children = {
                                  scene.build_text(loop_0.gap),
                                },
                              }),
                            }
                          end, function()
                            return {}
                          end),
                          scene.build_repeat(loop_0.tail_segments, function(loop_1, _index_1)
                            local key_1 = loop_1.id
                            return scene.build_keyed(key_1, {
                              scene.build_branch(loop_1.has_hl, function()
                                return {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    attrs = {
                                      ['fill'] = loop_1.hl,
                                    },
                                    children = {
                                      scene.build_text(loop_1.text),
                                    },
                                  }),
                                }
                              end, function()
                                return {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    children = {
                                      scene.build_text(loop_1.text),
                                    },
                                  }),
                                }
                              end),
                            })
                          end),
                        },
                      }),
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
exported.PickerList = PickerList
return exported
