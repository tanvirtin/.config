local async = require('agent_ui.async')

local fake = {}

function fake.session(opts)
  opts = opts or {}

  local session = {
    id = 's1',
    state = 'idle',
    options = {},
    commands = {},
    history = {},
    notified = {},
    emitted = {},
    prompted = {},
    connection = opts.connection or {},
    approve = opts.approve,
  }

  function session:_notify(event)
    self.notified[#self.notified + 1] = event.kind
  end

  function session:_emit(event)
    self.emitted[#self.emitted + 1] = event
    self.history[#self.history + 1] = event
  end

  function session:_record_permission() end

  function session:idle()
    return self.state == 'idle'
  end

  function session:can(name)
    local connection = self.connection

    return type(connection.capabilities) == 'function' and connection:capabilities()[name] == true
      or (opts.can or {})[name] == true
  end

  function session:steering()
    return require('agent_ui.session.steering').of(self)
  end

  function session:loading()
    return self.state == 'loading' or self.state == 'reloading'
  end

  function session:running()
    return self.state == 'running'
  end

  function session:prompt(text)
    self.prompted[#self.prompted + 1] = text
    local done = async.Future.new()
    done:set_result({})
    return done
  end

  function session:enqueue(text, context, extra)
    self.queued = self.queued or {}
    self.queued[#self.queued + 1] = { text = text, context = context, opts = extra }
    return self
  end

  return session
end

return fake
