local fs = require('core.system.fs')
local process = require('core.system.process')

local loader = {}

function loader.find_binary(opts)
  opts = opts or {}
  if opts.bin and fs.exists(opts.bin) then return opts.bin end

  local cwd = fs.cwd()
  local candidates = {
    fs.joinpath(cwd, 'engine', 'zig-out', 'bin', 'pact'),
    fs.joinpath(fs.dirname(fs.dirname(fs.dirname(cwd))), 'engine', 'zig-out', 'bin', 'pact'),
    fs.expand('~/.tin/engine/zig-out/bin/pact'),
  }

  for _, candidate in ipairs(candidates) do
    if fs.exists(candidate) then return candidate end
  end

  local on_path = fs.exepath('pact')
  if on_path and on_path ~= '' then return on_path end

  return nil, 'pact compiler binary not found (run zig build in engine/)'
end

function loader._run_compiler(args, opts)
  local bin, err = loader.find_binary(opts)
  if not bin then return nil, err end

  local cmd = { bin }
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end

  local result = process.system(cmd, { text = true }):wait()
  if result.code ~= 0 then
    local raw = result.stderr and result.stderr ~= '' and result.stderr
      or ('pact exited with ' .. tostring(result.code))
    local problem = (raw:gsub('%s+$', ''))
    return nil, problem
  end

  return result.stdout
end

function loader.inspect_ir(path, opts)
  return loader._run_compiler({ '--emit', 'ir', path }, opts)
end

function loader.compile_source(path, opts)
  return loader._run_compiler({ path }, opts)
end

function loader.compile_file(path, opts)
  local lua_source, err = loader.compile_source(path, opts)
  if not lua_source then return nil, err end

  local chunk, load_err = load(lua_source, '@' .. path)
  if not chunk then return nil, tostring(load_err) end

  local ok, mod = pcall(chunk)
  if not ok then return nil, tostring(mod) end

  return mod
end

return loader
