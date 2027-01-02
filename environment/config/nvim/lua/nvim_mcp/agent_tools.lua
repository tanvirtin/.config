local json = require('core.utils.json')
local str = require('core.utils.str')
local policy = require('acp.policy')
local Tool = require('agent.tools.Tool')
local tools = require('nvim_mcp.tools')
local object = require('core.utils.object')
local Declaration = require('agent.tools.Declaration')

local schema = require('core.schema')
local process = require('core.system.process')
local suspend = require('agent.suspend')
local Timer = require('core.Timer')
local OutputBuffer = require('nvim_mcp.OutputBuffer')

local agent_tools = {}
local OUTPUT_LIMIT = OutputBuffer.DEFAULT_LIMIT
local DEFAULT_SHELL_TIMEOUT_MS = 30000
local MAX_SHELL_TIMEOUT_MS = 300000

agent_tools.READ_ONLY_TOOLS = {
  'buffer_read',
  'search',
  'outline',
  'diagnostics',
  'lsp_hover',
  'git_status',
  'git_diff',
  'git_log',
  'git_blame',
  'editor_state',
}

agent_tools.NATIVE_TOOLS = {
  'buffer_read',
  'buffer_edit',
  'buffer_write',
  'buffer_save',
  'search',
  'outline',
  'diagnostics',
  'lsp_hover',
  'git_status',
  'git_diff',
  'git_log',
  'git_blame',
  'editor_state',
  'shell',
}

agent_tools.SYSTEM = table.concat({
  'You are working inside the user\'s live Neovim.',
  'Prefer structured tools over shell: use search (source="files" to locate files, source="grep" for text, source="lsp" for references), buffer_read (with symbol or full needed line ranges once instead of repeated small slices), outline, buffer_edit, buffer_write, buffer_save, git_status, git_diff, git_log, and diagnostics.',
  'Batch independent reads and searches in parallel. Read live buffers before editing and save buffers before running shell commands that read disk.',
  'Use shell only for tests, builds, linters, or commands without a structured tool; treat "Exit 0 (no output)" as a clean empty result rather than a failure.',
  'Shell commands run outside the editor with a bounded timeout, so they never block the UI. Keep reasoning concise, act once you have enough context, and keep replies short and concrete.',
}, '\n')

function agent_tools.clean_output(value)
  if type(value) == 'string' then return str.clean_utf8(value) end
  if type(value) ~= 'table' then return value end

  local out = {}
  for k, v in pairs(value) do
    out[k] = agent_tools.clean_output(v)
  end

  return out
end

function agent_tools.format_output(value)
  local clean = agent_tools.clean_output(value)
  local text = type(clean) == 'string' and clean or json.encode(clean)
  if #text <= OUTPUT_LIMIT then return clean end
  local suffix = '\n[Output truncated. Use line ranges or narrow your search.]'
  local last = OUTPUT_LIMIT - #suffix
  while last > 0 and text:byte(last + 1) >= 128 and text:byte(last + 1) < 192 do
    last = last - 1
  end
  return text:sub(1, last) .. suffix
end

function agent_tools.build_lua_request(args)
  if type(args.code) ~= 'string' or args.code == '' then return nil, 'Lua code is required' end
  return {
    title = 'Run Lua in Neovim',
    content = { { type = 'content', content = { type = 'text', text = args.code } } },
  }
end

function agent_tools._make_title_request(name)
  return function()
    return { title = name }
  end
end

function agent_tools.build(options)
  options = options or {}

  local out = {}

  for _, entry in ipairs(tools.entries()) do
    local wanted = options.names == nil or object.contains(options.names, entry.name)

    if wanted then
      local tool = Tool({
        name = entry.name,
        timeout = options.timeout,
        run = function(args)
          local value = tools.run(entry.name, args, options.caller or '', options.waited, options.cwd)

          if value == nil or value == json.null then return 'ok' end

          return agent_tools.format_output(value)
        end,
        declaration = Declaration.build({
          name = entry.name,
          description = entry.summary,
          params = entry.params,
        }),
      })
      tool.risk = entry.risk
      tool.kind = entry.name == 'search' and 'search'
        or entry.risk == 'read' and 'read'
        or entry.risk == 'write' and 'edit'
        or 'execute'
      tool.requires_approval = entry.risk ~= 'read'
      tool.always_ask = tools.always_ask(entry.name)
      tool.build_permission_request = entry.name == 'lua' and agent_tools.build_lua_request
        or agent_tools._make_title_request(entry.name)
      if entry.name == 'lua' then tool.declined = 'Lua script declined' end
      out[#out + 1] = tool
    end
  end

  return out
end

function agent_tools.lua()
  return assert(agent_tools.build({ names = { 'lua' } })[1])
end

function agent_tools.build_shell_request(args)
  if type(args.command) ~= 'string' or not args.command:find('%S') then return nil, 'Expected a shell command' end
  return { title = args.command }
end

function agent_tools._resolve_timeout(timeout_ms)
  if type(timeout_ms) ~= 'number' then return DEFAULT_SHELL_TIMEOUT_MS end
  return math.max(1000, math.min(MAX_SHELL_TIMEOUT_MS, math.floor(timeout_ms)))
end

function agent_tools.run_shell(command, cwd, timeout_ms)
  assert(type(command) == 'string' and command:find('%S') and not command:find('%z'), 'Expected a shell command')
  local timeout = agent_tools._resolve_timeout(timeout_ms)
  return suspend.wait(function(done)
    local output = OutputBuffer()
    local collect = output:build_writer()
    local exited, on_close, delivered
    local started = Timer.now()
    local job = process.system({ '/bin/sh', '-c', command }, {
      cwd = cwd,
      timeout = timeout,
      stdout = collect,
      stderr = collect,
    }, function(result)
      exited = true
      local timed_out = result.code == 124 and Timer.now() - started >= timeout
      Timer.schedule(function()
        delivered = true
        if on_close then return on_close() end
        if timed_out then return done(string.format('Timed out after %d ms\n%s', timeout, output:finish())) end
        done(string.format('Exit %d (signal %d)\n%s', result.code, result.signal, output:finish()))
      end)
    end)
    return {
      close = function(_, closed)
        if delivered then return closed() end
        on_close = closed
        if not exited then job:kill(9) end
      end,
    }
  end)
end

function agent_tools.select_tools(base, requested)
  if not base then return requested end
  if not requested then return base end

  local out = {}
  for _, name in ipairs(requested) do
    if object.contains(base, name) then out[#out + 1] = name end
  end

  return out
end

function agent_tools.build_native(options)
  options = options or {}
  local ceiling = options.ceiling
  local read_only = options.read_only == true or (ceiling ~= nil and policy.is_read_only(ceiling))
  local allowed = read_only and agent_tools.READ_ONLY_TOOLS or agent_tools.NATIVE_TOOLS
  local selected = agent_tools.select_tools(allowed, options.names)
  local built = agent_tools.build({ names = selected, caller = options.caller, cwd = options.cwd })
  local out = {}
  for _, tool in ipairs(built) do
    local risk = tool.always_ask and policy.RISK.destructive or tool.risk or policy.RISK.exec
    if not ceiling or ceiling[risk] ~= policy.ACTION.deny then out[#out + 1] = tool end
  end
  local can_exec = not read_only and (not ceiling or ceiling[policy.RISK.exec] ~= policy.ACTION.deny)
  if can_exec and object.contains(selected, 'shell') then
    local tool = Tool({
      name = 'shell',
      declaration = Declaration.build({
        name = 'shell',
        description = 'Run a shell command in the session directory (default 30s timeout, up to 300s via timeout_ms; keeps head and tail up to 16 KiB).',
        params = {
          { name = 'command', type = schema.str() },
          {
            name = 'timeout_ms',
            type = schema.int({ description = 'Optional timeout in milliseconds (1000-300000, default 30000).' }),
            optional = true,
          },
        },
      }),
      run = function(args)
        return agent_tools.run_shell(args.command, options.cwd, args.timeout_ms)
      end,
    })
    tool.kind, tool.risk, tool.requires_approval = 'execute', 'exec', true
    tool.build_permission_request = agent_tools.build_shell_request
    out[#out + 1] = tool
  end
  return out
end

function agent_tools.names()
  return object.map(function(entry)
    return entry.name
  end, tools.entries())
end

return agent_tools
