local fs = require('core.system.fs')
local process = require('core.system.process')

local loader = {}

loader._loaded = {}
loader._bundles = {}
loader._chunk_sources = {}
loader._source_maps = {}

function loader.find_binary(opts)
  opts = opts or {}
  if opts.bin and fs.exists(opts.bin) then return opts.bin end

  local cwd = fs.cwd()
  local self_path = debug.getinfo(1, 'S').source:sub(2)
  local repo_root = fs.dirname(fs.dirname(fs.dirname(fs.dirname(fs.dirname(fs.dirname(fs.dirname(self_path)))))))
  local candidates = {
    fs.joinpath(cwd, 'engine', 'zig-out', 'bin', 'pact'),
    fs.joinpath(fs.dirname(fs.dirname(fs.dirname(cwd))), 'engine', 'zig-out', 'bin', 'pact'),
    fs.joinpath(repo_root, 'engine', 'zig-out', 'bin', 'pact'),
    fs.expand('~/.tin/engine/zig-out/bin/pact'),
  }

  for _, candidate in ipairs(candidates) do
    if fs.exists(candidate) then return candidate end
  end

  local on_path = fs.exepath('pact')
  if on_path and on_path ~= '' then return on_path end

  return nil, 'pact compiler binary not found (run zig build in engine/)'
end

function loader.resolve_dir()
  local runtime_hit = fs.runtime_file('pact/primitives.pact')
  if runtime_hit and runtime_hit ~= '' then return fs.dirname(runtime_hit) end

  local self_path = debug.getinfo(1, 'S').source:sub(2)
  local nvim_root = fs.dirname(fs.dirname(fs.dirname(fs.dirname(self_path))))
  return fs.joinpath(nvim_root, 'pact')
end

function loader.normalize_name(raw)
  return (tostring(raw):gsub('^%./', ''):gsub('%.pact$', ''))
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
  opts = opts or {}
  local target = opts.target or 'nvim'
  return loader._run_compiler({ '--emit', target, path }, opts)
end

function loader.parse_source_map(lua_source)
  local entries = {}
  local current_file = nil
  local current_loc = nil
  local lua_line = 0

  for raw_line in (tostring(lua_source or '') .. '\n'):gmatch('(.-)\n') do
    lua_line = lua_line + 1
    local trimmed = raw_line:match('^%s*(.-)%s*$')
    local file = trimmed:match('^%-%-@pact%-file%s+(.+)$')
    if file then
      current_file = file
      current_loc = nil
    elseif trimmed == '--@pact-end' then
      current_file = nil
      current_loc = nil
    else
      local line_str, col_str = trimmed:match('^%-%-@pact%s+(%d+):(%d+)$')
      if line_str and col_str then
        current_loc = {
          file = current_file or '<input>',
          line = tonumber(line_str),
          col = tonumber(col_str),
        }
      end
    end
    if current_loc then entries[lua_line] = current_loc end
  end

  return entries
end

function loader.resolve_source_location(source_map, lua_line)
  if type(source_map) ~= 'table' or type(lua_line) ~= 'number' then return nil end
  return source_map[lua_line]
end

function loader._read_text(path)
  local lines = fs.read_file(path)
  if type(lines) == 'table' then return table.concat(lines, '\n') end
  return nil
end

function loader._resolve_source_map(chunk_name, lua_source)
  if type(lua_source) == 'string' then return loader.parse_source_map(lua_source) end
  if loader._source_maps[chunk_name] then return loader._source_maps[chunk_name] end
  local entry = loader._chunk_sources[chunk_name]
  if not entry then return nil end
  local raw = entry.source or (entry.path and loader._read_text(entry.path)) or nil
  if type(raw) ~= 'string' or raw == '' then return nil end
  local parsed = loader.parse_source_map(raw)
  loader._source_maps[chunk_name] = parsed
  return parsed
end

function loader._find_chunk_lines(message, chunk_name)
  local matched = {}
  local escaped = chunk_name:gsub('([^%w])', '%%%1')

  for line_str in message:gmatch(escaped .. ':(%d+):') do
    matched[#matched + 1] = tonumber(line_str)
  end

  for suffix, line_str in message:gmatch('%.%.%.([^:\n]+):(%d+):') do
    if #suffix > 0 and chunk_name:sub(-#suffix) == suffix then matched[#matched + 1] = tonumber(line_str) end
  end

  return matched
end

function loader.format_error(err, lua_source, chunk_name)
  local message = tostring(err or '')
  local locations, seen = {}, {}
  local targets = {}

  if type(chunk_name) == 'string' and chunk_name ~= '' then
    targets[1] = chunk_name
  else
    for name in pairs(loader._chunk_sources) do
      targets[#targets + 1] = name
    end
    table.sort(targets)
  end

  for _, name in ipairs(targets) do
    local lines = loader._find_chunk_lines(message, name)
    if #lines > 0 then
      local source_map = loader._resolve_source_map(name, name == chunk_name and lua_source or nil)
      if source_map then
        for _, lua_line in ipairs(lines) do
          local loc = loader.resolve_source_location(source_map, lua_line)
          if loc then
            local formatted = string.format('%s:%d:%d', loc.file, loc.line, loc.col)
            if not seen[formatted] then
              seen[formatted] = true
              locations[#locations + 1] = formatted
            end
          end
        end
      end
    end
  end

  if #locations == 0 then return message end
  return 'pact[' .. table.concat(locations, ', ') .. ']: ' .. message
end

function loader.invoke(fn, a, b, c)
  local res, res_err
  local ok, trace = xpcall(function()
    res, res_err = fn(a, b, c)
  end, debug.traceback)
  if not ok then return nil, loader.format_error(trace) end
  return res, res_err
end

function loader._load_lua_chunk(lua_source, chunk_name)
  loader._chunk_sources[chunk_name] = { source = lua_source }
  loader._source_maps[chunk_name] = nil

  local chunk, load_err = load(lua_source, '@' .. chunk_name)
  if not chunk then return nil, loader.format_error(load_err, lua_source, chunk_name) end

  local ok, mod = xpcall(chunk, debug.traceback)
  if not ok then return nil, loader.format_error(mod, lua_source, chunk_name) end

  return mod
end

function loader.compile_file(path, opts)
  local lua_source, err = loader.compile_source(path, opts)
  if not lua_source then return nil, err end

  return loader._load_lua_chunk(lua_source, path)
end

function loader._collect_imports(source_path, visited, out)
  visited = visited or {}
  out = out or {}
  local normalized = fs.normalize(source_path)
  if visited[normalized] then return out end
  visited[normalized] = true
  out[#out + 1] = normalized

  local content = loader._read_text(normalized)
  if not content then return out end

  local dir = fs.dirname(normalized)
  for rel in content:gmatch('use%s+%b{}%s+from%s+["\']([^"\']+)["\']') do
    local dep_path = fs.normalize(fs.joinpath(dir, rel))
    if not visited[dep_path] then
      if fs.exists(dep_path) then
        loader._collect_imports(dep_path, visited, out)
      else
        visited[dep_path] = true
        out[#out + 1] = dep_path
      end
    end
  end

  return out
end

function loader._is_cache_fresh(cache_path, source_path, pact_dir, opts)
  local cache_mtime = fs.get_mtime(cache_path)
  if not cache_mtime then return false end

  local deps = loader._collect_imports(source_path)
  for _, dep_path in ipairs(deps) do
    local dep_mtime = fs.get_mtime(dep_path)
    if not dep_mtime or dep_mtime > cache_mtime then return false end
  end

  local primitives_path = fs.joinpath(pact_dir, 'primitives.pact')
  if primitives_path ~= source_path then
    local prim_mtime = fs.get_mtime(primitives_path)
    if prim_mtime and prim_mtime > cache_mtime then return false end
  end

  local bin = loader.find_binary(opts)
  if bin then
    local bin_mtime = fs.get_mtime(bin)
    if bin_mtime and bin_mtime > cache_mtime then return false end
  end

  return true
end

function loader._is_bundle_fresh(cache_path, files, opts)
  local cache_mtime = fs.get_mtime(cache_path)
  if not cache_mtime then return false end

  for _, file in ipairs(files) do
    local mtime = fs.get_mtime(file)
    if not mtime or mtime > cache_mtime then return false end
  end

  local bin = loader.find_binary(opts)
  if bin then
    local bin_mtime = fs.get_mtime(bin)
    if bin_mtime and bin_mtime > cache_mtime then return false end
  end

  return true
end

function loader.load_bundle(opts)
  opts = opts or {}
  local pact_dir = opts.dir or loader.resolve_dir()
  if not opts.reload and loader._bundles[pact_dir] then return loader._bundles[pact_dir] end

  local files = fs.glob(fs.joinpath(pact_dir, '*.pact'))
  if #files == 0 then return nil, 'no .pact files found in ' .. pact_dir end
  table.sort(files)

  local cache_path = fs.cache_path('pact', 'bundle:' .. pact_dir) .. '.lua'
  if not opts.no_cache and loader._is_bundle_fresh(cache_path, files, opts) then
    local chunk, load_err = loadfile(cache_path)
    if chunk then
      local ok, bundle = pcall(chunk)
      if ok and type(bundle) == 'table' and bundle.__bundle and type(bundle.modules) == 'table' then
        loader._chunk_sources[cache_path] = { path = cache_path }
        loader._source_maps[cache_path] = nil
        loader._bundles[pact_dir] = bundle
        return bundle
      end
      fs.remove_file(cache_path)
      loader._chunk_sources[cache_path] = nil
      loader._source_maps[cache_path] = nil
    elseif load_err then
      fs.remove_file(cache_path)
      loader._chunk_sources[cache_path] = nil
      loader._source_maps[cache_path] = nil
    end
  end

  local args = { '--bundle' }
  for _, file in ipairs(files) do
    args[#args + 1] = file
  end

  local lua_source, err = loader._run_compiler(args, opts)
  if not lua_source then return nil, err end

  if not opts.no_cache then fs.write_private(cache_path, lua_source) end

  local bundle, mod_err = loader._load_lua_chunk(lua_source, cache_path)
  if not bundle then return nil, mod_err end

  loader._bundles[pact_dir] = bundle
  return bundle
end

function loader.clear_cache(name)
  if name then
    local normalized = loader.normalize_name(name)
    loader._loaded['lua:' .. normalized] = nil
    loader._loaded['nvim:' .. normalized] = nil
  else
    loader._loaded = {}
  end
  loader._bundles = {}
  loader._chunk_sources = {}
  loader._source_maps = {}
  return loader
end

function loader.load(raw_name, opts)
  opts = opts or {}
  local name = loader.normalize_name(raw_name)
  local target = opts.target or 'nvim'
  local cache_key = target .. ':' .. name
  if not opts.reload and loader._loaded[cache_key] then return loader._loaded[cache_key] end

  if target == 'nvim' and not opts.no_bundle then
    local bundle = loader.load_bundle(opts)
    if bundle and bundle.modules and bundle.modules[name] then
      loader._loaded[cache_key] = bundle.modules[name]
      return bundle.modules[name]
    end
  end

  local pact_dir = opts.dir or loader.resolve_dir()
  local source_path = fs.joinpath(pact_dir, name .. '.pact')
  if not fs.exists(source_path) then return nil, 'pact view not found: ' .. source_path end

  local cache_path = fs.cache_path('pact', target .. ':' .. source_path) .. '.lua'
  if not opts.no_cache and loader._is_cache_fresh(cache_path, source_path, pact_dir, opts) then
    local chunk, load_err = loadfile(cache_path)
    if chunk then
      local ok, mod = pcall(chunk)
      if ok and type(mod) == 'table' then
        loader._chunk_sources[cache_path] = { path = cache_path }
        loader._source_maps[cache_path] = nil
        loader._loaded[cache_key] = mod
        return mod
      end
      fs.remove_file(cache_path)
      loader._chunk_sources[cache_path] = nil
      loader._source_maps[cache_path] = nil
    elseif load_err then
      fs.remove_file(cache_path)
      loader._chunk_sources[cache_path] = nil
      loader._source_maps[cache_path] = nil
    end
  end

  local lua_source, err = loader.compile_source(source_path, opts)
  if not lua_source then return nil, err end

  if not opts.no_cache then fs.write_private(cache_path, lua_source) end

  local mod, mod_err = loader._load_lua_chunk(lua_source, source_path)
  if not mod then return nil, mod_err end

  loader._loaded[cache_key] = mod
  return mod
end

function loader.load_plugin(name_or_path, opts)
  opts = opts or {}
  local mod, err
  if fs.exists(name_or_path) then
    mod, err = loader.compile_file(name_or_path, { target = 'nvim', bin = opts.bin })
  else
    mod, err = loader.load(name_or_path, opts)
  end
  if not mod then return nil, err end
  if type(mod.activate) ~= 'function' then
    return nil, 'pact module ' .. tostring(name_or_path) .. ' does not declare a statusline or popup plugin'
  end
  local _, act_err = loader.invoke(mod.activate, opts)
  if act_err then return nil, act_err end
  return mod
end

return loader
