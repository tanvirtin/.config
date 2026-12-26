local async = require('core.async')
local lazy = require('core.lazy')
local Object = require('core.Object')
local str = require('core.utils.str')
local TextBatch = require('core.TextBatch')
local default_env = require('agent.schema.env')
local notifier = require('ui.notifier')
local Agent = lazy('agent.Agent')
local bridge = lazy('nvim_mcp.agent_tools')
local providers = lazy('agent.providers')

local AgentFeature = Object:extend()

function AgentFeature:constructor()
  return { buf = nil, pending = '', task = nil }
end

function AgentFeature:parse(args)
  local options, words = { args = {} }, {}
  local list = type(args) == 'string' and str.split(args, '%s+', { trimempty = true }) or args
  local index = 1

  while index <= #list do
    local word = list[index]

    if word == '--model' or word == '--provider' then
      options[word:sub(3)] = list[index + 1]
      index = index + 2
    else
      words[#words + 1] = word
      index = index + 1
    end
  end

  options.prompt = table.concat(words, ' ')

  return options
end

function AgentFeature:_buffer()
  if self.buf ~= nil and vim.api.nvim_buf_is_valid(self.buf) then
    vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, {})
    return self.buf
  end

  local buf = vim.api.nvim_create_buf(false, true)

  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = 'markdown'
  vim.api.nvim_buf_set_name(buf, 'agent://' .. tostring(os.time()))

  vim.cmd('botright 15split')
  vim.api.nvim_win_set_buf(0, buf)

  self.buf = buf
  self.pending = ''

  return buf
end

function AgentFeature:_lines(lines)
  if self.buf == nil or not vim.api.nvim_buf_is_valid(self.buf) then return end

  vim.api.nvim_buf_set_lines(self.buf, -1, -1, false, lines)

  local windows = vim.fn.win_findbuf(self.buf)

  for _, window in ipairs(windows) do
    local count = vim.api.nvim_buf_line_count(self.buf)

    vim.api.nvim_win_set_cursor(window, { count, 0 })
  end
end

function AgentFeature:_append(text)
  if self.buf == nil or not vim.api.nvim_buf_is_valid(self.buf) then return end

  local lines = str.split(self.pending .. text, '\n', { plain = true })

  self.pending = table.remove(lines)

  if #lines > 0 then self:_lines(lines) end
end

function AgentFeature:_flush()
  if self.pending == '' then return end

  self:_lines({ self.pending })

  self.pending = ''
end

function AgentFeature:_stream(text)
  if not self.text_batch then self.text_batch = TextBatch(function(chunk)
    self:_append(chunk)
  end) end

  self.text_batch:push(text)
end

function AgentFeature:_finish(ok, result)
  self.task = nil

  if self.text_batch then self.text_batch:flush() end
  self:_flush()

  if not ok then
    local detail = type(result) == 'table' and (result.detail or result.message) or tostring(result)
    local kind = type(result) == 'table' and result.kind or 'Error'

    self:_lines({ '', '**' .. tostring(kind) .. '**: ' .. tostring(detail) })

    return notifier.notify(tostring(kind), vim.log.levels.ERROR, { title = 'Agent' })
  end

  if result.error ~= nil then
    self:_lines({ '', '**' .. tostring(result.error.kind) .. '**: ' .. tostring(result.error.message) })
  end
end

function AgentFeature:start(args)
  if self.task ~= nil then
    return notifier.notify('a run is already in progress', vim.log.levels.WARN, { title = 'Agent' })
  end

  local options = self:parse(args)
  local prompt = options.prompt

  if prompt == '' then prompt = vim.fn.input('Agent: ') end

  if prompt == '' then return end

  local built, err = providers.build_model(options)
  local model = built and built.model

  if not model then return notifier.notify(err, vim.log.levels.ERROR, { title = 'Agent' }) end

  local tools = { bridge.lua() }

  self:_buffer()
  self:_append('# ' .. model:get_model_route() .. '\n\n')

  local agent = Agent({
    model = model,
    tools = tools,
    system_prompt = vim.g.agent_system or bridge.SYSTEM,
    settings = {
      on_delta = function(text)
        self:_stream(text)
      end,
    },
    env = default_env,
  })

  self.task = async.run(function()
    local ok, result = pcall(agent.run, agent, prompt)

    vim.schedule(function()
      self:_finish(ok, result)
    end)
  end)
end

function AgentFeature:setup()
  vim.api.nvim_create_user_command('AgentNative', function(command)
    self:start(command.args)
  end, { nargs = '*', desc = 'Run the native agent on a prompt' })

  return self
end

return AgentFeature
