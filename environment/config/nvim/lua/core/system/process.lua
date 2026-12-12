local process = {}

function process.system(cmd, opts, on_exit)
  return vim.system(cmd, opts, on_exit)
end

function process.pid()
  return vim.uv.os_getpid()
end

return process
