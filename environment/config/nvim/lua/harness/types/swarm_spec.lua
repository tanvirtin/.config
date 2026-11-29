local swarm = require('harness.types.swarm')

describe('harness.types.swarm:', function()
  it('briefs a lead on its goal and on the session tools it splits the work with', function()
    local brief = swarm.brief('  make the picker the swarm console  ')

    assert.is_truthy(brief:find('\n\nmake the picker the swarm console\n\n', 1, true))

    for _, tool in ipairs({ 'session_new', 'session_message', 'session_wait' }) do
      assert.is_truthy(brief:find(tool, 1, true), tool)
    end
  end)
end)
