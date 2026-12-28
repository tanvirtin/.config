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
    ['StatusLineModel'] = {
      ['id'] = { kind = 'id' },
      ['kind'] = { kind = 'union', values = { 'held', 'loading', 'subagents', 'waiting', 'working' } },
      ['icon'] = { kind = 'text' },
      ['icon_hl'] = { kind = 'text' },
      ['lead_spans'] = { kind = 'list', item = { kind = 'model', name = 'StyledSpan' } },
      ['has_mid_space'] = { kind = 'bool' },
      ['mid_spans'] = { kind = 'list', item = { kind = 'model', name = 'StyledSpan' } },
      ['prompt_text'] = { kind = 'text' },
      ['has_elapsed'] = { kind = 'bool' },
      ['elapsed_text'] = { kind = 'text' },
      ['separator'] = { kind = 'text' },
      ['interrupt_key'] = { kind = 'text' },
      ['tail_text'] = { kind = 'text' },
    },
  },
  ports = {
    ['StatusLinePort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'StatusLineModel' },
      },
      intents = {},
    },
  },
  views = {
    ['StatusLine'] = { ports = { { param = 'status', port = 'StatusLinePort' } } },
  },
}

local StatusLine = state.define({
  name = 'StatusLine',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'status', port = 'StatusLinePort' } },
  params = { 'status' },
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
          ['key'] = props.status:read('model').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'row',
              ['gap'] = 0,
            },
            children = {
              scene.build_branch((props.status:read('model').kind == 'held'), function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = props.status:read('model').icon_hl,
                    },
                    children = {
                      scene.build_text(props.status:read('model').icon),
                    },
                  }),
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiWarn',
                    },
                    children = {
                      scene.build_text('waiting for a free turn: other sessions are running'),
                    },
                  }),
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text(' (max_running)'),
                    },
                  }),
                }
              end, function()
                return {
                  scene.build_branch((props.status:read('model').kind == 'loading'), function()
                    return {
                      scene.build_repeat(props.status:read('model').lead_spans, function(loop_0, _index_0)
                        local key_0 = loop_0.id
                        return scene.build_keyed(key_0, {
                          scene.build_branch(loop_0.has_hl, function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = loop_0.hl,
                                },
                                children = {
                                  scene.build_text(loop_0.text),
                                },
                              }),
                            }
                          end, function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                children = {
                                  scene.build_text(loop_0.text),
                                },
                              }),
                            }
                          end),
                        })
                      end),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiMuted',
                        },
                        children = {
                          scene.build_text(props.status:read('model').tail_text),
                        },
                      }),
                    }
                  end, function()
                    return {
                      scene.build_branch((props.status:read('model').kind == 'subagents'), function()
                        return {
                          scene.build_repeat(props.status:read('model').lead_spans, function(loop_0, _index_0)
                            local key_0 = loop_0.id
                            return scene.build_keyed(key_0, {
                              scene.build_branch(loop_0.has_hl, function()
                                return {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    attrs = {
                                      ['fill'] = loop_0.hl,
                                    },
                                    children = {
                                      scene.build_text(loop_0.text),
                                    },
                                  }),
                                }
                              end, function()
                                return {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    children = {
                                      scene.build_text(loop_0.text),
                                    },
                                  }),
                                }
                              end),
                            })
                          end),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiMuted',
                            },
                            children = {
                              scene.build_text(props.status:read('model').tail_text),
                            },
                          }),
                        }
                      end, function()
                        return {
                          scene.build_branch((props.status:read('model').kind == 'waiting'), function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                children = {
                                  scene.build_text(' '),
                                },
                              }),
                              scene.build_repeat(props.status:read('model').lead_spans, function(loop_0, _index_0)
                                local key_0 = loop_0.id
                                return scene.build_keyed(key_0, {
                                  scene.build_branch(loop_0.has_hl, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        attrs = {
                                          ['fill'] = loop_0.hl,
                                        },
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end),
                                })
                              end),
                              scene.build_element('text', {
                                tag = 'text',
                                children = {
                                  scene.build_text(' '),
                                },
                              }),
                              scene.build_repeat(props.status:read('model').mid_spans, function(loop_0, _index_0)
                                local key_0 = loop_0.id
                                return scene.build_keyed(key_0, {
                                  scene.build_branch(loop_0.has_hl, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        attrs = {
                                          ['fill'] = loop_0.hl,
                                        },
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end),
                                })
                              end),
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = 'UiPromptBar',
                                },
                                children = {
                                  scene.build_text(props.status:read('model').prompt_text),
                                },
                              }),
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = 'UiMuted',
                                },
                                children = {
                                  scene.build_text(' · answer the prompt, or '),
                                },
                              }),
                              scene.build_component(KeyHint, {
                                ['shortcut'] = props.status:read('model').interrupt_key,
                                ['label'] = ' to interrupt',
                              }, {}, nil),
                            }
                          end, function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                children = {
                                  scene.build_text(' '),
                                },
                              }),
                              scene.build_repeat(props.status:read('model').lead_spans, function(loop_0, _index_0)
                                local key_0 = loop_0.id
                                return scene.build_keyed(key_0, {
                                  scene.build_branch(loop_0.has_hl, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        attrs = {
                                          ['fill'] = loop_0.hl,
                                        },
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end),
                                })
                              end),
                              scene.build_branch(props.status:read('model').has_mid_space, function()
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
                              scene.build_repeat(props.status:read('model').mid_spans, function(loop_0, _index_0)
                                local key_0 = loop_0.id
                                return scene.build_keyed(key_0, {
                                  scene.build_branch(loop_0.has_hl, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        attrs = {
                                          ['fill'] = loop_0.hl,
                                        },
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end, function()
                                    return {
                                      scene.build_element('text', {
                                        tag = 'text',
                                        children = {
                                          scene.build_text(loop_0.text),
                                        },
                                      }),
                                    }
                                  end),
                                })
                              end),
                              scene.build_branch(props.status:read('model').has_elapsed, function()
                                return {
                                  scene.build_element('text', {
                                    tag = 'text',
                                    attrs = {
                                      ['fill'] = 'UiMuted',
                                    },
                                    children = {
                                      scene.build_text(props.status:read('model').elapsed_text),
                                    },
                                  }),
                                }
                              end, function()
                                return {}
                              end),
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = 'UiMuted',
                                },
                                children = {
                                  scene.build_text(props.status:read('model').separator),
                                },
                              }),
                              scene.build_component(KeyHint, {
                                ['shortcut'] = props.status:read('model').interrupt_key,
                                ['label'] = ' interrupt',
                              }, {}, nil),
                            }
                          end),
                        }
                      end),
                    }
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
exported.StatusLine = StatusLine
return exported
