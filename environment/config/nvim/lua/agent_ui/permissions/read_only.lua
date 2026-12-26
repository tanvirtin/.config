local read_only = {}

read_only.SHELLS = { bash = true, shell = true, run_command = true }

read_only.TARGETS = { '^/tmp/', '^/private/tmp/' }

local KEYWORDS = {
  ['do'] = true,
  ['then'] = true,
  ['else'] = true,
  ['elif'] = true,
  ['if'] = true,
  ['while'] = true,
  ['until'] = true,
  ['!'] = true,
}

local ENDS = { done = true, fi = true }

local function flag(arg)
  return arg:sub(1, 1) == '-'
end

local function none(args, test)
  for _, arg in ipairs(args) do
    if test(arg) then return false end
  end

  return true
end

local function positional(args)
  local out = {}

  for _, arg in ipairs(args) do
    if not flag(arg) then out[#out + 1] = arg end
  end

  return out
end

local AWK_VALUE_FLAGS = {
  ['-F'] = true,
  ['-v'] = true,
  ['-W'] = true,
  ['--field-separator'] = true,
  ['--assign'] = true,
}

local function script_of(args, value_flags)
  local scripts = {}
  local first_positional
  local i = 1

  while i <= #args do
    local arg = args[i]

    if arg == '--' then
      first_positional = first_positional or args[i + 1]
      break
    elseif arg:match('^%-[%a]*f') or arg:match('^%-%-file') then
      return nil
    elseif arg == '-e' or arg == '--expression' then
      if not args[i + 1] then return nil end
      scripts[#scripts + 1] = args[i + 1]
      i = i + 2
    elseif arg:match('^%-[%a]*e(.+)$') then
      scripts[#scripts + 1] = arg:match('^%-[%a]*e(.+)$')
      i = i + 1
    elseif arg:match('^%-%-expression=(.*)$') then
      scripts[#scripts + 1] = arg:match('^%-%-expression=(.*)$')
      i = i + 1
    elseif value_flags and value_flags[arg] then
      i = i + 2
    elseif flag(arg) then
      i = i + 1
    else
      first_positional = first_positional or arg
      i = i + 1
    end
  end

  if #scripts > 0 then return table.concat(scripts, '\n') end

  return first_positional or ''
end

local GIT = {
  show = true,
  log = true,
  diff = true,
  status = true,
  blame = true,
  grep = true,
  describe = true,
  shortlog = true,
  ['rev-parse'] = true,
  ['rev-list'] = true,
  ['ls-files'] = true,
  ['ls-tree'] = true,
  ['merge-base'] = true,
  ['cat-file'] = true,
  ['name-rev'] = true,
}

local BRANCH_FLAGS = {
  ['-a'] = true,
  ['-r'] = true,
  ['-v'] = true,
  ['-vv'] = true,
  ['--all'] = true,
  ['--remotes'] = true,
  ['--list'] = true,
  ['--show-current'] = true,
}

local BRANCH_VALUES = { ['--contains'] = true, ['--merged'] = true, ['--no-merged'] = true, ['--points-at'] = true }

local function git_branch(args)
  local listing = false

  for i, arg in ipairs(args) do
    if arg == '--list' then listing = true end
    if
      not (BRANCH_FLAGS[arg] or BRANCH_VALUES[arg] or BRANCH_VALUES[args[i - 1] or ''] or (listing and not flag(arg)))
    then
      return false
    end
  end

  return true
end

local function git(args)
  local i = 1

  while args[i] == '-C' or args[i] == '--no-pager' do
    i = i + (args[i] == '-C' and 2 or 1)
  end

  local sub = args[i]
  local rest = { unpack(args, i + 1) }

  if sub == 'branch' then return git_branch(rest) end
  if not GIT[sub] then return false end

  return none(rest, function(arg)
    return arg:match('^%-%-output') or arg:match('^%-O') or arg == '--open-files-in-pager'
  end)
end

local GH = {
  run = { list = true, view = true },
  pr = { list = true, view = true, diff = true, checks = true },
  issue = { list = true, view = true },
  repo = { view = true },
}

local FIND_WRITES = {
  ['-exec'] = true,
  ['-execdir'] = true,
  ['-ok'] = true,
  ['-okdir'] = true,
  ['-delete'] = true,
  ['-fprint'] = true,
  ['-fprint0'] = true,
  ['-fprintf'] = true,
  ['-fls'] = true,
}

local PROGRAMS = {
  cat = true,
  head = true,
  tail = true,
  wc = true,
  ls = true,
  grep = true,
  egrep = true,
  fgrep = true,
  comm = true,
  diff = true,
  cut = true,
  tr = true,
  echo = true,
  printf = true,
  cd = true,
  pwd = true,
  ['true'] = true,
  ['false'] = true,
  test = true,
  ['['] = true,
  basename = true,
  dirname = true,
  realpath = true,
  stat = true,
  file = true,
  which = true,
  nl = true,
  column = true,
  jq = true,
  du = true,
  df = true,
  date = true,
  seq = true,
  luacheck = true,
  git = git,
  rg = function(args)
    return none(args, function(arg)
      return arg:match('^%-%-pre')
    end)
  end,
  find = function(args)
    return none(args, function(arg)
      return FIND_WRITES[arg]
    end)
  end,
  sort = function(args)
    return none(args, function(arg)
      return arg:match('^%-o') or arg:match('^%-%-output')
    end)
  end,
  uniq = function(args)
    return #positional(args) <= 1
  end,
  tree = function(args)
    return none(args, function(arg)
      return arg:match('^%-o') or arg:match('^%-%-output')
    end)
  end,
  sed = function(args)
    local in_place = not none(args, function(arg)
      return arg:match('^%-[%a]*i') or arg:match('^%-%-in%-place')
    end)
    local script = script_of(args)

    return not in_place
      and script ~= nil
      and not script:find('[/;}\n][%d,$%s]*[wWe]')
      and not script:find('^[%d,$%s]*[wWe]')
  end,
  awk = function(args)
    local script = script_of(args, AWK_VALUE_FLAGS)

    return script ~= nil and not script:find('system') and not script:find('getline') and not script:find('[>|]')
  end,
  stylua = function(args)
    return not none(args, function(arg)
      return arg == '--check'
    end)
  end,
  gh = function(args)
    local group = GH[args[1] or '']

    return group ~= nil and group[args[2] or ''] == true
  end,
}

function read_only._check_command(words)
  local i = 1

  while words[i] and (KEYWORDS[words[i]] or words[i]:match('^[%a_][%w_]*=')) do
    i = i + 1
  end

  local program = words[i]

  if not program then return true end
  if ENDS[program] then return #words == i end
  if program == 'for' then return words[i + 2] == nil or words[i + 2] == 'in' end

  local rule = PROGRAMS[program]

  if rule == true then return true end
  if type(rule) ~= 'function' then return false end

  return rule({ unpack(words, i + 1) }) == true
end

function read_only._check_rtk(args)
  if args[1] == 'proxy' then args = { unpack(args, 2) } end

  return #args > 0 and read_only._check_command(args)
end

PROGRAMS.rtk = read_only._check_rtk

local function parse(command)
  local segments, redirects, words = {}, {}, {}
  local word, quote, target
  local i, n = 1, #command

  local function end_word()
    if not word then return end

    if target then
      redirects[#redirects + 1] = word
      target = false
    else
      words[#words + 1] = word
    end

    word = nil
  end

  local function end_segment()
    end_word()

    if target then return false end
    if #words > 0 then segments[#segments + 1] = words end

    words = {}

    return true
  end

  while i <= n do
    local c = command:sub(i, i)
    local next_c = command:sub(i + 1, i + 1)

    if quote == '\'' then
      if c == '\'' then
        quote = nil
      else
        word = word .. c
      end
    elseif quote == '"' then
      if c == '"' then
        quote = nil
      elseif c == '`' or (c == '$' and next_c == '(') then
        return nil
      elseif c == '\\' then
        word = word .. next_c
        i = i + 1
      else
        word = word .. c
      end
    elseif c == '\'' or c == '"' then
      quote = c
      word = word or ''
    elseif c == '\\' then
      word = (word or '') .. next_c
      i = i + 1
    elseif c == '`' then
      return nil
    elseif c == '\n' or c == '|' or c == ';' or c == '(' or c == ')' then
      if not end_segment() then return nil end
    elseif c:match('%s') then
      end_word()
    elseif c == '&' then
      if next_c ~= '&' then return nil end

      i = i + 1

      if not end_segment() then return nil end
    elseif c == '$' and next_c == '(' then
      i = i + 1

      if not end_segment() then return nil end
    elseif c == '<' then
      if next_c == '<' then return nil end

      if next_c == '(' then
        i = i + 1

        if not end_segment() then return nil end
      else
        end_word()
      end
    elseif c == '>' then
      if word and word:match('^%d$') then
        word = nil
      else
        end_word()
      end

      if next_c == '>' then
        i = i + 1
        next_c = command:sub(i + 1, i + 1)
      end

      if next_c == '&' then
        if not command:sub(i + 2, i + 2):match('%d') then return nil end

        i = i + 2
      elseif next_c == '(' then
        return nil
      else
        target = true
      end
    else
      word = (word or '') .. c
    end

    i = i + 1
  end

  if quote or not end_segment() then return nil end

  return { segments = segments, redirects = redirects }
end

local function safe_target(path)
  if path == '/dev/null' then return true end
  if path:find('%.%.') then return false end

  for _, pattern in ipairs(read_only.TARGETS) do
    if path:match(pattern) then return true end
  end

  return false
end

function read_only.command(command)
  if type(command) ~= 'string' or command:match('^%s*$') then return false end

  local parsed = parse(command)
  local segments, redirects = parsed and parsed.segments, parsed and parsed.redirects

  if not segments then return false end

  for _, path in ipairs(redirects) do
    if not safe_target(path) then return false end
  end

  for _, words in ipairs(segments) do
    if not read_only._check_command(words) then return false end
  end

  return true
end

function read_only.allows(request)
  local tool = type(request) == 'table' and type(request.tool) == 'string' and request.tool:lower() or ''
  local input = type(request) == 'table' and request.input or nil
  local command = type(input) == 'table' and (input.command or input.CommandLine) or nil

  return read_only.SHELLS[tool] == true and read_only.command(command)
end

return read_only
