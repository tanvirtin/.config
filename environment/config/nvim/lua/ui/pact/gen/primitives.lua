-- luacheck: no unused args
local scene = require('ui.pact.scene')
local state = require('ui.pact.state')

local MODULE_DEFS = {}
MODULE_DEFS['panel-card'] = scene.build_element('rect', {
  tag = 'rect',
  attrs = {
    ['id'] = 'panel-card',
    ['stroke'] = 'UiBorder',
    ['rx'] = 4,
  },
})
MODULE_DEFS['status-dot'] = scene.build_element('circle', {
  tag = 'circle',
  attrs = {
    ['id'] = 'status-dot',
    ['cx'] = 8,
    ['cy'] = 8,
    ['r'] = 5,
  },
})

local MANIFEST = {
  models = {
    ['LineRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
    },
    ['TonedRow'] = {
      ['id'] = { kind = 'id' },
      ['line'] = { kind = 'text' },
      ['hl'] = { kind = 'text' },
    },
    ['StyledSpan'] = {
      ['id'] = { kind = 'id' },
      ['text'] = { kind = 'text' },
      ['has_hl'] = { kind = 'bool' },
      ['hl'] = { kind = 'text' },
    },
  },
  ports = {},
  views = {},
}

local SectionHeader = state.define({
  name = 'SectionHeader',
  is_view = false,
  manifest = MANIFEST,
  ports = {},
  params = { 'title' },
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
      scene.build_element('text', {
        tag = 'text',
        attrs = {
          ['fill'] = 'UiTitle',
          ['stroke'] = 'UiSurfaceRaised',
        },
        children = {
          scene.build_text(props.title),
        },
      }),
    })
  end,
})

local KeyHint = state.define({
  name = 'KeyHint',
  is_view = false,
  manifest = MANIFEST,
  ports = {},
  params = { 'shortcut', 'label' },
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
              ['fill'] = 'UiAccent',
            },
            children = {
              scene.build_text(props.shortcut),
            },
          }),
          scene.build_element('text', {
            tag = 'text',
            attrs = {
              ['fill'] = 'UiMuted',
            },
            children = {
              scene.build_text(props.label),
            },
          }),
        },
      }),
    })
  end,
})

local IndentedRow = state.define({
  name = 'IndentedRow',
  is_view = false,
  manifest = MANIFEST,
  ports = {},
  params = { 'content', 'tone' },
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
              ['fill'] = props.tone,
            },
            children = {
              scene.build_text(props.content),
            },
          }),
        },
      }),
    })
  end,
})

local KeyValueRow = state.define({
  name = 'KeyValueRow',
  is_view = false,
  manifest = MANIFEST,
  ports = {},
  params = { 'label', 'value', 'has_tone', 'tone' },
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
              scene.build_text(props.label),
            },
          }),
          scene.build_element('text', {
            tag = 'text',
            children = {
              scene.build_text('  '),
            },
          }),
          scene.build_branch(props.has_tone, function()
            return {
              scene.build_element('text', {
                tag = 'text',
                attrs = {
                  ['fill'] = props.tone,
                },
                children = {
                  scene.build_text(props.value),
                },
              }),
            }
          end, function()
            return {
              scene.build_element('text', {
                tag = 'text',
                children = {
                  scene.build_text(props.value),
                },
              }),
            }
          end),
        },
      }),
    })
  end,
})

local exported = { __defs = MODULE_DEFS, __manifest = MANIFEST }
exported.SectionHeader = SectionHeader
exported.KeyHint = KeyHint
exported.IndentedRow = IndentedRow
exported.KeyValueRow = KeyValueRow
return exported
