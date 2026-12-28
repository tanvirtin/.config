-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}

local MANIFEST = {
  models = {
    ['WaitingRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
      ['hl'] = { kind = 'text' },
    },
    ['GrantRow'] = {
      ['id'] = { kind = 'id' },
      ['tool'] = { kind = 'text' },
      ['line'] = { kind = 'text' },
    },
    ['RuleRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
      ['hl'] = { kind = 'text' },
    },
    ['ProblemRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
    },
    ['DecisionRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
      ['hl'] = { kind = 'text' },
    },
    ['PermissionsProjection'] = {
      ['id'] = { kind = 'id' },
      ['mode_line'] = { kind = 'text' },
      ['has_policy'] = { kind = 'bool' },
      ['policy_line'] = { kind = 'text' },
      ['waiting_heading'] = { kind = 'text' },
      ['waiting'] = { kind = 'list', item = { kind = 'model', name = 'WaitingRow' } },
      ['grants_heading'] = { kind = 'text' },
      ['grants'] = { kind = 'list', item = { kind = 'model', name = 'GrantRow' } },
      ['no_grants'] = { kind = 'bool' },
      ['rules_heading'] = { kind = 'text' },
      ['rules'] = { kind = 'list', item = { kind = 'model', name = 'RuleRow' } },
      ['supported'] = { kind = 'bool' },
      ['problems'] = { kind = 'list', item = { kind = 'model', name = 'ProblemRow' } },
      ['decisions_heading'] = { kind = 'text' },
      ['decisions'] = { kind = 'list', item = { kind = 'model', name = 'DecisionRow' } },
      ['footer'] = { kind = 'text' },
    },
  },
  ports = {
    ['PermissionsPort'] = {
      sources = {
        ['model'] = { kind = 'model', name = 'PermissionsProjection' },
      },
      intents = {
        ['act_grant'] = { { name = 'tool', type = { kind = 'text' } } },
        ['act_rule'] = { { name = 'rule_id', type = { kind = 'id' } } },
      },
    },
  },
  views = {
    ['PermissionsView'] = { ports = { { param = 'perms', port = 'PermissionsPort' } } },
  },
}

local PermissionsView = state.define({
  name = 'PermissionsView',
  is_view = true,
  manifest = MANIFEST,
  ports = { { param = 'perms', port = 'PermissionsPort' } },
  params = { 'perms' },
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
          ['key'] = props.perms:read('model').id,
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
                  ['fill'] = 'UiAccent',
                },
                children = {
                  scene.build_text(props.perms:read('model').mode_line),
                },
              }),
              scene.build_branch(props.perms:read('model').has_policy, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text(props.perms:read('model').policy_line),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_element('text', {
                tag = 'text',
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiTitle',
                  ['stroke'] = 'UiSurfaceRaised',
                },
                children = {
                  scene.build_text(props.perms:read('model').waiting_heading),
                },
              }),
              scene.build_repeat(props.perms:read('model').waiting, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = loop_0.hl,
                    },
                    children = {
                      scene.build_text(loop_0.line),
                    },
                  }),
                })
              end),
              scene.build_element('text', {
                tag = 'text',
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiTitle',
                  ['stroke'] = 'UiSurfaceRaised',
                },
                children = {
                  scene.build_text(props.perms:read('model').grants_heading),
                },
              }),
              scene.build_repeat(props.perms:read('model').grants, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    events = {
                      ['act'] = function(event, value)
                        return props.perms:emit('act_grant', { loop_0.tool })
                      end,
                    },
                    children = {
                      scene.build_text(loop_0.line),
                    },
                  }),
                })
              end),
              scene.build_branch(props.perms:read('model').no_grants, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text('  none: "always" answers the agent keeps are saved below'),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_element('text', {
                tag = 'text',
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiTitle',
                  ['stroke'] = 'UiSurfaceRaised',
                },
                children = {
                  scene.build_text(props.perms:read('model').rules_heading),
                },
              }),
              scene.build_repeat(props.perms:read('model').rules, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = loop_0.hl,
                    },
                    events = {
                      ['act'] = function(event, value)
                        return props.perms:emit('act_rule', { loop_0.id })
                      end,
                    },
                    children = {
                      scene.build_text(loop_0.line),
                    },
                  }),
                })
              end),
              scene.build_branch(not props.perms:read('model').supported, function()
                return {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiMuted',
                    },
                    children = {
                      scene.build_text('  this agent does not say where it saves its rules'),
                    },
                  }),
                }
              end, function()
                return {}
              end),
              scene.build_repeat(props.perms:read('model').problems, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = 'UiWarn',
                    },
                    children = {
                      scene.build_text(loop_0.line),
                    },
                  }),
                })
              end),
              scene.build_element('text', {
                tag = 'text',
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiTitle',
                  ['stroke'] = 'UiSurfaceRaised',
                },
                children = {
                  scene.build_text(props.perms:read('model').decisions_heading),
                },
              }),
              scene.build_repeat(props.perms:read('model').decisions, function(loop_0, _index_0)
                local key_0 = loop_0.id
                return scene.build_keyed(key_0, {
                  scene.build_element('text', {
                    tag = 'text',
                    attrs = {
                      ['fill'] = loop_0.hl,
                    },
                    children = {
                      scene.build_text(loop_0.line),
                    },
                  }),
                })
              end),
              scene.build_element('text', {
                tag = 'text',
              }),
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = 'UiMuted',
                },
                children = {
                  scene.build_text(props.perms:read('model').footer),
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
exported.PermissionsView = PermissionsView
return exported
