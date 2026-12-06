local files = require('agent_ui.servers.acp.files')

local eq = assert.are.same

local function scratch()
  local dir = vim.fn.tempname()

  vim.fn.mkdir(dir, 'p')

  return dir
end

local function raw(path)
  local handle = assert(io.open(path, 'rb'))
  local text = handle:read('*a')

  handle:close()

  return text
end

describe('agent_ui.servers.acp.files:', function()
  it('reads a whole file, newline and all', function()
    local dir = scratch()
    local path = dir .. '/a.txt'

    vim.fn.writefile({ 'a', 'b' }, path)

    eq({ content = 'a\nb\n' }, files.read({ path = path }))

    vim.fn.delete(dir, 'rf')
  end)

  it('reads a range of lines without a trailing newline', function()
    local dir = scratch()
    local path = dir .. '/a.txt'

    vim.fn.writefile({ 'a', 'b', 'c', 'd' }, path)

    eq({ content = 'b\nc' }, files.read({ path = path, line = 2, limit = 2 }))

    vim.fn.delete(dir, 'rf')
  end)

  it('reads an empty file as empty', function()
    local dir = scratch()
    local path = dir .. '/a.txt'

    vim.fn.writefile({}, path)

    eq({ content = '' }, files.read({ path = path }))

    vim.fn.delete(dir, 'rf')
  end)

  it('writes exactly the bytes it is given', function()
    local dir = scratch()
    local path = dir .. '/a.txt'

    files.write({ path = path, content = 'no newline' })

    eq('no newline', raw(path))

    vim.fn.delete(dir, 'rf')
  end)

  it('refuses a relative path', function()
    assert.has_error(function()
      files.read({ path = 'relative.txt' })
    end)
  end)

  it('allows a file inside the project', function()
    local dir = scratch()
    local path = dir .. '/a.txt'

    vim.fn.writefile({ 'a' }, path)

    eq({ content = 'a\n' }, files.read({ path = path }, dir))

    vim.fn.delete(dir, 'rf')
  end)

  it('allows writing a new file inside the project', function()
    local dir = scratch()
    local path = dir .. '/new.txt'

    files.write({ path = path, content = 'hello' }, dir)

    eq('hello', raw(path))

    vim.fn.delete(dir, 'rf')
  end)

  it('refuses a file outside the project', function()
    local dir = scratch()
    local other = scratch()
    local path = other .. '/a.txt'

    vim.fn.writefile({ 'a' }, path)

    assert.has_error(function()
      files.read({ path = path }, dir)
    end, 'outside the project: ' .. path)

    vim.fn.delete(dir, 'rf')
    vim.fn.delete(other, 'rf')
  end)

  it('refuses a sibling whose path shares the project prefix', function()
    local root = scratch()
    local dir = root .. '/proj'
    local other = root .. '/proj-other'
    local path = other .. '/a.txt'

    vim.fn.mkdir(dir, 'p')
    vim.fn.mkdir(other, 'p')
    vim.fn.writefile({ 'a' }, path)

    assert.has_error(function()
      files.read({ path = path }, dir)
    end, 'outside the project: ' .. path)

    vim.fn.delete(root, 'rf')
  end)

  it('refuses a path that leaves the project with ..', function()
    local dir = scratch()
    local path = dir .. '/../a.txt'

    vim.fn.writefile({ 'a' }, path)

    assert.has_error(function()
      files.read({ path = path }, dir)
    end, 'outside the project: ' .. path)

    vim.fn.delete(path)
    vim.fn.delete(dir, 'rf')
  end)

  it('refuses a symlink inside the project that points outside', function()
    local dir = scratch()
    local other = scratch()
    local target = other .. '/secret.txt'
    local link = dir .. '/link.txt'

    vim.fn.writefile({ 'a' }, target)
    vim.uv.fs_symlink(target, link)

    assert.has_error(function()
      files.read({ path = link }, dir)
    end, 'outside the project: ' .. link)

    vim.fn.delete(dir, 'rf')
    vim.fn.delete(other, 'rf')
  end)
end)
