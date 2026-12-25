local fs = require('core.system.fs')
local str = require('core.utils.str')

local workspace_context = {}

workspace_context.MAX_INSTRUCTION_BYTES = 8192
workspace_context.INSTRUCTION_FILES = { 'AGENTS.md', 'CLAUDE.md' }

function workspace_context._read_file(path, limit)
  local fd = io.open(path, 'rb')
  if not fd then return nil end

  local content = limit and fd:read(limit + 1) or fd:read('*a')
  fd:close()
  if type(content) ~= 'string' then return nil end

  return content
end

function workspace_context._truncate_utf8(text, limit)
  if #text <= limit then return text, false end

  local last = limit
  while last > 0 and text:byte(last + 1) >= 128 and text:byte(last + 1) < 192 do
    last = last - 1
  end

  return text:sub(1, last), true
end

function workspace_context.find_git_dir(cwd)
  if type(cwd) ~= 'string' or cwd == '' then return nil, nil end

  local dir = fs.normalize(cwd)
  while dir and dir ~= '' do
    local candidate = fs.joinpath(dir, '.git')
    if fs.is_dir(candidate) then return candidate, dir end

    if fs.exists(candidate) then
      local raw = workspace_context._read_file(candidate, 512)
      local gitdir = raw and str.trim(raw):match('^gitdir:%s*(.+)$')
      if gitdir then
        local resolved = gitdir:sub(1, 1) == '/' and gitdir or fs.normalize(fs.joinpath(dir, gitdir))
        if fs.is_dir(resolved) then return resolved, dir end
      end
    end

    local parent = fs.dirname(dir)
    if not parent or parent == dir then break end
    dir = parent
  end

  return nil, nil
end

function workspace_context.read_git_branch(cwd)
  local git_dir, repo_root = workspace_context.find_git_dir(cwd)
  if not git_dir then return nil, nil end

  local head = workspace_context._read_file(fs.joinpath(git_dir, 'HEAD'), 256)
  if not head then return nil, repo_root end

  local trimmed = str.trim(head)
  local ref = trimmed:match('^ref:%s*refs/heads/(.+)$')
  if ref then return ref, repo_root end
  if trimmed:match('^[0-9a-fA-F]+$') then return trimmed:sub(1, 7), repo_root end

  return nil, repo_root
end

function workspace_context.read_instructions(cwd, repo_root)
  if type(cwd) ~= 'string' or cwd == '' then return nil, nil end

  local stop_at = repo_root and fs.normalize(repo_root) or fs.normalize(cwd)
  local dir = fs.normalize(cwd)

  while dir and dir ~= '' do
    for _, name in ipairs(workspace_context.INSTRUCTION_FILES) do
      local path = fs.joinpath(dir, name)
      if fs.exists(path) and not fs.is_dir(path) then
        local raw = workspace_context._read_file(path, workspace_context.MAX_INSTRUCTION_BYTES)
        if raw and str.trim(raw) ~= '' then
          local clean = str.clean_utf8(raw)
          local body, truncated = workspace_context._truncate_utf8(clean, workspace_context.MAX_INSTRUCTION_BYTES)
          if truncated then body = body .. '\n[... truncated; read ' .. name .. ' for the rest ...]' end
          return str.trim(body), name
        end
      end
    end

    if dir == stop_at then break end
    local parent = fs.dirname(dir)
    if not parent or parent == dir then break end
    dir = parent
  end

  return nil, nil
end

function workspace_context.build(cwd)
  if type(cwd) ~= 'string' or cwd == '' then return nil end

  local branch, repo_root = workspace_context.read_git_branch(cwd)
  local header = 'Workspace: ' .. cwd
  if branch then header = header .. ' (git branch: ' .. branch .. ')' end

  local instructions, source_name = workspace_context.read_instructions(cwd, repo_root)
  if not instructions then return header end

  return header .. '\n\nProject instructions (' .. source_name .. '):\n' .. instructions
end

return workspace_context
