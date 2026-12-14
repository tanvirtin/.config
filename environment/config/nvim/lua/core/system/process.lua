local process = {}

function process.system(cmd, opts, on_exit)
  return vim.system(cmd, opts, on_exit)
end

function process.pid()
  return vim.uv.os_getpid()
end

function process.is_running(pid)
  local result, _, code = vim.uv.kill(pid, 0)
  return result ~= nil or code ~= 'ESRCH'
end

return process
