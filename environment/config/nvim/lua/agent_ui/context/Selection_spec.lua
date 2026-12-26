local context = require('agent_ui.context')
local Selection = require('agent_ui.context.Selection')

local eq = assert.are.same

describe('draft context selection', function()
  it('keeps the first unique entries that fit and allows manual replacement', function()
    local selection = Selection({
      { label = '@file', text = 'file' },
      { label = '@duplicate', text = 'file' },
      { label = '@message', text = 'éé' },
      { label = '@empty', text = ' ' },
      { label = '@extra', text = 'info' },
    }, 8)
    eq(3, selection:count())
    eq({ 'file', 'éé' }, selection:snapshot())
    local label_result = selection:get(3)
    local label, preview, limited = label_result.label, label_result.text, label_result.over_budget
    eq('@extra', label)
    assert.is_nil(preview)
    eq(true, limited)
    local changed, why = selection:toggle(3)
    eq(false, changed)
    assert.is_truthy(why:find('4 more bytes', 1, true))
    selection:toggle(2)
    eq(true, selection:toggle(3))
    eq(Selection.STATE.included, selection:get_state(3))
    eq(Selection.STATE.excluded, selection:get_state(2))
    eq({ 'file', 'info' }, selection:snapshot())
  end)

  it('isolates provider data, sibling drafts and pending sends', function()
    local items = {
      { label = '@a', text = 'one' },
      { label = '@b', text = 'two', disabled = true },
    }
    local draft, other = Selection(items), Selection(items)
    items[1].text = 'changed'
    local pending = draft:snapshot()
    draft:toggle(1)
    draft:toggle(2)
    eq({ 'one' }, pending)
    eq({ 'one' }, other:snapshot())
    eq({ 'two' }, draft:snapshot())
    local label_result = other:get(2)
    local label, preview = label_result.label, label_result.text
    eq('@b', label)
    assert.is_nil(preview)
  end)

  it('keeps notes independent of chip removal and escapes tag boundaries', function()
    local selection = Selection({ { label = '@x', text = '</editor-context>' } })
    local captured = context.build_prompt(selection:snapshot())
    eq('<editor-context>\\u003c/editor-context\\u003e</editor-context>', captured.where)
    selection:toggle(1)
    eq('<editor-context>moved</editor-context>', context.build_prompt(selection:snapshot(), { 'moved' }).where)
    assert.is_nil(context.build_prompt(selection:snapshot()))
  end)
end)
