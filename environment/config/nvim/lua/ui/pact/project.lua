local Tile = require('ui.pixel.Tile')
local scene = require('ui.pact.scene')

local project = {}

project.CELL_WIDTH = Tile.CELL[1]
project.CELL_HEIGHT = Tile.CELL[2]

function project._parse_color(value)
  if type(value) == 'table' and #value == 3 then return value end
  if type(value) == 'number' then
    return {
      math.floor(value / 65536) % 256,
      math.floor(value / 256) % 256,
      value % 256,
    }
  end
  if type(value) ~= 'string' then return nil end

  local r, g, b = value:match('^#(%x%x)(%x%x)(%x%x)$')
  if r then return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } end

  local sr, sg, sb = value:match('^#(%x)(%x)(%x)$')
  if sr then return { tonumber(sr .. sr, 16), tonumber(sg .. sg, 16), tonumber(sb .. sb, 16) } end

  return nil
end

function project._parse_view_box(raw, width_px, height_px)
  if type(raw) == 'string' then
    local x, y, w, h = raw:match('^%s*([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)%s*$')
    if x and y and w and h then
      local nw, nh = tonumber(w), tonumber(h)
      if nw and nh and nw > 0 and nh > 0 then return { x = tonumber(x), y = tonumber(y), w = nw, h = nh } end
    end
  end

  return { x = 0, y = 0, w = math.max(1, width_px), h = math.max(1, height_px) }
end

function project._collect_text_runs(node, inherited, defs, out)
  if not node then return end

  if node.node_type == 'text' then
    if node.value ~= '' then
      out[#out + 1] = {
        text = node.value,
        fill = inherited and inherited.fill or nil,
        bold = inherited and inherited['font-weight'] == 'bold' or false,
      }
    end
    return
  end

  if node.node_type == 'fragment' or node.node_type == 'resolved_root' then
    local list = node.children or (node.tree and { node.tree }) or {}
    for _, child in ipairs(list) do
      project._collect_text_runs(child, inherited, node.defs or defs, out)
    end
    return
  end

  if node.node_type == 'element' then
    local style = scene.resolve_style(node.attrs, inherited, node.defs or defs)
    for _, child in ipairs(node.children or {}) do
      project._collect_text_runs(child, style.inherited, node.defs or defs, out)
    end
  end
end

function project._parse_path_segments(d, transform)
  local segments = {}
  if type(d) ~= 'string' or d == '' then return segments end

  local tokens = {}
  local pos = 1
  local total = #d
  while pos <= total do
    local _, ws_end = d:find('^[%s,]+', pos)
    if ws_end then
      pos = ws_end + 1
    else
      local s, e, cmd_tok = d:find('^([MmLlHhVvQqZz])', pos)
      if s then
        tokens[#tokens + 1] = cmd_tok
        pos = e + 1
      else
        local ns, ne, num_tok = d:find('^([%-+]?%d+%.?%d*)', pos)
        if ns then
          tokens[#tokens + 1] = num_tok
          pos = ne + 1
        else
          pos = pos + 1
        end
      end
    end
  end

  local sx, sy, ox, oy = transform.sx, transform.sy, transform.ox, transform.oy
  local cx, cy, start_x, start_y = 0, 0, 0, 0
  local cmd = nil
  local i = 1

  while i <= #tokens do
    local tok = tokens[i]
    if tok:match('^[A-Za-z]$') then
      cmd = tok
      i = i + 1
      if cmd == 'Z' or cmd == 'z' then
        segments[#segments + 1] = {
          x1 = (cx - ox) * sx,
          y1 = (cy - oy) * sy,
          x2 = (start_x - ox) * sx,
          y2 = (start_y - oy) * sy,
        }
        cx, cy = start_x, start_y
      end
    elseif cmd == 'M' or cmd == 'm' then
      local nx, ny = tonumber(tokens[i]), tonumber(tokens[i + 1])
      if not nx or not ny then break end
      if cmd == 'm' then
        cx, cy = cx + nx, cy + ny
      else
        cx, cy = nx, ny
      end
      start_x, start_y = cx, cy
      cmd = cmd == 'm' and 'l' or 'L'
      i = i + 2
    elseif cmd == 'L' or cmd == 'l' then
      local nx, ny = tonumber(tokens[i]), tonumber(tokens[i + 1])
      if not nx or not ny then break end
      local tx = cmd == 'l' and (cx + nx) or nx
      local ty = cmd == 'l' and (cy + ny) or ny
      segments[#segments + 1] = {
        x1 = (cx - ox) * sx,
        y1 = (cy - oy) * sy,
        x2 = (tx - ox) * sx,
        y2 = (ty - oy) * sy,
      }
      cx, cy = tx, ty
      i = i + 2
    elseif cmd == 'H' or cmd == 'h' then
      local nx = tonumber(tokens[i])
      if not nx then break end
      local tx = cmd == 'h' and (cx + nx) or nx
      segments[#segments + 1] = {
        x1 = (cx - ox) * sx,
        y1 = (cy - oy) * sy,
        x2 = (tx - ox) * sx,
        y2 = (cy - oy) * sy,
      }
      cx = tx
      i = i + 1
    elseif cmd == 'V' or cmd == 'v' then
      local ny = tonumber(tokens[i])
      if not ny then break end
      local ty = cmd == 'v' and (cy + ny) or ny
      segments[#segments + 1] = {
        x1 = (cx - ox) * sx,
        y1 = (cy - oy) * sy,
        x2 = (cx - ox) * sx,
        y2 = (ty - oy) * sy,
      }
      cy = ty
      i = i + 1
    elseif cmd == 'Q' or cmd == 'q' then
      local qx, qy = tonumber(tokens[i]), tonumber(tokens[i + 1])
      local ex, ey = tonumber(tokens[i + 2]), tonumber(tokens[i + 3])
      if not qx or not qy or not ex or not ey then break end
      if cmd == 'q' then
        qx, qy, ex, ey = cx + qx, cy + qy, cx + ex, cy + ey
      end
      local px, py = cx, cy
      for step = 1, 8 do
        local t = step / 8
        local mt = 1 - t
        local nx = mt * mt * cx + 2 * mt * t * qx + t * t * ex
        local ny = mt * mt * cy + 2 * mt * t * qy + t * t * ey
        segments[#segments + 1] = {
          x1 = (px - ox) * sx,
          y1 = (py - oy) * sy,
          x2 = (nx - ox) * sx,
          y2 = (ny - oy) * sy,
        }
        px, py = nx, ny
      end
      cx, cy = ex, ey
      i = i + 4
    else
      i = i + 1
    end
  end

  return segments
end

function project._find_clip_rect(clip_attr, defs, transform)
  if type(clip_attr) ~= 'string' or not defs then return nil end
  local ref_id = clip_attr:match('^url%(#([^%)]+)%)$')
  if not ref_id then return nil end

  local clip_node = defs[ref_id]
  if not clip_node or clip_node.kind ~= 'clip_path' then return nil end

  for _, child in ipairs(clip_node.children or {}) do
    if child.node_type == 'element' and child.kind == 'rect' then
      local a = child.attrs or {}
      return {
        x = ((tonumber(a.x) or 0) - transform.ox) * transform.sx,
        y = ((tonumber(a.y) or 0) - transform.oy) * transform.sy,
        w = (tonumber(a.width) or 0) * transform.sx,
        h = (tonumber(a.height) or 0) * transform.sy,
      }
    end
  end
  return nil
end

function project._collect_svg_commands(node, inherited, defs, transform, commands)
  if not node then return end

  if node.node_type == 'fragment' or node.node_type == 'resolved_root' then
    local list = node.children or (node.tree and { node.tree }) or {}
    for _, child in ipairs(list) do
      project._collect_svg_commands(child, inherited, node.defs or defs, transform, commands)
    end
    return
  end

  if node.node_type == 'repeat' then
    for _, entry in ipairs(node.entries or {}) do
      for _, child in ipairs(entry.children or {}) do
        project._collect_svg_commands(child, inherited, defs, transform, commands)
      end
    end
    return
  end

  if node.node_type ~= 'element' then return end

  local local_defs = node.defs or defs
  local style = scene.resolve_style(node.attrs, inherited, local_defs)
  local attrs = style.attrs
  local opacity = tonumber(attrs.opacity) or 1
  local fill_rgb = project._parse_color(attrs.fill)
  local stroke_rgb = project._parse_color(attrs.stroke)
  local sx, sy = transform.sx, transform.sy
  local ox, oy = transform.ox, transform.oy
  local smin = math.min(sx, sy)
  local clip_rect = project._find_clip_rect(attrs['clip-path'], local_defs, transform)

  if clip_rect then
    commands[#commands + 1] = {
      kind = 'scissor_start',
      x = clip_rect.x,
      y = clip_rect.y,
      w = clip_rect.w,
      h = clip_rect.h,
    }
  end

  if node.kind == 'rect' then
    local x = ((tonumber(attrs.x) or 0) - ox) * sx
    local y = ((tonumber(attrs.y) or 0) - oy) * sy
    local w = (tonumber(attrs.width) or 0) * sx
    local h = (tonumber(attrs.height) or 0) * sy
    local radius = (tonumber(attrs.rx) or 0) * smin
    if fill_rgb then
      commands[#commands + 1] = {
        kind = 'rectangle',
        x = x,
        y = y,
        w = w,
        h = h,
        color = fill_rgb,
        opacity = opacity,
        radius = radius,
      }
    end
    if stroke_rgb then
      commands[#commands + 1] = {
        kind = 'border',
        x = x,
        y = y,
        w = w,
        h = h,
        width = math.max(1, (tonumber(attrs['stroke-width']) or 1) * smin),
        color = stroke_rgb,
        opacity = opacity,
        radius = radius,
      }
    end
  elseif node.kind == 'circle' and fill_rgb then
    local cx = ((tonumber(attrs.cx) or 0) - ox) * sx
    local cy = ((tonumber(attrs.cy) or 0) - oy) * sy
    local radius = (tonumber(attrs.r) or 1) * smin
    commands[#commands + 1] = {
      kind = 'custom',
      shape = 'circle',
      cx = cx,
      cy = cy,
      r = radius,
      color = fill_rgb,
      opacity = opacity,
      draw = function(bitmap, cmd)
        bitmap:disc(cmd.cx, cmd.cy, cmd.r, cmd.color, cmd.opacity)
      end,
    }
  elseif node.kind == 'line' and (stroke_rgb or fill_rgb) then
    local x1 = ((tonumber(attrs.x1) or 0) - ox) * sx
    local y1 = ((tonumber(attrs.y1) or 0) - oy) * sy
    local x2 = ((tonumber(attrs.x2) or 0) - ox) * sx
    local y2 = ((tonumber(attrs.y2) or 0) - oy) * sy
    local width = math.max(1, (tonumber(attrs['stroke-width']) or 1) * smin)
    local color = stroke_rgb or fill_rgb
    commands[#commands + 1] = {
      kind = 'custom',
      shape = 'line',
      x1 = x1,
      y1 = y1,
      x2 = x2,
      y2 = y2,
      width = width,
      color = color,
      opacity = opacity,
      draw = function(bitmap, cmd)
        bitmap:line(cmd.x1, cmd.y1, cmd.x2, cmd.y2, cmd.width, cmd.color, cmd.opacity)
      end,
    }
  elseif node.kind == 'path' and (stroke_rgb or fill_rgb) then
    local segments = project._parse_path_segments(attrs.d, transform)
    local width = math.max(1, (tonumber(attrs['stroke-width']) or 1) * smin)
    local color = stroke_rgb or fill_rgb
    if #segments > 0 then
      commands[#commands + 1] = {
        kind = 'custom',
        shape = 'path',
        segments = segments,
        width = width,
        color = color,
        opacity = opacity,
        draw = function(bitmap, cmd)
          for _, seg in ipairs(cmd.segments) do
            bitmap:line(seg.x1, seg.y1, seg.x2, seg.y2, cmd.width, cmd.color, cmd.opacity)
          end
        end,
      }
    end
  end

  for _, child in ipairs(node.children or {}) do
    project._collect_svg_commands(child, style.inherited, local_defs, transform, commands)
  end

  if clip_rect then commands[#commands + 1] = { kind = 'scissor_end' } end
end

function project._display_width(text)
  local count = 0
  local i = 1
  local len = #text
  while i <= len do
    local byte = text:byte(i)
    if byte < 128 then
      i = i + 1
    elseif byte < 224 then
      i = i + 2
    elseif byte < 240 then
      i = i + 3
    else
      i = i + 4
    end
    count = count + 1
  end
  return count
end

function project._ensure_line(state_ctx, row)
  local plan = state_ctx.plan
  if plan.lines[row] ~= nil then return end

  local line = ''
  for _, frame in ipairs(state_ctx.frames) do
    local pad_before = string.rep(' ', frame.outer_indent)
    line = line .. pad_before
    local col_start = #line
    line = line .. frame.vbar
    local col_end = #line
    plan.highlights[#plan.highlights + 1] = {
      row = row - 1,
      col_start = col_start,
      col_end = col_end,
      fill = frame.stroke,
      bold = false,
    }
    line = line .. string.rep(' ', frame.inner_pad)
  end

  if state_ctx.indent > 0 then line = line .. string.rep(' ', state_ctx.indent) end
  plan.lines[row] = line
end

function project._append_runs_to_line(state_ctx, row_index, runs)
  project._ensure_line(state_ctx, row_index)
  local plan = state_ctx.plan
  local line = plan.lines[row_index]

  for _, run in ipairs(runs) do
    local safe_text = (tostring(run.text):gsub('[\r\n]+', ' '))
    local col_start = #line
    line = line .. safe_text
    local col_end = #line
    if (run.fill and run.fill ~= '') or run.bold then
      plan.highlights[#plan.highlights + 1] = {
        row = row_index - 1,
        col_start = col_start,
        col_end = col_end,
        fill = (run.fill and run.fill ~= '') and run.fill or nil,
        bold = run.bold,
      }
    end
  end

  plan.lines[row_index] = line
end

function project._render_svg(node, style, local_defs, state_ctx)
  local attrs = style.attrs
  local width_cells = math.max(1, tonumber(attrs.width) or 2)
  local height_cells = math.max(1, tonumber(attrs.height) or 1)
  local width_px = width_cells * project.CELL_WIDTH
  local height_px = height_cells * project.CELL_HEIGHT
  local vb = project._parse_view_box(attrs.viewBox, width_px, height_px)
  local transform = {
    ox = vb.x,
    oy = vb.y,
    sx = width_px / vb.w,
    sy = height_px / vb.h,
  }

  local commands = {}
  for _, child in ipairs(node.children or {}) do
    project._collect_svg_commands(child, style.inherited, local_defs, transform, commands)
  end

  local row = state_ctx.inline_row or (#state_ctx.plan.lines + 1)
  project._ensure_line(state_ctx, row)
  local col = #(state_ctx.plan.lines[row] or '')
  local fallback = attrs.fallback ~= nil and tostring(attrs.fallback) or string.rep(' ', width_cells)

  state_ctx.plan.surfaces[#state_ctx.plan.surfaces + 1] = {
    row = row - 1,
    col = col,
    width_cells = width_cells,
    height_cells = height_cells,
    width_px = width_px,
    height_px = height_px,
    view_box = vb,
    commands = commands,
    fallback = fallback,
  }

  if not state_ctx.pixels then
    local run = {
      text = fallback,
      fill = style.inherited.fill,
      bold = style.inherited['font-weight'] == 'bold',
    }
    project._append_runs_to_line(state_ctx, row, { run })
  else
    local placeholder = string.rep(' ', width_cells)
    project._append_runs_to_line(state_ctx, row, { { text = placeholder } })
  end
end

function project._walk(node, inherited, defs, state_ctx)
  if not node then return end

  if node.node_type == 'resolved_root' then
    project._walk(node.tree, inherited, node.defs or defs, state_ctx)
    return
  end

  if node.node_type == 'fragment' then
    for _, child in ipairs(node.children or {}) do
      project._walk(child, inherited, defs, state_ctx)
    end
    return
  end

  if node.node_type == 'repeat' then
    for _, entry in ipairs(node.entries or {}) do
      local row_start = #state_ctx.plan.lines
      local prev_key = state_ctx.current_key
      state_ctx.current_key = prev_key and (prev_key .. '/' .. entry.key) or entry.key

      for _, child in ipairs(entry.children or {}) do
        project._walk(child, inherited, defs, state_ctx)
      end

      local row_end = math.max(row_start, #state_ctx.plan.lines - 1)
      state_ctx.plan.regions[#state_ctx.plan.regions + 1] = {
        key = state_ctx.current_key,
        row_start = row_start,
        row_end = row_end,
      }
      state_ctx.current_key = prev_key
    end
    return
  end

  if node.node_type == 'text' then
    if node.value ~= '' then
      local row = state_ctx.inline_row or (#state_ctx.plan.lines + 1)
      project._append_runs_to_line(state_ctx, row, {
        {
          text = node.value,
          fill = inherited and inherited.fill or nil,
          bold = inherited and inherited['font-weight'] == 'bold' or false,
        },
      })
    end
    return
  end

  if node.node_type ~= 'element' then return end

  local local_defs = node.defs or defs
  local style = scene.resolve_style(node.attrs, inherited, local_defs)
  local attrs = style.attrs
  local start_row = #state_ctx.plan.lines

  if node.kind == 'buffer' then
    state_ctx.plan.buffer_mode = attrs.mode or 'generated'
    state_ctx.plan.buffer_key = attrs.key
    for _, child in ipairs(node.children or {}) do
      project._walk(child, style.inherited, local_defs, state_ctx)
    end
    return
  end

  if node.kind == 'svg' then
    project._render_svg(node, style, local_defs, state_ctx)
  elseif node.kind == 'input' then
    local row = state_ctx.inline_row or (#state_ctx.plan.lines + 1)
    local raw_value = attrs.value ~= nil and tostring(attrs.value) or ''
    local shown = raw_value ~= '' and raw_value or (attrs.placeholder and tostring(attrs.placeholder) or '')
    local tone = raw_value ~= '' and (style.inherited.fill or '#c0caf5') or '#565f89'
    project._append_runs_to_line(state_ctx, row, {
      { text = '[ ', fill = '#3b4261', bold = false },
      { text = shown, fill = tone, bold = false },
      { text = ' ]', fill = '#3b4261', bold = false },
    })
  elseif node.kind == 'text' or node.kind == 'tspan' then
    local runs = {}
    project._collect_text_runs(node, style.inherited, local_defs, runs)
    local row = state_ctx.inline_row or (#state_ctx.plan.lines + 1)
    if #runs == 0 then
      project._ensure_line(state_ctx, row)
    else
      project._append_runs_to_line(state_ctx, row, runs)
    end
    if attrs.stroke and not state_ctx.inline_row then
      local line = state_ctx.plan.lines[row] or ''
      state_ctx.plan.highlights[#state_ctx.plan.highlights + 1] = {
        row = row - 1,
        col_start = 0,
        col_end = #line,
        fill = attrs.stroke,
        bold = false,
      }
    end
  elseif node.kind == 'group' or node.kind == 'rect' then
    local direction = attrs.direction or 'column'
    local gap = tonumber(attrs.gap) or 0
    local padding = tonumber(attrs.padding) or 0
    local prev_indent = state_ctx.indent
    local boxed = node.kind == 'rect' and attrs.stroke and not state_ctx.inline_row
    local top_row = nil
    local rounded = (tonumber(attrs.rx) or 0) > 0

    if boxed then
      top_row = #state_ctx.plan.lines + 1
      state_ctx.plan.lines[top_row] = ''
      state_ctx.frames[#state_ctx.frames + 1] = {
        outer_indent = state_ctx.indent,
        inner_pad = math.max(1, padding),
        stroke = attrs.stroke,
        vbar = '│',
      }
      state_ctx.indent = 0
    elseif padding > 0 and not state_ctx.inline_row then
      state_ctx.indent = state_ctx.indent + padding
    end

    if direction == 'row' then
      local row_index = state_ctx.inline_row or (#state_ctx.plan.lines + 1)
      local prev_inline = state_ctx.inline_row
      state_ctx.inline_row = row_index
      local sep = gap > 0 and string.rep(' ', gap) or ''

      for index, child in ipairs(node.children or {}) do
        if sep ~= '' and index > 1 and state_ctx.plan.lines[row_index] and #state_ctx.plan.lines[row_index] > 0 then
          state_ctx.plan.lines[row_index] = state_ctx.plan.lines[row_index] .. sep
        end
        project._walk(child, style.inherited, local_defs, state_ctx)
      end

      state_ctx.inline_row = prev_inline
    else
      for index, child in ipairs(node.children or {}) do
        if index > 1 and gap > 0 and not state_ctx.inline_row then
          for _ = 1, gap do
            local blank = #state_ctx.plan.lines + 1
            if #state_ctx.frames > 0 then
              project._ensure_line(state_ctx, blank)
            else
              state_ctx.plan.lines[blank] = ''
            end
          end
        end
        project._walk(child, style.inherited, local_defs, state_ctx)
      end
    end

    state_ctx.indent = prev_indent

    if boxed then
      local frame = table.remove(state_ctx.frames)
      local inner_end = #state_ctx.plan.lines
      local outer_prefix = ''
      for _, outer in ipairs(state_ctx.frames) do
        outer_prefix = outer_prefix
          .. string.rep(' ', outer.outer_indent)
          .. outer.vbar
          .. string.rep(' ', outer.inner_pad)
      end
      outer_prefix = outer_prefix .. string.rep(' ', frame.outer_indent)
      local prefix_cells = project._display_width(outer_prefix)

      local max_cells = math.max(24, (state_ctx.width or 48) - prefix_cells - 2)
      local widest = 0
      for row_idx = top_row + 1, inner_end do
        local cells = project._display_width(state_ctx.plan.lines[row_idx]) - prefix_cells
        if cells > widest then widest = cells end
      end
      local box_cells = math.max(widest + frame.inner_pad + 1, math.min(max_cells, math.max(widest + 2, 32)))
      local inner_cells = math.max(4, box_cells - 2)

      local tl = rounded and '╭' or '┌'
      local tr = rounded and '╮' or '┐'
      local bl = rounded and '╰' or '└'
      local br = rounded and '╯' or '┘'
      local bar = string.rep('─', inner_cells)

      local top_border = outer_prefix .. tl .. bar .. tr
      state_ctx.plan.lines[top_row] = top_border
      state_ctx.plan.highlights[#state_ctx.plan.highlights + 1] = {
        row = top_row - 1,
        col_start = #outer_prefix,
        col_end = #top_border,
        fill = attrs.stroke,
        bold = false,
      }

      for row_idx = top_row + 1, inner_end do
        local line = state_ctx.plan.lines[row_idx]
        local used = project._display_width(line) - prefix_cells
        local pad_right = math.max(1, box_cells - 1 - used)
        local padded = line .. string.rep(' ', pad_right)
        local col_start = #padded
        padded = padded .. '│'
        state_ctx.plan.lines[row_idx] = padded
        state_ctx.plan.highlights[#state_ctx.plan.highlights + 1] = {
          row = row_idx - 1,
          col_start = col_start,
          col_end = #padded,
          fill = attrs.stroke,
          bold = false,
        }
      end

      local bottom_row = #state_ctx.plan.lines + 1
      local bottom_border = outer_prefix .. bl .. bar .. br
      state_ctx.plan.lines[bottom_row] = bottom_border
      state_ctx.plan.highlights[#state_ctx.plan.highlights + 1] = {
        row = bottom_row - 1,
        col_start = #outer_prefix,
        col_end = #bottom_border,
        fill = attrs.stroke,
        bold = false,
      }
    end
  else
    for _, child in ipairs(node.children or {}) do
      project._walk(child, style.inherited, local_defs, state_ctx)
    end
  end

  if node.events and next(node.events) ~= nil then
    local end_row = math.max(start_row, #state_ctx.plan.lines - 1)
    state_ctx.plan.hits[#state_ctx.plan.hits + 1] = {
      row_start = start_row,
      row_end = end_row,
      events = node.events,
      key = state_ctx.current_key,
    }
  end
end

function project.build_plan(resolved_root, opts)
  opts = opts or {}
  local plan = {
    buffer_mode = nil,
    buffer_key = nil,
    lines = {},
    highlights = {},
    hits = {},
    regions = {},
    surfaces = {},
  }

  local state_ctx = {
    plan = plan,
    pixels = opts.pixels == true,
    width = opts.width,
    inline_row = nil,
    indent = 0,
    frames = {},
    current_key = nil,
  }

  project._walk(resolved_root, {}, nil, state_ctx)

  if #plan.lines == 0 then plan.lines[1] = '' end

  return plan
end

function project.build_chunks(plan)
  local by_row = {}
  for _, hl in ipairs(plan.highlights or {}) do
    local key = hl.row + 1
    by_row[key] = by_row[key] or {}
    by_row[key][#by_row[key] + 1] = hl
  end

  local rows = {}
  for row_index, line in ipairs(plan.lines or {}) do
    local spans = by_row[row_index] or {}
    table.sort(spans, function(a, b)
      if a.col_start ~= b.col_start then return a.col_start < b.col_start end
      return a.col_end < b.col_end
    end)

    local chunks = {}
    local cursor = 0
    for _, span in ipairs(spans) do
      if span.col_start > cursor then chunks[#chunks + 1] = { line:sub(cursor + 1, span.col_start) } end
      if span.col_end > span.col_start and span.col_start >= cursor then
        chunks[#chunks + 1] = { line:sub(span.col_start + 1, span.col_end), span.fill }
        cursor = span.col_end
      end
    end
    if cursor < #line then chunks[#chunks + 1] = { line:sub(cursor + 1) } end
    if #chunks == 0 then chunks[1] = { '' } end
    rows[row_index] = chunks
  end

  return rows
end

return project
