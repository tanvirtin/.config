return function()
  local function ensure_line(ctx, row)
    if ctx.lines[row] ~= nil then return end
    local prefix = ''
    for _, frame in ipairs(ctx.frames) do
      local pad = string.rep(' ', frame.outer_indent)
      local border = '│'
      local col_start = #prefix + #pad
      prefix = prefix .. pad .. border .. string.rep(' ', frame.inner_pad)
      if frame.stroke then
        ctx.highlights[#ctx.highlights + 1] = {
          row = row - 1,
          col_start = col_start,
          col_end = col_start + #border,
          fill = frame.stroke,
          bold = false,
        }
      end
    end
    if ctx.indent > 0 then prefix = prefix .. string.rep(' ', ctx.indent) end
    ctx.lines[row] = prefix
  end

  return { ensure_line = ensure_line }
end
