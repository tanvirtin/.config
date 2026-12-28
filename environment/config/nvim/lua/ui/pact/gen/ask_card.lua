-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}

local MANIFEST = {
  models = {
    ['AskChoice'] = {
      ['id'] = { kind = 'id' },
      ['key_label'] = { kind = 'text' },
      ['has_check'] = { kind = 'bool' },
      ['check_text'] = { kind = 'text' },
      ['label_text'] = { kind = 'text' },
      ['has_description'] = { kind = 'bool' },
      ['description_text'] = { kind = 'text' },
    },
    ['AskCardModel'] = {
      ['id'] = { kind = 'id' },
      ['kind'] = { kind = 'union', values = { 'permission', 'elicitation' } },
      ['icon'] = { kind = 'text' },
      ['icon_hl'] = { kind = 'text' },
      ['has_asker'] = { kind = 'bool' },
      ['asker'] = { kind = 'text' },
      ['prompt_text'] = { kind = 'text' },
      ['has_step'] = { kind = 'bool' },
      ['step_text'] = { kind = 'text' },
      ['step_bar'] = { kind = 'text' },
      ['has_more'] = { kind = 'bool' },
      ['more_text'] = { kind = 'text' },
      ['has_label'] = { kind = 'bool' },
      ['label_text'] = { kind = 'text' },
      ['has_url'] = { kind = 'bool' },
      ['url_text'] = { kind = 'text' },
      ['has_writing'] = { kind = 'bool' },
      ['writing_text'] = { kind = 'text' },
      ['has_error'] = { kind = 'bool' },
      ['error_text'] = { kind = 'text' },
      ['decline_key'] = { kind = 'text' },
      ['interrupt_key'] = { kind = 'text' },
      ['choices'] = { kind = 'list', item = { kind = 'model', name = 'AskChoice' } },
    },
  },
  ports = {
    ['AskCardPort'] = {
      sources = {
        ['card'] = { kind = 'model', name = 'AskCardModel' },
      },
      intents = {
        ['choose'] = { { name = 'key_label', type = { kind = 'text' } } },
        ['decline'] = {},
        ['interrupt'] = {},
      },
    },
  },
  views = {
    ['AskCard'] = { ports = { { param = 'ask', port = 'AskCardPort' } } },
  },
}

local AskCard = state.define({
  name = 'AskCard',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'ask', port = 'AskCardPort' } },
  params = { 'ask' },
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
          ['key'] = props.ask:read('card').id,
        },
        children = {
          scene.build_element('group', {
            tag = 'g',
            attrs = {
              ['direction'] = 'column',
              ['gap'] = 0,
            },
            children = {
              scene.build_branch((props.ask:read('card').kind == 'permission'), function()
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
                        attrs = {
                          ['fill'] = props.ask:read('card').icon_hl,
                        },
                        children = {
                          scene.build_text(props.ask:read('card').icon),
                        },
                      }),
                      scene.build_branch(props.ask:read('card').has_asker, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiAccent',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').asker),
                            },
                          }),
                        }
                      end, function()
                        return {}
                      end),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiWarn',
                        },
                        children = {
                          scene.build_text('Allow '),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiPromptBar',
                        },
                        children = {
                          scene.build_text(props.ask:read('card').prompt_text),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiWarn',
                        },
                        children = {
                          scene.build_text('?'),
                        },
                      }),
                      scene.build_branch(props.ask:read('card').has_more, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiMuted',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').more_text),
                            },
                          }),
                        }
                      end, function()
                        return {}
                      end),
                    },
                  }),
                  scene.build_repeat(props.ask:read('card').choices, function(loop_0, _index_0)
                    local key_0 = loop_0.id
                    return scene.build_keyed(key_0, {
                      scene.build_element('group', {
                        tag = 'g',
                        attrs = {
                          ['direction'] = 'row',
                          ['gap'] = 0,
                        },
                        events = {
                          ['activate'] = function(event, value)
                            return props.ask:emit('choose', { loop_0.key_label })
                          end,
                        },
                        children = {
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text('   '),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiAccent',
                            },
                            children = {
                              scene.build_text(loop_0.key_label),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text(loop_0.label_text),
                            },
                          }),
                        },
                      }),
                    })
                  end),
                  scene.build_element('group', {
                    tag = 'g',
                    attrs = {
                      ['direction'] = 'row',
                      ['gap'] = 0,
                    },
                    events = {
                      ['interrupt'] = function(event, value)
                        return props.ask:emit('interrupt', {})
                      end,
                    },
                    children = {
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text('   '),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiAccent',
                        },
                        children = {
                          scene.build_text(props.ask:read('card').interrupt_key),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiMuted',
                        },
                        children = {
                          scene.build_text(' interrupt'),
                        },
                      }),
                    },
                  }),
                }
              end, function()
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
                        attrs = {
                          ['fill'] = props.ask:read('card').icon_hl,
                        },
                        children = {
                          scene.build_text(props.ask:read('card').icon),
                        },
                      }),
                      scene.build_branch(props.ask:read('card').has_asker, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiAccent',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').asker),
                            },
                          }),
                        }
                      end, function()
                        return {}
                      end),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiPromptBar',
                        },
                        children = {
                          scene.build_text(props.ask:read('card').prompt_text),
                        },
                      }),
                      scene.build_branch(props.ask:read('card').has_step, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiMuted',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').step_text),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiAccent',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').step_bar),
                            },
                          }),
                        }
                      end, function()
                        return {}
                      end),
                      scene.build_branch(props.ask:read('card').has_more, function()
                        return {
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiMuted',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').more_text),
                            },
                          }),
                        }
                      end, function()
                        return {}
                      end),
                    },
                  }),
                  scene.build_branch(props.ask:read('card').has_label, function()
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
                              scene.build_text('   '),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiWarn',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').label_text),
                            },
                          }),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                  scene.build_branch(props.ask:read('card').has_url, function()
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
                              scene.build_text('   '),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiPath',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').url_text),
                            },
                          }),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                  scene.build_branch(props.ask:read('card').has_writing, function()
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
                              scene.build_text('   '),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiMuted',
                            },
                            children = {
                              scene.build_text('write '),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiPromptBar',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').writing_text),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiMuted',
                            },
                            children = {
                              scene.build_text(' in the composer, or close it to go back'),
                            },
                          }),
                        },
                      }),
                    }
                  end, function()
                    return {}
                  end),
                  scene.build_repeat(props.ask:read('card').choices, function(loop_0, _index_0)
                    local key_0 = loop_0.id
                    return scene.build_keyed(key_0, {
                      scene.build_element('group', {
                        tag = 'g',
                        attrs = {
                          ['direction'] = 'row',
                          ['gap'] = 0,
                        },
                        events = {
                          ['activate'] = function(event, value)
                            return props.ask:emit('choose', { loop_0.key_label })
                          end,
                        },
                        children = {
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text('   '),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiAccent',
                            },
                            children = {
                              scene.build_text(loop_0.key_label),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text(' '),
                            },
                          }),
                          scene.build_branch(loop_0.has_check, function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = 'UiAccent',
                                },
                                children = {
                                  scene.build_text(loop_0.check_text),
                                },
                              }),
                            }
                          end, function()
                            return {}
                          end),
                          scene.build_element('text', {
                            tag = 'text',
                            children = {
                              scene.build_text(loop_0.label_text),
                            },
                          }),
                          scene.build_branch(loop_0.has_description, function()
                            return {
                              scene.build_element('text', {
                                tag = 'text',
                                attrs = {
                                  ['fill'] = 'UiMuted',
                                },
                                children = {
                                  scene.build_text(loop_0.description_text),
                                },
                              }),
                            }
                          end, function()
                            return {}
                          end),
                        },
                      }),
                    })
                  end),
                  scene.build_branch(props.ask:read('card').has_error, function()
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
                              scene.build_text('   '),
                            },
                          }),
                          scene.build_element('text', {
                            tag = 'text',
                            attrs = {
                              ['fill'] = 'UiWarn',
                            },
                            children = {
                              scene.build_text(props.ask:read('card').error_text),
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
                    children = {
                      scene.build_element('text', {
                        tag = 'text',
                        children = {
                          scene.build_text('   '),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiAccent',
                        },
                        events = {
                          ['decline'] = function(event, value)
                            return props.ask:emit('decline', {})
                          end,
                        },
                        children = {
                          scene.build_text(props.ask:read('card').decline_key),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiMuted',
                        },
                        children = {
                          scene.build_text(' decline   '),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiAccent',
                        },
                        events = {
                          ['interrupt'] = function(event, value)
                            return props.ask:emit('interrupt', {})
                          end,
                        },
                        children = {
                          scene.build_text(props.ask:read('card').interrupt_key),
                        },
                      }),
                      scene.build_element('text', {
                        tag = 'text',
                        attrs = {
                          ['fill'] = 'UiMuted',
                        },
                        children = {
                          scene.build_text(' interrupt'),
                        },
                      }),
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
exported.AskCard = AskCard
return exported
