local env = {}

local seeded = false

function env.get_time()
  return os.time()
end

function env.generate_id()
  if not seeded then
    math.randomseed(os.time() + math.floor(os.clock() * 1000000))
    seeded = true
  end

  return math.random(1, 2 ^ 52)
end

return env
