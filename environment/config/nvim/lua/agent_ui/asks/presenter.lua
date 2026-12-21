local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local async = lazy('agent_ui.async')
local asks = require('agent_ui.asks')
local client = lazy('agent_ui.client')
local display = lazy('agent_ui.ui.display')
local NOTICE = require('agent_ui.types.events').NOTICE

local ask_presenter = {}

function ask_presenter.present(session, prompt)
  local future = prompt.future
  local holders = asks.get_holders(session)

  for _, holder in ipairs(holders) do
    asks.add(holder, prompt)
  end

  function future.dismiss()
    prompt:dismiss()
  end

  async.detach(function()
    async.await(future)
    for _, holder in ipairs(holders) do
      asks.forget(holder, prompt)
      asks.changed(holder)
    end
  end)

  Timer.schedule(function()
    if not display.buffer_of(session) then display.open(session, { background = true }) end

    for _, holder in ipairs(holders) do
      client.notify(holder, { kind = NOTICE.waiting })
    end
  end)

  return future
end

return ask_presenter
