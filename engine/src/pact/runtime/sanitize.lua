return function()
  local function sanitize(raw)
    if raw == nil then return '' end
    return (tostring(raw):gsub('[\r\n]+', ' '))
  end

  return { sanitize = sanitize }
end
