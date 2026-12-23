local health = {}

function health.start(name)
  vim.health.start(name)
end

function health.mark_ok(message)
  vim.health.ok(message)
end

function health.mark_info(message)
  vim.health.info(message)
end

function health.warn(message, advice)
  vim.health.warn(message, advice)
end

function health.fail(message, advice)
  vim.health.error(message, advice)
end

return health
