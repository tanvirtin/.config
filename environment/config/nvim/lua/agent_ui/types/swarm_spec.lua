local swarm = require('agent_ui.types.swarm')

describe('agent_ui.types.swarm:', function()
  it('briefs a lead on its goal and on the session tools it splits the work with', function()
    local brief = swarm.brief('  make the picker the swarm console  ')

    assert.is_truthy(brief:find('\n\nmake the picker the swarm console\n\n', 1, true))

    for _, tool in ipairs({ 'session_new', 'session_message', 'session_wait' }) do
      assert.is_truthy(brief:find(tool, 1, true), tool)
    end
  end)

  it('turns /swarm with a goal into the brief, and a bare /swarm into one on this conversation', function()
    assert.are.same(swarm.brief('fix the picker'), swarm.expand('/swarm fix the picker'))
    assert.are.same(swarm.brief('fix the picker'), swarm.expand('  /swarm\nfix the picker  '))
    assert.are.same(swarm.brief(nil), swarm.expand('/swarm'))
    assert.is_truthy(swarm.expand('/swarm'):find(swarm.CONVERSATION, 1, true))
  end)

  it('leaves any other prompt alone', function()
    assert.is_nil(swarm.expand('/swarmy thing'))
    assert.is_nil(swarm.expand('please /swarm this'))
    assert.is_nil(swarm.expand('/review'))
  end)

  it('reads a brief back to the goal it was written for, so the transcript can show what was typed', function()
    assert.are.same('split the picker work', swarm.parse(swarm.brief('split the picker work')))
    assert.are.same('a\nmulti line goal', swarm.parse(swarm.brief('a\nmulti line goal')))
    assert.are.same('', swarm.parse(swarm.expand('/swarm')))
    assert.is_nil(swarm.parse('You lead a swarm, sort of'))
    assert.is_nil(swarm.parse(nil))
  end)
end)
