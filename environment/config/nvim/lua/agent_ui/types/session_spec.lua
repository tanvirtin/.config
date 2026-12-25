local session = require('agent_ui.types.session')

local eq = assert.are.same

describe('agent_ui.types.session:', function()
  describe('title', function()
    it('keeps a plain title, without a closing period or extra spaces', function()
      eq('Crate tour and CLI dispatch', session.title('  Crate tour  and CLI dispatch. '))
      eq('Use Node.JS for the build', session.title('Use Node.JS for the build'))
      eq('Bump to v1.2', session.title('Bump to v1.2'))
    end)

    it('drops reasoning a model wrote ahead of its title', function()
      eq(
        'Crate tour and CLI command dispatch in `main.rs`',
        session.title(
          'We need title only. User asks tour crate and dispatch.Crate tour and CLI command dispatch in `main.rs`'
        )
      )
    end)

    it('is nothing for an empty or missing title', function()
      eq(nil, session.title(''))
      eq(nil, session.title(nil))
    end)

    it('strips injected instruction and editor context wrappers', function()
      eq(
        'Fix the picker',
        session.title(
          '<agent-instructions>rules</agent-instructions><editor-context>ctx</editor-context>Fix the picker'
        )
      )
      eq(nil, session.title('<editor-context>The user is in the transcript for session...'))
    end)
  end)

  describe('label', function()
    it('is the title, or the agent name until the agent names the session', function()
      eq('Fix the picker', session.label({ title = 'Fix the picker', agent = { name = 'opencode' } }))
      eq('opencode', session.label({ agent = { name = 'opencode' } }))
      eq('untitled', session.label({}))
      eq('untitled', session.label(nil))
    end)
  end)
end)
