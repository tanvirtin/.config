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
  if type(job) == 'number' and job > 0 then pcall(vim.fn.jobstop, job) end
end

return pty
