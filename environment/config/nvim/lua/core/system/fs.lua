local fs = {}

fs.sep = package.config:sub(1, 1)

function fs.detect_filetype(filename)
  local ft = vim.filetype.match({ filename = filename })
  if ft then return ft end

  local strip_exts = {
    ['in'] = true,
    ['bak'] = true,
    ['old'] = true,
    ['new'] = true,
    ['orig'] = true,
    ['pacsave'] = true,
    ['pacnew'] = true,
    ['rpmsave'] = true,
    ['dpkg-bak'] = true,
    ['dpkg-dist'] = true,
    ['dpkg-old'] = true,
    ['dpkg-new'] = true,
  }

  local name = filename
  local _, num_dots = filename:gsub('%.', '')
  for _ = 1, num_dots do
    local ext = name:match('%.([^./\\]+)$')
    if not ext then break end

    if strip_exts[ext] then
      name = name:sub(1, #name - #ext - 1)
      ft = vim.filetype.match({ filename = name })
      if ft then return ft end
    else
      return vim.filetype.match({ filename = 'x.' .. ext })
    end
  end
end

function fs.make_relative(dirname, filepath)
  if not dirname or not filepath then return filepath end
  while #dirname > 1 and dirname:sub(-1) == fs.sep do
    dirname = dirname:sub(1, -2)
  end
  local prefix = dirname == fs.sep and fs.sep or (dirname .. fs.sep)
  if filepath:sub(1, #prefix) == prefix then return filepath:sub(#prefix + 1) end
  return filepath
end

function fs.relative_filename(filepath)
  return fs.make_relative(vim.uv.cwd(), filepath)
end

function fs.expand(path)
  return vim.fn.expand(path)
end

function fs.exepath(command)
  return vim.fn.exepath(command)
end

function fs.glob(pattern)
  return vim.fn.glob(pattern, false, true)
end

function fs.runtime_file(path)
  local found = vim.api.nvim_get_runtime_file(path, false)

  return type(found) == 'table' and found[1] or found
end

function fs.complete(prefix)
  return vim.fn.getcompletion(prefix, 'file')
end

function fs.normalize(path)
  return vim.fs.normalize(path)
end

function fs.joinpath(...)
  return vim.fs.joinpath(...)
end

function fs.basename(path)
  return vim.fs.basename(path)
end

function fs.cwd()
  return vim.fs.normalize(vim.fn.getcwd(-1, 0))
end

function fs.full_path(path)
  return vim.fn.fnamemodify(path, ':p')
end

function fs.local_cwd()
  return vim.fs.normalize(vim.fn.getcwd())
end

function fs.display(path)
  return vim.fn.fnamemodify(path, ':~:.')
end

function fs.tmpname()
  return os.tmpname()
end

function fs.filetype(buffer)
  return buffer:get_option('filetype')
end

function fs.exists(filepath)
  return vim.uv.fs_stat(filepath) ~= nil
end

function fs.get_mtime(filepath)
  local stat = vim.uv.fs_stat(filepath)
  if not stat or not stat.mtime then return nil end

  return stat.mtime.sec * 1000000000 + (stat.mtime.nsec or 0)
end

function fs.read_file(filepath)
  if not fs.exists(filepath) then return nil, { 'file not found' } end
  return vim.fn.readfile(filepath), nil
end

function fs.read_from(filepath, offset)
  offset = offset or 0

  local fd = io.open(filepath, 'rb')

  if not fd then return { offset = offset } end

  local size = fd:seek('end')

  if not size then
    fd:close()
    return { offset = offset }
  end

  if size < offset then offset = 0 end

  fd:seek('set', offset)

  local chunk = fd:read(size - offset) or ''

  fd:close()

  return { chunk = chunk, offset = offset + #chunk }
end

function fs.write_file(filepath, lines)
  local fd, open_err = io.open(filepath, 'wb')
  if not fd then return nil, { open_err or 'no file descriptor found' } end

  for i = 1, #lines do
    local ok, write_err = fd:write(lines[i], '\n')
    if not ok then
      fd:close()
      return nil, { write_err or 'write failed' }
    end
  end

  local closed, close_err = fd:close()
  if not closed then return nil, { close_err or 'close failed' } end

  return true, nil
end

function fs.remove_file(filepath)
  local removed, err = os.remove(filepath)
  return removed, err
end

function fs.remove_dir(filepath)
  return vim.fn.delete(filepath, 'rf') == 0
end

function fs.make_dir(filepath, exclusive)
  if exclusive then return vim.uv.fs_mkdir(filepath, 448) == true end

  return vim.fn.mkdir(filepath, 'p') == 1
end

function fs.list_dir(filepath)
  local out, handle = {}, vim.uv.fs_scandir(filepath)

  if not handle then return out end

  while true do
    local name = vim.uv.fs_scandir_next(handle)

    if not name then break end

    out[#out + 1] = name
  end

  table.sort(out)

  return out
end

function fs.cache_path(namespace, key)
  return fs.joinpath(vim.fn.stdpath('cache'), namespace, vim.fn.sha256(key))
end

function fs.write_private(path, data)
  vim.fn.mkdir(vim.fs.dirname(path), 'p', 448)
  local fd, tmp = vim.uv.fs_mkstemp(path .. '.XXXXXX')
  if not fd then return false end

  local written = vim.uv.fs_write(fd, data, 0)
  local closed = vim.uv.fs_close(fd)
  if written == #data and closed and vim.uv.fs_rename(tmp, path) then return true end

  fs.remove_file(tmp)
  return false
end

function fs.write_cache(path, data)
  return fs.write_private(path, data .. '\n')
end

function fs.state_dir()
  return vim.fn.stdpath('state')
end

function fs.get_state_path(namespace, key)
  return fs.joinpath(fs.state_dir(), namespace, vim.fn.sha256(key))
end

function fs.dirname(filepath)
  return vim.fn.fnamemodify(filepath, ':h') or ''
end

function fs.absolute_path(base_path, relative_path)
  if relative_path:sub(1, 1) == '/' then return relative_path end

  while #base_path > 1 and base_path:sub(-1) == fs.sep do
    base_path = base_path:sub(1, -2)
  end
  if base_path == fs.sep then return fs.sep .. relative_path end
  return base_path .. fs.sep .. relative_path
end

function fs.is_dir(filepath)
  local stat = vim.uv.fs_stat(filepath)
  return stat ~= nil and stat.type == 'directory'
end

function fs.resolve(filepath)
  return vim.fn.resolve(filepath)
end

function fs.realpath(path)
  local resolved, err = vim.uv.fs_realpath(path)
  return resolved, err
end

function fs.open(filepath)
  vim.cmd('e ' .. vim.fn.fnameescape(filepath))
end

return fs
