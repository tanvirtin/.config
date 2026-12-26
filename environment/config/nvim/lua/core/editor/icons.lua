local icons = {}

function icons.get(fname, extension)
  local has_web_devicons, web_devicons = pcall(require, 'nvim-web-devicons')
  if not has_web_devicons or not web_devicons.has_loaded() then return { color = '' } end
  local icon, color = web_devicons.get_icon(fname, extension)
  return { icon = icon, color = color }
end

return icons
