local policy = {}

policy.RISK = {
  read = 'read',
  write = 'write',
  exec = 'exec',
  destructive = 'destructive',
}

policy.RISKS = { 'read', 'write', 'exec', 'destructive' }

policy.ACTION = {
  deny = 'deny',
  ask = 'ask',
  allow = 'allow',
}

policy.RANK = {
  deny = 1,
  ask = 2,
  allow = 3,
}

policy.MODE = {
  plan = 'plan',
  ask = 'ask',
  accept_edits = 'accept_edits',
  auto = 'auto',
}

policy.PRESETS = {
  plan = { read = 'allow', write = 'deny', exec = 'deny', destructive = 'deny' },
  ask = { read = 'allow', write = 'ask', exec = 'ask', destructive = 'ask' },
  accept_edits = { read = 'allow', write = 'allow', exec = 'ask', destructive = 'ask' },
  auto = { read = 'allow', write = 'allow', exec = 'allow', destructive = 'ask' },
}

policy.DEFAULT_CEILING = policy.PRESETS.auto

policy.MODE_ALIASES = {
  plan = policy.MODE.plan,
  readonly = policy.MODE.plan,
  read = policy.MODE.plan,
  acceptedits = policy.MODE.accept_edits,
  autoedits = policy.MODE.accept_edits,
  editalways = policy.MODE.accept_edits,
  auto = policy.MODE.auto,
  bypass = policy.MODE.auto,
  bypasspermissions = policy.MODE.auto,
  dontask = policy.MODE.auto,
  fullauto = policy.MODE.auto,
  fullaccess = policy.MODE.auto,
  yolo = policy.MODE.auto,
  alwaysallow = policy.MODE.auto,
  alwaysproceed = policy.MODE.auto,
  dangerouslyskippermissions = policy.MODE.auto,
}

function policy.is_valid_mode(mode)
  return type(mode) == 'string' and policy.PRESETS[mode] ~= nil
end

function policy.is_valid_policy(value)
  if type(value) ~= 'table' then return false end

  for _, risk in ipairs(policy.RISKS) do
    if policy.RANK[value[risk]] == nil then return false end
  end

  return true
end

function policy.get_preset(mode)
  local preset = policy.PRESETS[mode] or policy.PRESETS.ask

  return {
    read = preset.read,
    write = preset.write,
    exec = preset.exec,
    destructive = preset.destructive,
  }
end

function policy._normalize_mode(value)
  if type(value) ~= 'string' or value == '' then return nil end

  return policy.MODE_ALIASES[value:lower():gsub('[%s_%-]+', '')]
end

function policy._find_mode(value, mode_map)
  if type(value) ~= 'string' or value == '' then return nil end
  if type(mode_map) == 'table' and policy.is_valid_mode(mode_map[value]) then return mode_map[value] end

  return policy._normalize_mode(value)
end

function policy.resolve_mode(mode, mode_map)
  if type(mode) == 'string' then return policy._find_mode(mode, mode_map) or policy.MODE.ask end
  if type(mode) ~= 'table' then return policy.MODE.ask end

  return policy._find_mode(mode.id, mode_map) or policy._find_mode(mode.name, mode_map) or policy.MODE.ask
end

function policy.clip(base, ceiling)
  if not base and not ceiling then return policy.get_preset(policy.MODE.auto) end
  if not base then return policy.clip(policy.DEFAULT_CEILING, ceiling) end
  if not ceiling then return policy.clip(base, policy.DEFAULT_CEILING) end

  local out = {}
  for _, risk in ipairs(policy.RISKS) do
    local left = policy.RANK[base[risk]] and base[risk] or policy.ACTION.ask
    local right = policy.RANK[ceiling[risk]] and ceiling[risk] or policy.ACTION.ask
    out[risk] = policy.RANK[left] <= policy.RANK[right] and left or right
  end

  return out
end

function policy.get_effective(mode, ceiling)
  return policy.clip(policy.get_preset(mode), ceiling or policy.DEFAULT_CEILING)
end

function policy.is_read_only(effective)
  if type(effective) ~= 'table' then return false end

  return effective.write == policy.ACTION.deny
    and effective.exec == policy.ACTION.deny
    and effective.destructive == policy.ACTION.deny
end

function policy.can_use_mode(mode, ceiling)
  if not policy.is_valid_mode(mode) then return false end
  if policy.is_read_only(ceiling) then return mode == policy.MODE.plan end

  return true
end

function policy.evaluate(effective, subject, opts)
  opts = opts or {}

  if subject.requires_choice == true then return { action = policy.ACTION.ask, can_grant_session = false } end

  local action = effective[subject.risk] or policy.ACTION.ask
  if action == policy.ACTION.deny then return { action = policy.ACTION.deny, can_grant_session = false } end

  if opts.can_auto_allow == false then return { action = policy.ACTION.ask, can_grant_session = false } end

  if action == policy.ACTION.allow then return { action = policy.ACTION.allow, can_grant_session = false } end

  local grantable = subject.risk ~= policy.RISK.destructive
    and type(subject.grant_key) == 'string'
    and subject.grant_key ~= ''
    and opts.can_grant_session ~= false

  if grantable and opts.grants and opts.grants:granted(subject.grant_key) then
    return { action = policy.ACTION.allow, can_grant_session = false }
  end

  return { action = policy.ACTION.ask, can_grant_session = grantable }
end

function policy.format(effective)
  return string.format(
    'read: %s · write: %s · exec: %s · destructive: %s',
    effective.read,
    effective.write,
    effective.exec,
    effective.destructive
  )
end

return policy
