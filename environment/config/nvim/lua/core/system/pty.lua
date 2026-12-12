local pty = {}

pty.DEFAULT_WIDTH = 80
pty.DEFAULT_HEIGHT = 24

function pty.start(command, opts)
  opts = opts or {}

  local on_output = opts.on_output or function() end
  local on_exit = opts.on_exit or function() end

  local job = vim.fn.jobstart(command, {
    cwd = opts.cwd,
    env = opts.env,
    clear_env = opts.clear_env,
    pty = true,
    width = opts.width or pty.DEFAULT_WIDTH,
    height = opts.height or pty.DEFAULT_HEIGHT,
    on_stdout = function(_, data)
      local chunk = table.concat(data, '\n')

      if chunk ~= '' then on_output(chunk) end
    end,
    on_exit = function(_, code)
      on_exit(code)
    end,
  })

  if type(job) ~= 'number' or job <= 0 then
    return nil, string.format('could not start %s', tostring(command and command[1] or 'the command'))
  end

  return job
end

function pty.kill(job)
  if type(job) ~= 'number' or job <= 0 then return end

  local valid, pid = pcall(vim.fn.jobpid, job)
  local processes = vim.system({ 'ps', '-A', '-o', 'pid=', '-o', 'ppid=' }, { text = true }):wait()
  local children = {}

  for line in (type(processes.stdout) == 'string' and processes.stdout or ''):gmatch('[^\n]+') do
    local child, parent = line:match('%s*(%d+)%s+(%d+)')

    child, parent = tonumber(child), tonumber(parent)

    if child and parent then
      children[parent] = children[parent] or {}
      children[parent][#children[parent] + 1] = child
    end
  end

  local function kill_tree(parent)
    for _, child in ipairs(children[parent] or {}) do
      kill_tree(child)
      pcall(vim.uv.kill, child, 'sigterm')
    end
  end

  if valid and type(pid) == 'number' and pid > 0 then
    kill_tree(pid)
    pcall(vim.uv.kill, pid, 'sigterm')
  end

  pcall(vim.fn.jobstop, job)
end

return pty
