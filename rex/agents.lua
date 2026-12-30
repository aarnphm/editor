-- Agent board: every agent pane on this Rex server, the ones that need you first.
local TERM = "com.superlogical.terminal"
local RANK = { blocked = 1, error = 2, done = 3, unknown = 4, idle = 5, working = 6 }
local AGENTS = {
  claude = "claude-code",
  codex = "codex",
  gemini = "gemini",
  opencode = "opencode",
  agy = "agy",
  ["cursor-agent"] = "cursor",
  pi = "pi",
}

local style = rex.tui.style
local DIM, BOLD = style { dim = true }, style { bold = true }
local SELECTED = style { fg = "#100f0f", bg = "#cdd597" }
local ACTIVE = style { fg = "#100f0f", bg = "#fdb2a2", bold = true }
local FILL = { light = "#e6e4d9", dark = "#282726" }
local BAR = style { bg = FILL }
local CURSOR = style { reverse = true }
local TAB = style { fg = { light = "#6f6e69", dark = "#b7b5ac" }, bg = FILL }
local COLOR = {
  blocked = style { fg = { light = "#bc5215", dark = "#fdb2a2" }, bold = true },
  error = style { fg = { light = "#af3029", dark = "#d14d41" }, bold = true },
  done = style { fg = { light = "#66800b", dark = "#cdd597" } },
  working = style { fg = { light = "#205ea6", dark = "#4385be" } },
  idle = DIM,
  unknown = DIM,
}

-- Rex has no icon field for custom blocks, so the tab title carries this one. icon.svg is the full drawing.
local ICON = "◳"
local PANE = style { fg = { light = "#66800b", dark = "#cdd597" } }
local LIT = style { fg = { light = "#bc5215", dark = "#fdb2a2" } }

local function term(row, method, args)
  return rex.call(TERM .. "." .. method, { session_id = row.session_id, block_id = row.block_id, args = args or {} })
end

local function basename(path) return (path or ""):match "([^/]+)$" end

-- The agent in a pane: by its status record, else by its foreground program.
local function identify(record, process)
  local fg = process and process.foreground
  -- Argon reports to Rex as codex.
  if fg and basename(fg.script) == "argon" then return "argon" end
  if record and record.effective_app then return record.effective_app end
  if not fg then return nil end
  return AGENTS[basename(fg.argv0) or ""] or AGENTS[basename(fg.invoked_path) or ""] or AGENTS[fg.name or ""]
end

local function most_urgent(records)
  local best
  for _, r in ipairs(records or {}) do
    if not best or (RANK[r.state] or 9) < (RANK[best.state] or 9) then best = r end
  end
  return best
end

-- Another server can show this board while this one runs it. Rex then keeps it here in a session with no windows.
local function hosted_in(self, session_id)
  local listing = rex.call("session.list_blocks", { session_id = session_id })
  for _, b in ipairs(listing and listing.blocks or {}) do
    if b.block_id == self.id then return true end
  end
  return false
end

-- Where each block of a layer is, as fractions of the tab. A floating layer's rects are relative to the tab too.
local function places(node, out)
  if not node then return out end
  if node.block_id then out[node.block_id] = node.rect end
  if node.split then
    places(node.split.before, out)
    places(node.split.after, out)
  end
  return out
end

local function program(process)
  local fg = process and process.foreground
  local name = fg and (basename(fg.argv0) or fg.name)
  return name and name:gsub("^%-", "") or nil
end

local function collect(self)
  local rows, list, err = {}, rex.call("session.list", {})
  if not list then return nil, err end
  local open = {}
  local spare
  for _, s in ipairs(list.sessions) do
    local view = rex.call("session.view", { session_id = s.session_id })
    local first = view and view.windows and view.windows[1]
    if first then
      spare = spare or { session_id = s.session_id, session = s.label, window_id = first.window_id }
    elseif not self.cache.session_id and hosted_in(self, s.session_id) then
      self.cache.session_id, self.cache.hosted = s.session_id, true
    end
    for _, w in ipairs(view and view.windows or {}) do
      local panes = {}
      for _, layer in ipairs(w.layers or {}) do
        local at = places(layer.layout, {})
        for _, b in ipairs(layer.blocks or {}) do
          open[b.block_id] = true
          local pane = {
            session_id = s.session_id,
            window_id = w.window_id,
            block_id = b.block_id,
            focused = w.focused_block_id == b.block_id,
            terminal = b.creator_name == TERM,
            float = layer.kind ~= "tiled",
            rect = at[b.block_id] or { 0, 0, 1, 1 },
            name = b.label or "?",
          }
          panes[#panes + 1] = pane
          if b.block_id == self.id then
            self.cache.session_id, self.cache.window_id, self.cache.hosted = s.session_id, w.window_id, false
          end
          if b.creator_name == TERM then
            local row = {
              session_id = s.session_id,
              session = s.label or "?",
              window_id = w.window_id,
              block_id = b.block_id,
              focused = w.focused_block_id == b.block_id,
              host = b.host,
            }
            local status, process = term(row, "program_status"), term(row, "process")
            local record = most_urgent(status and status.records)
            row.app = identify(record, process)
            local given = self.state.tasks and self.state.tasks[b.block_id]
            local ended = given and not row.app and process and not process.foreground and process.last_exit
            if ended then
              row.app, row.exit_code = given.agent, ended.exit_code
            end
            pane.name = row.app or program(process) or pane.name
            if row.app then
              pane.agent, row.panes = true, panes
              row.state = record and record.state or ended and "done" or "unknown"
              row.kind, row.msg = record and record.kind, record and record.msg
              row.since = record and record.updated_at
              row.path = process and process.foreground and process.foreground.cwd
              if ended then row.path = given.dir end
              row.cwd = basename(row.path)
              row.home = process and process.home
              row.task = given
                and { task = given.task, checks = rex.json.array(given.checks), verdict = given.verdict }
              rows[#rows + 1] = row
            end
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    local x, y = RANK[a.state] or 9, RANK[b.state] or 9
    if x ~= y then return x < y end
    return a.block_id < b.block_id
  end)
  self.cache.spare, self.cache.open = spare, open
  return rows
end

local function selected(self)
  for i, row in ipairs(self.cache.rows or {}) do
    if row.block_id == self.state.block_id then return row, i end
  end
end

-- A pane's colors, from the escape codes Rex returns. Colors 0 to 15 stay names so the theme sets them.
local NAMES = { [0] = "black", "red", "green", "yellow", "blue", "magenta", "cyan", "white" }
local ATTRS = { [1] = "bold", [2] = "dim", [3] = "italic", [4] = "underline", [7] = "reverse", [9] = "strikethrough" }

local function palette(n)
  if n < 8 then return NAMES[n] end
  if n < 16 then return "bright_" .. NAMES[n - 8] end
  if n >= 232 then return ("#%02x%02x%02x"):format(8 + (n - 232) * 10, 8 + (n - 232) * 10, 8 + (n - 232) * 10) end
  local level = function(v) return v == 0 and 0 or 55 + v * 40 end
  n = n - 16
  return ("#%02x%02x%02x"):format(level(math.floor(n / 36)), level(math.floor(n / 6) % 6), level(n % 6))
end

local function sgr(now, params)
  local codes, i = {}, 1
  for part in (params .. ";"):gmatch "([^;]*);" do
    codes[#codes + 1] = part
  end
  while i <= #codes do
    local code = tonumber(codes[i]:match "^%d+") or 0
    if code == 0 then
      now = {}
    elseif codes[i] == "4:0" or code == 24 then
      now.underline = nil
    elseif ATTRS[code] then
      now[ATTRS[code]] = true
    elseif code == 22 then
      now.bold, now.dim = nil, nil
    elseif code == 23 or code == 27 or code == 29 then
      now[ATTRS[code - 20]] = nil
    elseif code == 38 or code == 48 then
      local slot, kind = code == 38 and "fg" or "bg", tonumber(codes[i + 1])
      if kind == 5 then
        now[slot] = palette(tonumber(codes[i + 2]) or 0)
        i = i + 2
      elseif kind == 2 then
        local rgb = { tonumber(codes[i + 2]) or 0, tonumber(codes[i + 3]) or 0, tonumber(codes[i + 4]) or 0 }
        now[slot] = ("#%02x%02x%02x"):format(rgb[1], rgb[2], rgb[3])
        i = i + 4
      end
    elseif code == 39 then
      now.fg = nil
    elseif code == 49 then
      now.bg = nil
    elseif code >= 30 and code <= 37 then
      now.fg = palette(code - 30)
    elseif code >= 40 and code <= 47 then
      now.bg = palette(code - 40)
    elseif code >= 90 and code <= 97 then
      now.fg = palette(code - 82)
    elseif code >= 100 and code <= 107 then
      now.bg = palette(code - 92)
    end
    i = i + 1
  end
  return now
end

-- One screen row as styled spans, and the style in effect after it.
-- The pane that the preview keys act on: the one picked in the agent's tab, or the agent itself.
local function picked_pane(self)
  local row = selected(self)
  local agent
  for _, pane in ipairs(row and row.panes or {}) do
    if pane.block_id == self.state.pane then return pane end
    if pane.block_id == row.block_id then agent = pane end
  end
  return agent
end

local function spans(line, now)
  local out, plain = {}, true
  local function put(text)
    if text == "" then return end
    plain = plain and not text:find "%S"
    out[#out + 1] = next(now) and style(now)(text) or text
  end
  line = line:gsub("\27%].-\7", ""):gsub("\27%].-\27\\", ""):gsub("\r", "")
  local at = 1
  while true do
    local from, to, params, final = line:find("\27%[([%d;:?]*)(%a)", at)
    put(line:sub(at, (from or 0) - 1))
    if not from then break end
    if final == "m" then
      now = sgr(now, params)
    elseif final == "C" then
      out[#out + 1] = string.rep(" ", tonumber(params) or 1)
    end
    at = to + 1
  end
  return out, now, plain and not next(now)
end

-- Rex gives no row count, but names the last row when asked for one past the end.
local function last_row(row)
  local _, err = term(row, "format", { area = { from = { tag = "screen", x = 0, y = 2147483647 } } })
  return tonumber(tostring(err):match "numbered 0 to (%d+)")
end

-- A pane's text as styled lines, from row `top` of its history or the live screen.
local function read_pane(self, pane, top, left)
  local area = { from = { tag = "active", x = 0, y = 0 } }
  if top then
    local size = term(pane, "size")
    area = {
      from = { tag = "screen", x = 0, y = top },
      to = {
        tag = "screen",
        x = (size and size.columns or 80) - 1,
        y = math.min(self.cache.last, top + self.cache.height - 1),
      },
    }
  end
  if left and left > 0 then
    local size = term(pane, "size") or { columns = 80, rows = 24 }
    area.from.x = math.min(left, size.columns - 1)
    area.to = { tag = "active", x = size.columns - 1, y = size.rows - 1 }
    area.rectangle = true
  end
  local args, out, err = { format = "vt", trim = true, area = area, extra_cursor = left ~= nil }, nil, nil
  if pane.terminal then
    out, err = term(pane, "format", args)
  else
    out, err = rex.call("block.method", {
      session_id = pane.session_id,
      block_id = pane.block_id,
      method = "format",
      args = args,
    })
  end
  if not out and top then return nil end
  local lines, now, blank = { blank = {} }, {}, nil
  local filled = 0
  for line in ((out and out.content or tostring(err)) .. "\n"):gmatch "(.-)\n" do
    lines[#lines + 1], now, blank = spans(line, now)
    lines.blank[#lines] = blank
    if not blank then filled = #lines end
  end
  if not top then
    for i = #lines, filled + 1, -1 do
      lines[i] = nil
    end
  end
  return lines, out and out.content
end

local function load_preview(self)
  local row, picked = selected(self), picked_pane(self)
  if not row then
    self.cache.views, self.cache.top = nil, nil
    return
  end
  if self.cache.top_of ~= picked.block_id then
    self.cache.top, self.cache.top_of = nil, picked.block_id
  end
  local top, views = self.cache.top, {}
  for _, pane in ipairs(row.panes) do
    if self.cache.typing and pane.block_id == self.cache.typing.block_id and self.cache.views then
      views[pane.block_id] = self.cache.views[pane.block_id]
    elseif pane.block_id ~= self.id then
      local lines = read_pane(self, pane, pane == picked and top or nil)
      local now = picked_pane(self)
      if not now or now.block_id ~= picked.block_id or self.cache.top ~= top then return end
      if not lines then
        -- The history was cleared or trimmed.
        self.cache.top = nil
        return load_preview(self)
      end
      views[pane.block_id] = lines
      -- An editor's text starts at the top. An agent or a shell is most current at the bottom.
      if pane.terminal and not pane.agent then
        for _, m in ipairs((term(pane, "modes") or {}).modes or {}) do
          if m.set and m.name:find "^alt_screen" then lines.head = true end
        end
      end
    end
  end
  self.cache.views = views
end

-- Whether a full-screen program runs in the pane, and whether it takes the mouse.
local function screen_modes(row)
  local alt, mouse, sgr_format = false, false, false
  local modes = term(row, "modes")
  for _, m in ipairs(modes and modes.modes or {}) do
    if m.set and m.name:find "^alt_screen" then alt = true end
    if m.set and m.name:find "^mouse_event" then mouse = true end
    if m.set and m.name == "mouse_format_sgr" then sgr_format = true end
  end
  return alt, mouse and sgr_format
end

-- A full-screen agent keeps no history in Rex, so it gets the wheel or the page key itself.
local function scroll_agent(self, row, by, page)
  local _, mouse = screen_modes(row)
  if page or not mouse then
    -- Without the mouse only page keys work, so save wheel lines up to half a page.
    local half = math.max(1, math.floor(self.cache.height / 2))
    self.cache.lines = page and 0 or (self.cache.lines or 0) + by
    if not page and math.abs(self.cache.lines) < half then return end
    self.cache.lines = 0
    term(row, "input", { parts = { { key = by < 0 and "page_up" or "page_down" } } })
  else
    local size = term(row, "size") or { columns = 80, rows = 24 }
    local x, y = math.floor(size.columns / 2), math.floor(size.rows / 2)
    local event = ("\27[<%d;%d;%dM"):format(by < 0 and 64 or 65, x, y)
    term(row, "input", { parts = { { text = event:rep(math.min(math.abs(by), 50)) } } })
  end
  self:after(0.1, function()
    load_preview(self)
    self:redraw()
  end)
end

local function scroll(self, by, page)
  local row, height = picked_pane(self), self.cache.height
  if not row or not height then return end
  if screen_modes(row) then return scroll_agent(self, row, by, page) end
  local last = last_row(row)
  if not last then return end
  local bottom = math.max(0, last - height + 1)
  local top = math.max(0, (self.cache.top or bottom) + by)
  self.cache.last = last
  self.cache.top = top < bottom and top or nil
  load_preview(self)
  self:redraw()
end

local function scroll_half(self, by) scroll(self, by * math.max(1, math.floor((self.cache.height or 2) / 2)), true) end

-- A trackpad sends events faster than a pane can be read, so add them up while one read runs.
local function wheel(self, dy)
  self.cache.wheel = (self.cache.wheel or 0) + dy
  if self.cache.wheeling then return end
  self.cache.wheeling = true
  while self.cache.wheel ~= 0 do
    local by = self.cache.wheel
    self.cache.wheel = 0
    pcall(scroll, self, by)
  end
  self.cache.wheeling = false
end

local function follow(self)
  self.cache.top = nil
  load_preview(self)
  self:redraw()
end

local watch_tasks

local function refresh(self)
  if self.cache.busy then
    self.cache.again = true
    return
  end
  self.cache.busy = true
  local ok, rows, err = pcall(collect, self)
  self.cache.busy = false
  if not ok or not rows then
    self.cache.error = tostring(ok and err or rows)
  else
    self.cache.error, self.cache.rows = nil, rows
    if not selected(self) then self.state.block_id = rows[1] and rows[1].block_id end
    local waiting = 0
    for _, r in ipairs(rows) do
      if r.state == "blocked" then waiting = waiting + 1 end
    end
    self:set_title(ICON .. (waiting > 0 and (" Agents (" .. waiting .. " waiting)") or " Agents"))
    load_preview(self)
    watch_tasks(self)
  end
  self:redraw()
  if self.cache.again then
    self.cache.again = false
    return refresh(self)
  end
end

-- The first refresh runs before Rex places the board, so a new board does not know its session yet.
local function locate(self)
  if not self.cache.session_id then refresh(self) end
end

local function notice(self, text)
  self.cache.notice = text
  self:redraw()
  self:after(4, function()
    if self.cache.notice == text then
      self.cache.notice = nil
      self:redraw()
    end
  end)
end

local function move(self, by)
  local rows = self.cache.rows or {}
  if #rows == 0 then return end
  local _, i = selected(self)
  self.state.block_id = rows[math.max(1, math.min(#rows, (i or 1) + by))].block_id
  self.state.pane = nil
  load_preview(self)
  self:redraw()
end

local function pick_pane(self, block_id)
  local row = selected(self)
  self.state.pane = row and block_id ~= row.block_id and block_id or nil
  load_preview(self)
  self:redraw()
end

local function move_pane(self, by)
  local row, pane = selected(self), picked_pane(self)
  for i, p in ipairs(row and row.panes or {}) do
    if p == pane then return pick_pane(self, row.panes[(i - 1 + by) % #row.panes + 1].block_id) end
  end
end

-- Rex wraps errors in transport details; keep the part a person can act on.
local function reason(err)
  return (tostring(err):gsub("^.- failed: ", ""):gsub("^netapi: ", ""):gsub("%s*%(status=.*$", ""))
end

-- Typing mode: every key goes to the pane's own program, so its completion, history and menus work as they do there.

local TICK = 0.05

local function stop_typing(self)
  self.cache.typing = nil
  load_preview(self)
  self:redraw()
end

local function read_typed(self)
  local typing = self.cache.typing
  local lines, content = read_pane(self, typing, nil, typing.left)
  if self.cache.typing ~= typing or content == typing.content then return end
  typing.content = content
  local y, x = (content or ""):match "\27%[(%d+);(%d+)H[^H]*$"
  y, x = tonumber(y), tonumber(x)
  local shown = false
  for _, m in ipairs((term(typing, "modes") or {}).modes or {}) do
    shown = shown or (m.name == "cursor_visible" and m.set)
  end
  typing.cursor = nil
  if x and shown then
    local under = term(typing, "format", { area = { from = "cursor", to = "cursor" } })
    local char = under and under.content:gsub("[%s%c]", "") or ""
    typing.cursor = { x = x, y = y, char = char ~= "" and char or " " }
    -- Keep the cursor in view when the pane is wider than its place on the board.
    local width = self.cache.width or 80
    if x <= typing.left or x > typing.left + width then
      typing.left = x <= width and 0 or x - math.floor(width * 2 / 3)
      typing.content = nil
      return read_typed(self)
    end
  end
  for i = #lines + 1, y or 0 do
    lines[i], lines.blank[i] = {}, true
  end
  if self.cache.views then self.cache.views[typing.block_id] = lines end
  self:redraw()
end

local function start_typing(self)
  local pane = picked_pane(self)
  if not pane then return end
  if not pane.terminal then return notice(self, "only a terminal takes keys from here; enter goes to this pane") end
  local typing = { session_id = pane.session_id, block_id = pane.block_id, name = pane.name, left = 0 }
  self.cache.top, self.cache.typing = nil, typing
  local function tick()
    if self.cache.typing ~= typing then return end
    local now = picked_pane(self)
    if not now or now.block_id ~= typing.block_id then return stop_typing(self) end
    read_typed(self)
    self:after(TICK, tick)
  end
  tick()
end

local function type_part(self, part)
  local ok, err = term(self.cache.typing, "input", { parts = { part } })
  if not ok then
    stop_typing(self)
    notice(self, "not sent: " .. reason(err))
  end
end

local function type_key(self, ev)
  if ev.key == "ctrl+]" or ev.key == "ctrl+\\" then return stop_typing(self) end
  type_part(self, ev.text and ev.text ~= "" and { text = ev.text } or { key = ev.key })
end

-- The app that pressed the last key. Two laptops can show one board, so never guess between them.
local function app_client(self)
  local apps, listing, err = {}, rex.call("client.list", {})
  if not listing then return nil, reason(err) end
  for _, c in ipairs(listing.clients or {}) do
    if c.info and c.info.kind == "app" then
      if c.client_id == self.cache.client then return c.client_id end
      apps[#apps + 1] = c.client_id
    end
  end
  if #apps == 1 then return apps[1] end
  return nil, #apps == 0 and "no Rex app is connected" or "Rex did not say which app pressed the key"
end

-- Bring the app that shows this board to a window.
local function show(self, session_id, window_id)
  local client, err = app_client(self)
  if not client then return nil, err end
  return rex.call("client.perform", {
    client_id = client,
    action = "session.select",
    session_id = session_id,
    args = { session_id = session_id, window_id = window_id },
  })
end

local function jump(self)
  local row = picked_pane(self)
  if not row then return end
  -- Focus in a session is shared by every laptop that shows it, so change it only when needed.
  if not row.focused then
    local ok, err = rex.call("session.focus_block", { session_id = row.session_id, block_id = row.block_id })
    if not ok then return notice(self, "jump failed: " .. reason(err)) end
  end
  local ok, err = show(self, row.session_id, row.window_id)
  if not ok then notice(self, "app stayed here: " .. reason(err)) end
end

-- Enter in a permission dialog approves it, so text is never sent to a blocked agent.
local function refuses_text(row)
  local status, err = term(row, "program_status")
  if not status then return "cannot read its state: " .. reason(err) end
  local record = most_urgent(status.records)
  if not record then return "it reports no state" end
  if record.state == "blocked" then return "it is waiting on a dialog" end
end

local function send_prompt(row, text, replace)
  local why = refuses_text(row)
  if why then return nil, why end
  local parts = {}
  -- ctrl+u deletes one line of the draft, or one line break.
  for _ = 1, replace and 40 or 0 do
    parts[#parts + 1] = { key = "ctrl+u" }
  end
  parts[#parts + 1] = { paste = text }
  parts[#parts + 1] = { key = "enter" }
  return term(row, "input", { parts = parts })
end

-- In vim mode the first escape only leaves insert mode, so press again if the agent still runs a second later.
-- A second escape to a stopped Claude Code would open its rewind menu, so look at the screen too.
local function escape(self, row)
  local key = { parts = { { key = "escape" } } }
  local ok, err = term(row, "input", key)
  if not ok then return nil, err end
  local given = self.state.tasks and self.state.tasks[row.block_id]
  if given then given.interrupted = true end
  self:after(1, function()
    local record = most_urgent((term(row, "program_status") or {}).records)
    local screen = term(row, "format", { trim = true })
    if record and record.state == "working" and screen and screen.content:find("esc to interrupt", 1, true) then
      term(row, "input", key)
    end
  end)
  return ok
end

local function interrupt(self)
  local row = selected(self)
  if not row then return end
  if row.state ~= "working" then return notice(self, "only a working agent can be interrupted") end
  local ok, err = escape(self, row)
  notice(self, ok and "sent escape" or ("not sent: " .. reason(err)))
end

-- Command line: `open @path[:line]` and `argon <task>`, relative to the selected agent's directory.

local COMMANDS = {}
local open_routed
local MAX_MATCHES = 8
local EXIT_KEEP = { on_completion = false }
local LIST_SHARE = 0.1

local function workdir(self)
  local row = selected(self)
  return row and row.path or rex.fs.home_dir()
end

local function absolute(dir, path, home)
  if path:sub(1, 1) == "/" then return path end
  if path == "~" or path:sub(1, 2) == "~/" then return (home or rex.fs.home_dir()) .. path:sub(2) end
  return dir .. "/" .. path
end

local function shell(dir, command, exit, host)
  return {
    block = { flavor = TERM .. ".shell", host = host, options = { command = command, cwd = dir, exit = exit } },
  }
end

-- Create blocks where they can be seen: beside this board, or for a hosted board in a session on its own machine.
-- With quiet, nothing takes focus: an agent asked for the pane, and a person may be typing.
local function create(self, method, args, label, quiet)
  locate(self)
  local row = self.cache.hosted and (selected(self) or self.cache.spare)
  if self.cache.hosted then
    if not row then
      method, args = "session.create", { label = label, initial_windows = { { layout = args.layout } } }
    else
      args.session_id, args.window_id, args.anchor_id = row.session_id, row.window_id, row.block_id
      if not row.block_id and method == "session.new_split" then method = "session.new_window" end
    end
  else
    args.session_id, args.window_id, args.anchor_id = self.cache.session_id, self.cache.window_id, self.id
  end
  if method ~= "session.new_layer" then args.window_id = nil end
  if method ~= "session.new_split" then
    args.anchor_id = nil
    if method == "session.new_window" then
      args.direction, args.side = nil, nil
    end
  end
  if method ~= "session.create" then args.focus = not quiet end
  local made, err = rex.call(method, args)
  if not made or quiet or not self.cache.hosted then return made, err end
  local window = made.initial_windows and made.initial_windows[1] or made
  local shown
  shown, err = show(self, made.session_id or row.session_id, window.window_id or row.window_id)
  if not shown then notice(self, "opened in session " .. (row and row.session or label) .. ": " .. reason(err)) end
  return made
end

local function new_block(made)
  local from = made.initial_windows and made.initial_windows[1] or made
  return from.block_ids and from.block_ids[1]
end

local function split(self, layout, quiet)
  local made, err =
    create(self, "session.new_split", { direction = "horizontal", side = "after", layout = layout }, "agents", quiet)
  if not made then notice(self, "could not open a pane: " .. reason(err)) end
  return made, err
end

-- Opened files dock to the left of the board, or float over it.
local function place(self, line, layout)
  local method, args = "session.new_split", { direction = "horizontal", side = "before", layout = layout }
  if line.float then
    method, args = "session.new_layer", { bounds = { 0.08, 0.07, 0.84, 0.86 }, layout = layout }
  end
  local made, err = create(self, method, args, "agents", line.quiet)
  if not made then notice(self, "could not open a pane: " .. reason(err)) end
  return made, err
end

-- Entries of a directory on the line's machine, or nil if path is not a directory.
local function entries(line, path)
  if not line.host then return rex.fs.list(path) end
  local out = term(line.row, "list_dir", { path = path, files = true })
  if not out or out.status ~= "ok" then return nil end
  local found = {}
  for i, e in ipairs(out.entries or {}) do
    found[i] = { name = e.name, kind = e.file and "file" or "directory" }
  end
  return found
end

function COMMANDS.open(self, line, rest)
  local path = rest:gsub("^@", "")
  if path == "" then return notice(self, "usage: open @path") end
  local file, number = absolute(line.dir, path, line.home), nil
  if entries(line, file) then
    local dir = file:gsub("/%.$", ""):gsub("(.)/+$", "%1")
    return place(
      self,
      line,
      { block = { flavor = "com.superlogical.fs.browser", host = line.host, options = { working_dir = dir } } }
    )
  end
  if line.host or not rex.fs.exists(file) then
    local bare, digits = file:match "^(.-):(%d+)$"
    if bare then
      file, number = bare, digits
    end
  end
  local command = { "/bin/sh", "-c", 'exec ${VISUAL:-${EDITOR:-vi}} "$@"', "sh" }
  if number then command[#command + 1] = "+" .. number end
  command[#command + 1] = file
  return place(self, line, shell(line.dir, command, nil, line.host))
end

function COMMANDS.argon(self, line, rest)
  if rest == "" then return notice(self, "usage: argon <task>, with @path for files") end
  split(
    self,
    shell(line.dir, { "argon", "--workspace", line.dir, "--browser", "none", "--", rest }, EXIT_KEEP, line.host)
  )
end

-- The @path being typed at the end of the line, and the text before it.
local function mention(line)
  local text = line.field.text
  local head, query = text:match(line.task and "^(open%s+@)(.*)$" or "^(%s*open%s+@?)(.*)$")
  if head then return head, query end
  head, query = text:match "^(.*%s@)(%S*)$"
  return head, query
end

local function rank(path, query)
  local bare, q = path:lower():gsub("/$", ""), query:lower():gsub("/$", "")
  local name = basename(bare) or bare
  if name == q or bare == q then
    return 0
  elseif name:sub(1, #q) == q then
    return 1
  elseif name:find(q, 1, true) then
    return 2
  end
  return 3
end

local function list_dir(line, query)
  local parent, name = query:match "^(.*/)([^/]*)$"
  if not parent then
    parent, name = "", query
  end
  local found = {}
  for _, e in ipairs(entries(line, absolute(line.dir, parent, line.home)) or {}) do
    if e.name:sub(1, #name):lower() == name:lower() then
      found[#found + 1] = parent .. e.name .. (e.kind == "directory" and "/" or "")
    end
  end
  return found
end

-- Walk the tree once per command line and search that list on each key: the walk is the slow part.
-- It runs in the background, because Rex holds this block's keys while a call waits.
-- Short paths go first, so the match limit drops the deep ones.
local WALK = [[
mkdir -p "${1%/*}" || exit 1
set -m # its own process group, or Rex ends the walk with this call
(
  if command -v fd >/dev/null; then
    fd --type f --type d --hidden --exclude .git --strip-cwd-prefix
  else
    rg --no-config --files --hidden --glob '!.git'
  fi | awk '{ print length "\t" $0 }' | LC_ALL=C sort -n | cut -f2- >"$1.part"
  mv "$1.part" "$1"
) >/dev/null 2>&1 </dev/null &
echo $!
]]

local STOP = [[
[ -z "$2" ] || kill -- "-$2" 2>/dev/null
rm -f "$1" "$1.part"
]]

-- The query is a regex. While it is still an invalid one, match it as plain text.
local FIND = [[
rg --no-config --ignore-case --max-count 2000 -e "$2" "$1" 2>/dev/null
[ $? -lt 2 ] || rg --no-config --ignore-case --max-count 2000 --fixed-strings -e "$2" "$1"
[ $? -lt 2 ]
]]

local function sh(self, script, args, dir)
  self.cache.env = self.cache.env or { PATH = rex.exec.login_path() }
  local out = rex.exec(
    { "/bin/bash", "-c", script, "sh", table.unpack(args) },
    { cwd = dir, env = self.cache.env, timeout = 10 }
  )
  return out and out.ok and out.stdout or nil
end

local function index_file(self) return rex.fs.home_dir() .. "/.cache/rex-agents/" .. self.id:gsub("%W", "-") end

local function stop_walk(self)
  if not self.cache.walk then return end
  local index, pid = self.cache.walk.index, self.cache.walk.pid
  self.cache.walk = nil
  sh(self, STOP, { index, pid or "" })
end

-- Home and / are too large to walk, so paths there complete one level at a time.
local function start_walk(self, line)
  if line.host or line.dir == rex.fs.home_dir() or line.dir == "/" then return end
  self.cache.walks = (self.cache.walks or 0) + 1
  local index = index_file(self) .. "-" .. self.cache.walks
  local pid = sh(self, WALK, { index }, line.dir)
  self.cache.walk = { index = index, pid = pid and pid:match "%d+" }
  line.index = index
  -- Complete again when the list is ready, and not before: that would move the selection.
  local function wait()
    if self.cache.line ~= line then return end
    if rex.fs.exists(index) then return line.again() end
    self:after(0.3, wait)
  end
  self:after(0.3, wait)
end

local function find_files(self, line, query)
  if line.host or query:match "^[/~]" then return list_dir(line, query) end
  if not line.index and not line.walked then
    line.walked = true
    start_walk(self, line)
  end
  if not line.index then return list_dir(line, query) end
  if not rex.fs.exists(line.index) then return list_dir(line, query) end
  local out = sh(self, FIND, { line.index, query }, line.dir)
  if not out then return nil end
  local found = {}
  for path in out:gmatch "[^\n]+" do
    found[#found + 1] = path
  end
  return found
end

-- What the command line offers before the first space.
local USAGE = {
  { "open", "a file or a directory" },
  { "argon", "start Argon with a task" },
  { "cl", "start Claude Code with a prompt" },
  { "chat", "start Codex with a prompt" },
}

local function complete(self)
  local line = self.cache.line
  local head, query = mention(line)
  line.serial = line.serial + 1
  local serial = line.serial
  local typed = not line.task and line.field.text:match "^%s*(%S*)$"
  line.names = nil
  if typed then
    line.names, line.matches, line.at = {}, {}, 1
    for _, u in ipairs(USAGE) do
      if u[1]:sub(1, #typed) == typed then
        line.names[#line.names + 1] = u[1]
        line.matches[#line.matches + 1] = ("%-6s %s"):format(u[1], u[2])
      end
    end
    return self:redraw()
  end
  if not head then
    line.matches, line.at = {}, 1
    return self:redraw()
  end
  self:after(0.08, function()
    if self.cache.line ~= line or line.serial ~= serial then return end
    local ok, found = pcall(find_files, self, line, query)
    if self.cache.line ~= line or line.serial ~= serial then return end
    line.problem = (not ok or not found) and "file search failed" or nil
    found = ok and found or {}
    table.sort(found, function(a, b)
      local x, y = rank(a, query), rank(b, query)
      if x ~= y then return x < y end
      if #a ~= #b then return #a < #b end
      return a < b
    end)
    line.matches, line.at = {}, 1
    for i = 1, math.min(#found, MAX_MATCHES) do
      line.matches[i] = found[i]
    end
    self:redraw()
  end)
end

local function open_line(self, text, task)
  stop_walk(self)
  local row = selected(self)
  self.cache.line = {
    field = rex.tui.field { text = text },
    task = task,
    dir = workdir(self),
    host = row and row.host,
    home = row and row.home,
    row = row,
    matches = {},
    at = 1,
    serial = 0,
  }
  self.cache.line.again = function() complete(self) end
  complete(self)
end

local function accept(line)
  if line.names then
    local name = line.names[line.at]
    if name then line.field.text = name .. " " end
    return name
  end
  local head = mention(line)
  local match = line.matches[line.at]
  if head and match then line.field.text = head .. match end
  return match
end

-- A model takes a few seconds, so the router runs in the background and leaves its answer in a file.
local ROUTE = [[
mkdir -p "${1%/*}" || exit 1
set -m
(
  printf %s "$2" | "$HOME/.config/nvim/rex/route" ${3:+"$3"} >"$1.part" 2>"$1.err" || { printf 'error '; tail -n 1 "$1.err"; } >"$1.part"
  mv "$1.part" "$1"
) >/dev/null 2>&1 </dev/null &
]]

local function ask_router(self, input, mode)
  self.cache.walks = (self.cache.walks or 0) + 1
  local answer = ("%s-route-%d-%d"):format(index_file(self), os.time(), self.cache.walks)
  return sh(self, ROUTE, { answer, input, mode or "" }) and answer
end

local function router_answer(self, answer)
  local out = sh(self, 'cat "$1"; rm -f "$1" "$1.err"', { answer }) or ""
  local ok, value = pcall(rex.json.decode, out)
  if ok and type(value) == "table" then return value end
  return nil, out:match "^error (.-)%s*$" or "the router gave no answer"
end

local function route(self, task)
  local routing = { left = 650 } -- three models, 40 s each
  self.cache.routing = routing
  local answer = ask_router(self, task)
  if not answer then
    self.cache.routing = nil
    return notice(self, "could not run the router")
  end
  self:redraw()
  local function wait()
    if self.cache.routing ~= routing then return end
    routing.left = routing.left - 1
    -- A person who went on to do something else keeps the keys until they are done.
    local busy = self.cache.line or self.cache.spawn or self.cache.typing
    if busy or (not rex.fs.exists(answer) and routing.left > 0) then return self:after(0.2, wait) end
    self.cache.routing = nil
    open_routed(self, task, router_answer(self, answer))
  end
  self:after(0.2, wait)
end

-- The last rows of a pane as plain text, history included.
local function tail(row, count)
  local last, size = last_row(row), term(row, "size")
  local area = last
    and {
      from = { tag = "screen", x = 0, y = math.max(0, last - count) },
      to = { tag = "screen", x = (size and size.columns or 80) - 1, y = last },
    }
  local out = term(row, "format", { trim = true, area = area })
  return ((out and out.content or ""):gsub("\r", ""):sub(-12000):gsub("^[\128-\191]+", ""))
end

local function start_judge(self, row, given)
  local run = {
    id = row.block_id,
    task = given.task,
    checks = rex.json.array(given.checks),
    agent = given.agent,
    args = given.args,
    dir = given.dir,
    host = given.host,
    before = given.before,
    interrupted = given.interrupted,
    exit_code = row.exit_code,
    text = tail(row, 250),
  }
  return { answer = ask_router(self, rex.json.encode(run), "judge"), since = row.since, left = 65 }
end

-- Judge each task that was given out here when its agent stops. A verdict is advice: nothing is sent to the agent.
function watch_tasks(self)
  local tasks, judging = self.state.tasks, self.cache.judging or {}
  if not tasks then return end
  self.cache.judging = judging
  local rows = {}
  for _, row in ipairs(self.cache.rows) do
    rows[row.block_id] = row
  end
  for id, given in pairs(tasks) do
    local row, run = rows[id], judging[id]
    if not self.cache.open[id] then
      tasks[id], judging[id] = nil, nil
    elseif row and row.state == "working" then
      if (given.calm or 0) > 0 then given.interrupted = nil end
      -- A verdict on the run before this one says nothing now.
      given.worked, given.verdict, given.calm, judging[id] = true, nil, 0, nil
    elseif run then
      run.left = run.left - 1
      if not run.answer or run.left <= 0 or rex.fs.exists(run.answer) then
        local verdict, err = nil, "the router did not answer"
        if run.answer and run.left > 0 then
          verdict, err = router_answer(self, run.answer)
        end
        given.verdict = verdict or { action = "not judged", why = err }
        given.judged, given.worked, given.interrupted, judging[id] = run.since or "ended", false, nil, nil
      end
    elseif row and (row.state == "done" or row.state == "idle") then
      local ended = row.exit_code and not given.verdict
      local stopped = not row.exit_code and (given.worked or row.state == "done") and given.judged ~= row.since
      -- An agent can look calm for a moment between two steps.
      given.calm = (ended or stopped) and (given.calm or 0) + 1 or 0
      if given.calm >= 2 then
        given.calm, judging[id] = 0, start_judge(self, row, given)
      end
    end
  end
  self.state.tasks = tasks
end

local function run_line(self)
  local line = self.cache.line
  if line.task then
    self.cache.line = nil
    self:redraw()
    return line.field.text:match "%S" and route(self, line.field.text)
  end
  local name, rest = line.field.text:match "^%s*(%S+)%s*(.-)%s*$"
  if name and not COMMANDS[name] then
    return notice(self, "unknown command: " .. name .. " (use open, argon, cl or chat)")
  end
  self.cache.line = nil
  self:redraw()
  if name then COMMANDS[name](self, line, rest) end
end

local function opens_file(line) return not line.task and line.field.text:match "^%s*open%s" ~= nil end

local function line_key(self, ev)
  local line = self.cache.line
  local _, query = mention(line)
  if ev.key == "esc" or ev.key == "ctrl+c" then
    self.cache.line = nil
  elseif ev.key == "up" or ev.key == "ctrl+p" then
    line.at = math.max(1, line.at - 1)
  elseif ev.key == "down" or ev.key == "ctrl+n" then
    line.at = math.min(math.max(1, #line.matches), line.at + 1)
  elseif ev.key == "tab" then
    if accept(line) then complete(self) end
  elseif ev.key == "enter" or (ev.key == "ctrl+f" and opens_file(line)) then
    -- Enter on a command name completes it, and the line then asks for the rest.
    if line.names and #line.names > 0 then
      accept(line)
      return complete(self)
    end
    line.float = ev.key == "ctrl+f"
    -- A path typed in full wins over the highlighted match.
    local typed = query and query ~= "" and not line.host and rex.fs.exists(absolute(line.dir, query))
    for _, match in ipairs(line.host and line.matches or {}) do
      typed = typed or match == query or match == query .. "/"
    end
    if query and not line.task and not typed and not query:match ":%d+$" then accept(line) end
    run_line(self)
  elseif line.field:key(ev) then
    complete(self)
  end
  self:redraw()
end

-- Spawn menu: start an agent here or on one of the server's hosts.

-- cl and chat are zsh functions, so they need an interactive zsh.
-- $1 is the directory, $2 the first prompt and $3 the arguments as typed. (z) splits the arguments the way a
-- command line would, and runs nothing in them.
local PREPARE = [=[
cd -- "${1/#\~/$HOME}" || cd
a=()
[[ -n $3 ]] && a=("${(@Q)${(@z)3}}")
a=("${(@)a/#\~\//$HOME/}")
]=]
-- cl and chat take [model] -- [flags], so flags typed alone get the -- they need.
local MODEL_FIRST = [=[
[[ $a[1] == -?* && $a[1] != -- ]] && a=(-- "${a[@]}")
[[ -n $2 ]] && { (( $a[(Ie)--] )) || a+=(--); a+=("$2"); }
]=]

local SPAWN = {
  {
    label = "cl",
    key = "c",
    run = MODEL_FIRST .. 'cl "${a[@]}"',
    hint = "a model, flags, or model -- flags. Empty means opus",
  },
  {
    label = "chat",
    key = "x",
    run = MODEL_FIRST .. 'chat "${a[@]}"',
    hint = "a model, flags, or model -- flags. Empty means the default model",
  },
  {
    label = "argon",
    key = "a",
    run = [=[
if [[ -n $2 ]]; then argon --workspace "$PWD" --browser none "${a[@]}" -- "$2"
else argon --tui --workspace "$PWD" "${a[@]}"; fi]=],
    hint = "flags for argon",
  },
}

local function machines(self)
  local here = "this machine"
  if self.cache.hosted then
    local out = rex.exec({ "hostname" }, { timeout = 2 })
    here = out and out.ok and out.stdout:match "^[^.%s]+" or here
  end
  local hosts = { { label = here } }
  local listed, err = rex.call("hosts.list", {})
  for _, h in ipairs(listed and listed.hosts or {}) do
    hosts[#hosts + 1] = { label = h.label or h.id, id = h.id }
  end
  return hosts, not listed and err or nil
end

local function spawn_choices(self, row)
  local hosts, err = machines(self)
  local menu = {
    at = 1,
    host = 1,
    hosts = hosts,
    dir = row and row.path or rex.fs.home_dir(),
    from = row and row.host,
    step = 1,
    args = rex.tui.field { text = "" },
    home = row and row.home or rex.fs.home_dir(),
  }
  for i, h in ipairs(hosts) do
    if h.id and h.id == menu.from then menu.host = i end
  end
  return menu, err
end

local function spawn_menu(self)
  local err
  self.cache.spawn, err = spawn_choices(self, selected(self))
  if err then notice(self, "could not list hosts: " .. reason(err)) end
  self:redraw()
end

-- The directory under home when it moves to another host, where home has a different path.
local function spawn_dir(menu)
  if menu.hosts[menu.host].id == menu.from then return menu.dir end
  local inside = (menu.dir .. "/"):sub(1, #menu.home + 1) == menu.home .. "/"
  return inside and "~" .. menu.dir:sub(#menu.home + 1) or "~"
end

-- A session of its own, named after the agent and the directory. Unless quiet, the app switches to it.
local function new_session(self, label, layout, quiet)
  local taken, name, n = {}, label, 1
  for _, session in ipairs((rex.call("session.list", {}) or {}).sessions or {}) do
    taken[session.label or ""] = true
  end
  while taken[label] do
    n = n + 1
    label = name .. " " .. n
  end
  local made, err = rex.call("session.create", { label = label, initial_windows = { { layout = layout } } })
  if not made then
    notice(self, "could not make a session: " .. reason(err))
    return nil, err
  end
  if not quiet then
    local shown, why = show(self, made.session_id, made.initial_windows[1].window_id)
    if not shown then notice(self, "started in session " .. label .. ": " .. reason(why)) end
  end
  return made
end

-- where is "tab", "split" or "session".
local function launch(self, agent, host, dir, where, quiet, task, args)
  local command = { "zsh", "-ic", PREPARE .. agent.run, "zsh", dir, task or "", args or "" }
  local layout = shell(nil, command, EXIT_KEEP, host.id)
  if where == "split" then return split(self, layout, quiet) end
  if where == "session" then
    return new_session(self, agent.label .. " " .. (dir:match "([^/]+)/*$" or "/"), layout, quiet)
  end
  local label = host.id and (agent.label .. " @ " .. host.label) or agent.label
  local made, err = create(self, "session.new_window", { window_label = label, layout = layout }, agent.label, quiet)
  if not made then notice(self, "could not start " .. agent.label .. " on " .. host.label .. ": " .. reason(err)) end
  return made, err
end

for i, name in ipairs { "cl", "chat" } do
  COMMANDS[name] = function(self, line, rest)
    local host = { id = line.host, label = line.host and "the selected agent's machine" }
    launch(self, SPAWN[i], host, line.dir, "split", false, rest ~= "" and rest or nil)
  end
end

-- What path completion needs to know about the menu's machine. Another machine lists files through an agent on it.
local function spawn_place(self, menu)
  local host = menu.hosts[menu.host].id
  local base = { host = host, dir = menu.dir, home = menu.home }
  if host ~= menu.from then
    base.home = not host and rex.fs.home_dir() or nil
    base.dir = "~"
  end
  for _, row in ipairs(self.cache.rows or {}) do
    if row.host == host then
      base.row, base.home = row, row.home or base.home
    end
  end
  return base
end

local function spawn_complete(self)
  local menu = self.cache.spawn
  menu.matches, menu.pick = {}, 0
  if menu.place.host and not (menu.place.row and menu.place.home) then return end
  local typed = menu.path.text == "~" and "~/" or menu.path.text
  local hidden, found = typed:match "/%.[^/]*$" or typed:match "^%.", list_dir(menu.place, typed)
  table.sort(found)
  for _, path in ipairs(found) do
    if path:sub(-1) == "/" and (hidden or not path:match "%f[^/%z]%.[^/]*/$") and #menu.matches < MAX_MATCHES then
      menu.matches[#menu.matches + 1] = path
    end
  end
end

local function spawn_step(self, step)
  local menu = self.cache.spawn
  menu.step = step
  -- Arguments chosen for one agent mean nothing to another.
  if menu.routed and menu.for_agent ~= menu.at then
    menu.args = rex.tui.field { text = SPAWN[menu.at].label == menu.routed.agent and menu.routed.args or "" }
    menu.for_agent = menu.at
  end
  if step ~= 3 then return end
  menu.place = spawn_place(self, menu)
  if not menu.path or menu.path_host ~= menu.host then
    local dir, home = spawn_dir(menu), menu.place.home
    if home and (dir .. "/"):sub(1, #home + 1) == home .. "/" then dir = "~" .. dir:sub(#home + 1) end
    menu.path, menu.path_host = rex.tui.field { text = dir }, menu.host
  end
  spawn_complete(self)
end

local function spawn(self, where)
  local menu = self.cache.spawn
  local base, dir = menu.place, menu.path.text:match "^%s*(.-)%s*$"
  if dir == "" then dir = "~" end
  if not dir:match "^[~/]" then dir = base.dir .. "/" .. dir end
  local known = not base.host or (base.row and base.home)
  if known and not entries(base, absolute(base.dir, dir, base.home)) then
    return notice(self, "no such directory: " .. dir)
  end
  self.cache.spawn = nil
  self:redraw()
  local agent, args, host, before = SPAWN[menu.at], menu.args.text, menu.hosts[menu.host], nil
  local routed = menu.routed
  if menu.task then
    local choice = {
      task = menu.task,
      dir = dir,
      host = host.id,
      agent = agent.label,
      args = args,
      suggested = routed and routed.name,
      changed = routed and (routed.agent ~= agent.label or routed.args ~= args) or false,
    }
    -- Before the agent starts, because this also reads what git shows now.
    local out = sh(self, 'printf %s "$1" | "$HOME/.config/nvim/rex/route" start', { rex.json.encode(choice) })
    local ok, state = pcall(rex.json.decode, out or "")
    before = ok and type(state) == "table" and state or nil
  end
  local made = launch(self, agent, host, dir, where, false, menu.task, args)
  local id = made and new_block(made)
  if not menu.task or not id then return end
  local tasks = self.state.tasks or {}
  tasks[id] = {
    task = menu.task,
    checks = routed and routed.checks or {},
    agent = agent.label,
    args = args,
    dir = dir,
    host = host.id,
    before = before,
  }
  self.state.tasks = tasks
end

local function pick_agent(self, key)
  local menu = self.cache.spawn
  if key == "esc" or key == "q" or key == "n" then
    self.cache.spawn = nil
  elseif key == "j" or key == "down" then
    menu.at = menu.at % #SPAWN + 1
  elseif key == "k" or key == "up" then
    menu.at = (menu.at - 2) % #SPAWN + 1
  elseif key == "tab" or key == "l" or key == "right" then
    menu.host = menu.host % #menu.hosts + 1
  elseif key == "shift+tab" or key == "h" or key == "left" then
    menu.host = (menu.host - 2) % #menu.hosts + 1
  elseif key == "enter" then
    spawn_step(self, 2)
  else
    for i, agent in ipairs(SPAWN) do
      if key == agent.key then
        menu.at = i
        spawn_step(self, 2)
      end
    end
  end
end

local function pick_dir(self, ev)
  local menu, key = self.cache.spawn, ev.key
  local where = ({ enter = "tab", ["ctrl+s"] = "split", ["ctrl+o"] = "session" })[key]
  if where then
    -- A match chosen with the arrows wins over the typed path.
    if menu.pick > 0 then menu.path.text = menu.matches[menu.pick] end
    return spawn(self, where)
  elseif key == "down" or key == "ctrl+n" then
    menu.pick = math.min(#menu.matches, menu.pick + 1)
  elseif key == "up" or key == "ctrl+p" then
    menu.pick = math.max(0, menu.pick - 1)
  elseif key == "tab" then
    local match = menu.matches[math.max(1, menu.pick)]
    if match then
      menu.path.text = match
      spawn_complete(self)
    end
  elseif menu.path:key(ev) then
    spawn_complete(self)
  end
end

local function spawn_key(self, ev)
  local menu = self.cache.spawn
  if ev.key == "ctrl+c" then
    self.cache.spawn = nil
  elseif menu.step == 1 then
    pick_agent(self, ev.key)
  elseif ev.key == "esc" then
    spawn_step(self, menu.step - 1)
  elseif menu.step == 3 then
    pick_dir(self, ev)
  elseif ev.key == "enter" or ev.key == "tab" then
    spawn_step(self, 3)
  else
    menu.args:key(ev)
  end
  self:redraw()
end

local function draw_mark(frame, x, y)
  frame:print(x, y, PANE "██ ", LIT "██")
  frame:print(x, y + 1, PANE "▀▀ ", LIT "▀▀")
  frame:print(x, y + 2, PANE "██ ██")
  frame:print(x, y + 3, PANE "▀▀ ▀▀")
end

local function spawn_height(menu)
  local task = menu.task and 1 or 0
  if menu.step == 1 then return #SPAWN + 1 + task end
  return 3
    + 2 * task
    + #(menu.routed and menu.routed.checks or {})
    + math.max(1, menu.step == 3 and #menu.matches or 0)
end

local function draw_spawn(menu, frame)
  local x = 1
  if frame.width >= 40 and frame.height >= 4 then
    draw_mark(frame, 2, 1)
    x = 9
  end
  local _, body = frame:cut_left(x - 1)
  local head
  if menu.task then
    head, body = body:cut_top(1)
    head:print(1, 1, TAB " task      ", " " .. menu.task)
  end
  if menu.step == 1 then
    local hosts = {}
    for i, h in ipairs(menu.hosts) do
      hosts[#hosts + 1] = (i == menu.host and ACTIVE or TAB)(" " .. h.label .. " ")
    end
    for i, agent in ipairs(SPAWN) do
      local text = " " .. agent.key .. "  " .. agent.label .. string.rep(" ", 10 - #agent.label)
      body:print(1, i, (i == menu.at and SELECTED or BAR)(text))
    end
    body:print(1, #SPAWN + 1, table.unpack(hosts))
    return
  end
  local agent, row = SPAWN[menu.at], nil
  row, body = body:cut_top(1)
  row:print(1, 1, TAB " agent     ", " " .. agent.label, DIM(" on " .. menu.hosts[menu.host].label))
  if menu.task and body.height > 0 then
    row, body = body:cut_top(1)
    local routed = menu.routed
    local same = routed and routed.agent == agent.label and routed.args == menu.args.text
    row:print(1, 1, TAB " why       ", " " .. (same and routed.reason or "your choice"))
    for i, check in ipairs(routed and routed.checks or {}) do
      if body.height > 0 then
        row, body = body:cut_top(1)
        row:print(1, 1, TAB(i == 1 and " done when " or "           "), " " .. check)
      end
    end
  end
  for step, field in ipairs { false, menu.args, menu.path or false } do
    if step > 1 and body.height > 0 then
      row, body = body:cut_top(1)
      row:print(1, 1, (step == menu.step and ACTIVE or TAB)(step == 2 and " arguments " or " directory "))
      local _, input = row:cut_left(12)
      if step == menu.step then
        input:field(field)
      elseif field then
        input:print(1, 1, field.text ~= "" and field.text or DIM "none")
      end
    end
  end
  if body.height < 1 then return end
  local _, below = body:cut_left(12)
  if menu.step == 2 then
    below:print(1, 1, DIM(agent.hint))
  elseif #menu.matches > 0 then
    below:list { items = menu.matches, selected = menu.pick > 0 and menu.pick or nil, selected_style = SELECTED }
  elseif menu.place.host and not (menu.place.row and menu.place.home) then
    below:print(1, 1, DIM "no completion: no agent runs on that machine yet")
  end
end

-- The numbers of the lines to show. A screen that is too tall for its place loses blank rows first, from the longest gaps.
local function fit(lines, height, keep)
  local shown
  for gap = height, 0, -1 do
    local run = 0
    shown = {}
    for y = 1, #lines do
      run = lines.blank[y] and y ~= keep and run + 1 or 0
      if run <= gap then shown[#shown + 1] = y end
    end
    if #shown <= height then break end
  end
  return shown
end

local function draw_pane(self, frame, pane)
  local lines = self.cache.views and self.cache.views[pane.block_id] or {}
  local picked = pane == picked_pane(self)
  if picked then
    self.cache.height, self.cache.width = frame.height, frame.width
  end
  local cursor = picked and self.cache.typing and self.cache.typing.cursor
  local from_top = picked and self.cache.top or lines.head
  local shown = fit(lines, from_top and #lines or frame.height, cursor and cursor.y)
  local first = from_top and 0 or math.max(0, #shown - frame.height)
  local cursor_row
  for y, line in ipairs(shown) do
    if cursor and line == cursor.y then cursor_row = y end
  end
  if cursor then
    cursor_row = cursor_row or #shown + cursor.y - #lines
    first = math.max(cursor_row - frame.height, math.min(first, cursor_row - 1))
  end
  for y = 1, math.min(frame.height, #shown) do
    frame:print(1, y, table.unpack(lines[shown[first + y]] or {}))
  end
  if cursor then frame:print(cursor.x - self.cache.typing.left, cursor_row - first, CURSOR(cursor.char)) end
  if picked and self.cache.top then
    frame:print_right(1, ACTIVE((" row %d of %d, G for live "):format(self.cache.top + 1, self.cache.last + 1)))
  end
end

-- The agent's tab as it is laid out, each pane under a bar with its name. A tab with one pane needs no bar.
local function draw_tab(self, body, above)
  local row, picked = selected(self), picked_pane(self)
  self.cache.boxes = {}
  if #row.panes == 1 then return draw_pane(self, body, picked) end
  local width, height = body.width, body.height
  for _, pane in ipairs(row.panes) do
    local r = pane.rect
    local x1, y1 = math.floor(r[1] * width + 0.5), math.floor(r[2] * height + 0.5)
    local x2, y2 = math.floor((r[1] + r[3]) * width + 0.5), math.floor((r[2] + r[4]) * height + 0.5)
    if x2 - x1 >= 2 and y2 - y1 >= 1 then
      local _, cell = body:cut_top(y1)
      cell = cell:cut_top(y2 - y1)
      _, cell = cell:cut_left(x1)
      cell = cell:cut_left(x2 - x1)
      if pane.float then
        for y = 1, cell.height do
          cell:print(1, y, string.rep(" ", cell.width))
        end
      end
      local bar, side
      bar, cell = cell:cut_top(1)
      local name = pane.block_id == self.id and "this board" or pane.name
      bar:print(1, 1, (pane == picked and ACTIVE or TAB)(" " .. name .. " "), BAR(string.rep(" ", bar.width)))
      if x2 < width then
        cell, side = cell:cut_left(cell.width - 1)
        for y = 1, side.height do
          side:print(1, y, DIM "│")
        end
      end
      if cell.height > 0 then draw_pane(self, cell, pane) end
      table.insert(self.cache.boxes, 1, { pane.block_id, x1 + 1, y1 + above + 1, x2, y2 + above })
    end
  end
end

local function click(self, ev)
  if self.cache.typing then stop_typing(self) end
  for _, box in ipairs(self.cache.boxes or {}) do
    if ev.x >= box[2] and ev.x <= box[4] and ev.y >= box[3] and ev.y <= box[5] then return pick_pane(self, box[1]) end
  end
end

local function age(since)
  local t = since and rex.time.parse(since)
  if not t then return "" end
  local s = math.max(0, math.floor(rex.time.now() - t))
  if s < 60 then
    return s .. "s"
  elseif s < 3600 then
    return math.floor(s / 60) .. "m"
  end
  return math.floor(s / 3600) .. "h"
end

local function verdict_text(self, row)
  if self.cache.judging and self.cache.judging[row.block_id] then return "judging…" end
  local verdict = row.task and row.task.verdict
  return verdict and verdict.action .. ": " .. verdict.why
end

local function alone(self)
  local view = rex.call("session.view", { session_id = self.cache.session_id })
  for _, w in ipairs(view and view.windows or {}) do
    if w.window_id == self.cache.window_id then
      for _, b in ipairs(w.layers[1].blocks or {}) do
        if b.block_id ~= self.id then return false end
      end
      return true
    end
  end
  return false
end

-- Rex closes a tab with its last pane, so a board that has the tab to itself leaves a shell there.
local function quit(self)
  locate(self)
  if self.cache.hosted then
    -- The tab is on another server, which this one cannot see.
    if os.time() - (self.cache.quit_at or 0) > 3 then
      self.cache.quit_at = os.time()
      return notice(self, "q again to close; if the board is alone in its tab, the tab closes too")
    end
  elseif alone(self) then
    local layout = { block = { flavor = TERM .. ".shell" } }
    local made, err = create(self, "session.new_split", { direction = "horizontal", side = "after", layout = layout })
    if not made then return notice(self, "not closed, no shell to leave in the tab: " .. reason(err)) end
  end
  self:close()
end

COMMANDS.q = quit

local SHORTCUTS = {
  j = function(self) move(self, 1) end,
  k = function(self) move(self, -1) end,
  l = function(self) move_pane(self, 1) end,
  h = function(self) move_pane(self, -1) end,
  enter = jump,
  s = function(self) open_line(self, "", true) end,
  x = interrupt,
  r = refresh,
  n = spawn_menu,
  o = function(self) open_line(self, "open @") end,
  i = start_typing,
  [":"] = function(self) open_line(self, "") end,
  q = quit,
  ["ctrl+u"] = function(self) scroll_half(self, -1) end,
  ["ctrl+d"] = function(self) scroll_half(self, 1) end,
  pageup = function(self) scroll_half(self, -2) end,
  pagedown = function(self) scroll_half(self, 2) end,
  G = follow,
}
SHORTCUTS["shift+g"], SHORTCUTS["end"] = follow, follow
SHORTCUTS.right, SHORTCUTS.tab = SHORTCUTS.l, SHORTCUTS.l
SHORTCUTS.left, SHORTCUTS["shift+tab"] = SHORTCUTS.h, SHORTCUTS.h
SHORTCUTS.down, SHORTCUTS.up = SHORTCUTS.j, SHORTCUTS.k

function open_routed(self, task, choice, err)
  local menu = spawn_choices(self, selected(self))
  menu.task = task
  self.cache.spawn = menu
  for i, agent in ipairs(SPAWN) do
    if choice and agent.label == choice.agent then
      menu.at, menu.routed = i, choice
    end
  end
  if menu.routed then
    spawn_step(self, 3)
  else
    notice(self, "no choice made, pick one: " .. (err or "the router gave no answer"))
  end
  self:redraw()
end

local function press(self, ev)
  if self.cache.typing then return type_key(self, ev) end
  if self.cache.line then return line_key(self, ev) end
  if self.cache.spawn then return spawn_key(self, ev) end
  local run = SHORTCUTS[ev.key] or SHORTCUTS[ev.text]
  if run then run(self) end
end

-- Only a method learns which client pressed its key, so the keys that can move an app are methods.
local function paste(self, ev)
  if self.cache.typing then return type_part(self, { paste = ev.text or "" }) end
  local menu, line = self.cache.spawn, self.cache.line
  if not line and not (menu and menu.step > 1) then return end
  for char in (ev.text or ""):gsub("%s*[\r\n]+%s*", " "):gmatch "[^\128-\191][\128-\191]*" do
    press(self, { key = char, text = char })
  end
end

local function pressed(title, description, ev)
  return {
    title = title,
    description = description,
    keys = { ev.key },
    run = function(self, _, caller)
      self.cache.client = caller and caller.client_id
      press(self, ev)
    end,
  }
end

-- What agents can call. Each method checks its arguments, and raises an error instead of showing a notice.

local function object(properties, required)
  return { type = "object", properties = properties, required = required, additionalProperties = false }
end

local AGENT = {
  type = "string",
  description = "The agent's block_id from list, or the last characters of it. Leave it out for the selected agent.",
}
local FOCUS = {
  type = "boolean",
  description = "Whether to focus the new pane. Defaults to false, so a person who is typing is not interrupted.",
}

local function find_agent(self, id)
  refresh(self)
  if not id then return (selected(self) or error("no agent is selected", 0)) end
  local found
  for _, row in ipairs(self.cache.rows or {}) do
    if row.block_id == id then return row end
    if id ~= "" and row.block_id:sub(-#id) == id then
      if found then error("more than one agent matches " .. id, 0) end
      found = row
    end
  end
  return found or error("no agent has the block_id " .. id .. "; call list to see them", 0)
end

-- An agent as the methods return it.
local function public(row)
  if not row then return nil end
  local out, panes = {}, {}
  for key, value in pairs(row) do
    out[key] = value
  end
  for i, pane in ipairs(row.panes) do
    panes[i] = { block_id = pane.block_id, name = pane.name, focused = pane.focused }
  end
  out.panes = rex.json.array(panes)
  return out
end

-- Any pane in an agent's tab, with the agent.
local function find_pane(self, id)
  refresh(self)
  if not id then return picked_pane(self) or error("no agent is selected", 0), selected(self) end
  local pane, owner
  for _, row in ipairs(self.cache.rows or {}) do
    for _, p in ipairs(row.panes) do
      if id ~= "" and p.block_id:sub(-#id) == id then
        if pane and pane.block_id ~= p.block_id then error("more than one pane matches " .. id, 0) end
        -- Two agents can share a tab. A pane that is an agent belongs to itself.
        if not pane or row.block_id == p.block_id then
          pane, owner = p, row
        end
      end
    end
  end
  if not pane then error("no agent's tab has the block_id " .. id .. "; call list to see them", 0) end
  return pane, owner
end

local function select_row(self, row, pane)
  self.state.block_id = row.block_id
  self.state.pane = pane and pane.block_id ~= row.block_id and pane.block_id or nil
  load_preview(self)
  self:redraw()
  return { agent = public(row), pane = self.state.pane }
end

local function step(by)
  return function(self)
    move(self, by)
    return { agent = public(selected(self)) }
  end
end

local function step_pane(by)
  return function(self)
    move_pane(self, by)
    return { agent = public(selected(self)), pane = self.state.pane }
  end
end

local function check(ok, err)
  if not ok then error(reason(err), 0) end
  return ok
end

local METHODS = {
  list = {
    description = "List the agents on this server, the ones that need a person first. Returns {agents, last_client}. "
      .. "Each agent has block_id, session_id, session, window_id, app, state (blocked, error, done, idle, working or "
      .. "unknown), kind and msg (what it waits for), since, path, home, host when it runs on another machine, and "
      .. "task for work given out on this board: {task, checks, verdict}, where verdict is {action, why, checks, model} "
      .. "once the run was judged and action is done, verify, continue or needs_input. It is advice from a model. "
      .. "panes: every pane in its tab, such as an editor beside it, each with block_id, name and focused.",
    run = function(self)
      refresh(self)
      local agents = {}
      for i, row in ipairs(self.cache.rows or {}) do
        agents[i] = public(row)
      end
      return { agents = rex.json.array(agents), last_client = self.cache.client }
    end,
  },
  selected = {
    description = "Return the selected agent, as {agent, pane}. agent has the form that list gives, and is left out if there is "
      .. "none. pane is the block_id of another pane picked in its tab.",
    run = function(self) return { agent = public(selected(self)), pane = self.state.pane } end,
  },
  select = {
    title = "Select Agent",
    description = "Select an agent on the board, or another pane in its tab, and preview it. Returns {agent, pane}.",
    args = object({ block_id = AGENT }, { "block_id" }),
    run = function(self, args)
      local pane, row = find_pane(self, args.block_id)
      return select_row(self, row, pane)
    end,
  },
  select_next = { title = "Select Next Agent", description = "Select the next agent.", run = step(1), repeats = true },
  select_previous = {
    title = "Select Previous Agent",
    description = "Select the previous agent.",
    run = step(-1),
    repeats = true,
  },
  select_next_pane = {
    title = "Select Next Pane",
    description = "Pick the next pane in the selected agent's tab.",
    run = step_pane(1),
    repeats = true,
  },
  select_previous_pane = {
    title = "Select Previous Pane",
    description = "Pick the previous pane in the selected agent's tab.",
    run = step_pane(-1),
    repeats = true,
  },
  read = {
    description = "Return the last lines of an agent's pane as plain text, as {block_id, state, text}. "
      .. "A full-screen agent, such as Claude Code, has only its screen. block_id can also be another terminal in "
      .. "an agent's tab, and state is then left out.",
    args = object {
      block_id = AGENT,
      lines = { type = "integer", minimum = 1, maximum = 2000, description = "How many lines. Defaults to 60." },
    },
    run = function(self, args)
      local row = (args.block_id and find_pane or find_agent)(self, args.block_id)
      local last = last_row(row)
      local want = args.lines or 60
      -- The rows under the text can be blank, so read more than asked for and keep the end.
      local from = last and { tag = "screen", x = 0, y = math.max(0, last - want - 200) }
        or { tag = "active", x = 0, y = 0 }
      local out = check(term(row, "format", { trim = true, area = { from = from } }))
      local lines = {}
      for line in (out.content:gsub("%s+$", "") .. "\n"):gmatch "(.-)\r?\n" do
        lines[#lines + 1] = line
      end
      local text = table.concat(lines, "\n", math.max(1, #lines - want + 1))
      return { block_id = row.block_id, state = row.state, text = text }
    end,
  },
  prompt = {
    title = "Prompt Agent",
    description = "Send text to an agent and press enter. Text that is already in its input box is sent too, unless "
      .. "replace is true. Fails if the agent waits on a dialog, because enter would approve it, or if it reports no "
      .. "state. Returns {block_id} when the text is sent; use list to see it finish.",
    args = object({
      block_id = AGENT,
      text = { type = "string", minLength = 1, description = "The prompt." },
      replace = {
        type = "boolean",
        description = "Delete the text in the input box first. Use it after interrupt, because Claude Code puts the "
          .. "interrupted prompt back in the box. It also deletes a person's draft; ctrl+y in Claude Code restores it.",
      },
    }, { "text" }),
    run = function(self, args)
      if not args.text:match "%S" then error("text is empty", 0) end
      local row = find_agent(self, args.block_id)
      check(send_prompt(row, args.text, args.replace))
      return { block_id = row.block_id }
    end,
  },
  interrupt = {
    title = "Interrupt Agent",
    description = "Press escape in an agent's pane. Fails unless the agent is working. Returns {block_id}. "
      .. "Check with list that it stopped, because an agent can miss the key while it starts up.",
    args = object { block_id = AGENT },
    run = function(self, args)
      local row = find_agent(self, args.block_id)
      if row.state ~= "working" then error("only a working agent can be interrupted, and it is " .. row.state, 0) end
      check(escape(self, row))
      return { block_id = row.block_id }
    end,
  },
  go_to = {
    title = "Go to Agent",
    description = "Show an agent's pane, or another pane in its tab, in the Rex app that last used the board. Without block_id "
      .. "it goes to the pane picked on the board. This changes what a person sees.",
    args = object { block_id = AGENT },
    run = function(self, args)
      local row = find_pane(self, args.block_id)
      if not row.focused then
        check(rex.call("session.focus_block", { session_id = row.session_id, block_id = row.block_id }))
      end
      check(show(self, row.session_id, row.window_id))
      return { block_id = row.block_id }
    end,
  },
  machines = {
    description = "List the machines that start can use, as {machines}. The first is the one that runs this board.",
    run = function(self)
      local hosts, err = machines(self)
      check(not err, err)
      local labels = {}
      for i, h in ipairs(hosts) do
        labels[i] = h.label
      end
      return { machines = rex.json.array(labels) }
    end,
  },
  start = {
    title = "Start Agent",
    description = "Start an agent in a new pane. Returns {block_id}. It appears in list once it runs. "
      .. "chat starts with full access and asks no approvals.",
    args = object({
      agent = { type = "string", enum = { "cl", "chat", "argon" }, description = "Which agent to start." },
      args = {
        type = "string",
        description = "Extra arguments, split like a command line but not expanded. cl and chat take a model, flags, "
          .. "or model -- flags, such as: sonnet -- --resume",
      },
      machine = {
        type = "string",
        description = "A name from machines. Defaults to the machine of the selected agent.",
      },
      dir = {
        type = "string",
        description = "Where to start: an absolute path or one under ~. Defaults to the selected agent's directory, "
          .. "or the same directory under home on another machine.",
      },
      prompt = {
        type = "string",
        minLength = 1,
        description = "Its first prompt. argon needs this to do a task; without it, argon opens its task list.",
      },
      where = {
        type = "string",
        enum = { "tab", "split", "session" },
        description = "A tab or a split in the board's session, or a new session. Defaults to tab.",
      },
      focus = FOCUS,
    }, { "agent" }),
    run = function(self, args)
      local agent
      for _, a in ipairs(SPAWN) do
        if a.label == args.agent then agent = a end
      end
      if not agent then error("unknown agent " .. tostring(args.agent), 0) end
      refresh(self)
      local menu = spawn_choices(self, selected(self))
      if args.machine then
        menu.host = nil
        for i, h in ipairs(menu.hosts) do
          if h.label == args.machine then menu.host = i end
        end
        if not menu.host then error("unknown machine " .. args.machine .. "; call machines to see them", 0) end
      end
      local dir = args.dir or spawn_dir(menu)
      local made, err =
        launch(self, agent, menu.hosts[menu.host], dir, args.where or "tab", not args.focus, args.prompt, args.args)
      return { block_id = new_block(check(made, err)) }
    end,
  },
  open = {
    title = "Open Path",
    description = "Open a file in the person's editor, or a directory in the file browser. Returns {block_id}.",
    args = object({
      path = {
        type = "string",
        minLength = 1,
        description = "An absolute path, one under ~, or one relative to the agent's directory. "
          .. "A file can end in :line.",
      },
      block_id = AGENT,
      where = {
        type = "string",
        enum = { "left", "float" },
        description = "Dock left of the board, or float. Defaults to left.",
      },
      focus = FOCUS,
    }, { "path" }),
    run = function(self, args)
      if args.path == "" then error("path is empty", 0) end
      refresh(self)
      local row = args.block_id and find_agent(self, args.block_id) or selected(self) or {}
      local line = {
        dir = row.path or rex.fs.home_dir(),
        host = row.host,
        home = row.home,
        row = row,
        float = args.where == "float",
        quiet = not args.focus,
      }
      return { block_id = new_block(check(COMMANDS.open(self, line, args.path))) }
    end,
  },
  scroll = {
    title = "Scroll Preview",
    description = "Scroll the preview of the selected agent. A full-screen agent scrolls in its own pane.",
    args = object(
      { lines = { type = "integer", description = "How far. Negative goes back in history." } },
      { "lines" }
    ),
    run = function(self, args)
      if args.lines ~= 0 then scroll(self, args.lines) end
      return {}
    end,
  },
  follow = {
    title = "Follow Preview",
    description = "Return the preview to the live end.",
    run = function(self)
      follow(self)
      return {}
    end,
  },
  reload = {
    title = "Reload Agents",
    description = "Read the agents again now, instead of at the next check in 2 seconds.",
    run = function(self)
      refresh(self)
      return {}
    end,
  },
  enter = pressed("Go or Confirm", "Press enter on the board, as a person would.", { key = "enter" }),
  -- Rex runs the enter method for these too, unless they have a method of their own.
  shift_enter = pressed("New Line", "Press shift+enter while typing in a pane.", { key = "shift+enter" }),
  alt_enter = pressed("New Line (alt)", "Press alt+enter while typing in a pane.", { key = "alt+enter" }),
  ctrl_enter = pressed("Send (ctrl)", "Press ctrl+enter while typing in a pane.", { key = "ctrl+enter" }),
  new = pressed(
    "New Agent",
    "Press n on the board, as a person would. Agents should call start.",
    { key = "n", text = "n" }
  ),
  route = pressed(
    "Give Out a Task",
    "Press s on the board, as a person would: type a task, and a model proposes which agent runs it. Agents should run "
      .. "~/.config/nvim/rex/route with the task on stdin, then call start with the agent and args it prints.",
    { key = "s", text = "s" }
  ),
  type = pressed(
    "Type in the Pane",
    "Press i on the board, as a person would: every key then goes to the picked pane until ctrl+]. Agents should call "
      .. "prompt.",
    { key = "i", text = "i" }
  ),
  float = pressed(
    "Open in a Floating Pane",
    "Press ctrl+f on the board, as a person would. Agents should call open.",
    { key = "ctrl+f" }
  ),
}

-- Rex drops additionalProperties, and a misspelled block_id would act on the selected agent.
for _, m in pairs(METHODS) do
  local run, known = m.run, m.args and m.args.properties
  if known then
    m.run = function(self, args, caller)
      for name in pairs(args or {}) do
        if not known[name] then error("unknown argument " .. name, 0) end
      end
      return run(self, args or {}, caller)
    end
  end
end

-- The same shape as the shortcuts method of the Rex file browser.
METHODS.shortcuts = {
  title = "Keyboard Shortcuts",
  description = "List what a person can do on the board, the keys for it, and the method that does the same. "
    .. "Returns {actions}, each with method, title, description, keys and args.",
  run = function()
    local actions = {}
    for _, a in ipairs {
      { "select_next", { "j", "down" } },
      { "select_previous", { "k", "up" } },
      { "select_next_pane", { "l", "right", "tab" } },
      { "select_previous_pane", { "h", "left", "shift+tab" } },
      { "go_to", { "enter" } },
      { "start", { "n" } },
      { "route", { "s" } },
      { "type", { "i" } },
      { "interrupt", { "x" } },
      { "open", { "o" } },
      { "scroll", { "ctrl+u", "ctrl+d", "pageup", "pagedown" } },
      { "follow", { "G", "end" } },
      { "reload", { "r" } },
    } do
      local m = METHODS[a[1]]
      actions[#actions + 1] = { method = a[1], title = m.title, description = m.description, keys = a[2] }
    end
    return { actions = actions }
  end,
}

-- `rex block new` prints the new board's id, so the shell that opened the board is the one that shows it.
local function find_opener(self)
  local view = self.cache.window_id and rex.call("session.view", { session_id = self.cache.session_id })
  for _, w in ipairs(view and view.windows or {}) do
    for _, layer in ipairs(w.window_id == self.cache.window_id and w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        local row = { session_id = self.cache.session_id, block_id = b.block_id }
        local out = b.creator_name == TERM and not b.host and term(row, "format", { trim = true })
        if out and out.content:gsub("%s", ""):find(self.id, 1, true) then return row end
      end
    end
  end
end

-- The board takes the place of that shell, unless the shell runs something or has a background job.
local function replace_opener(self, tries)
  self:after(0.2, function()
    locate(self)
    local opener = find_opener(self)
    local process = opener and term(opener, "process")
    local front, child = process and process.foreground, process and process.child
    if not (front and child and front.pid == child.pid) then
      return tries > 1 and replace_opener(self, tries - 1) or nil
    end
    local jobs = rex.exec({ "/usr/bin/pgrep", "-P", tostring(child.pid) }, { timeout = 2 })
    if jobs and jobs.stdout:match "%d" then return notice(self, "the shell has a background job, so it stays open") end
    local ok, err = rex.call("block.close", opener)
    if not ok then notice(self, "could not close the shell: " .. reason(err)) end
  end)
end

rex.block_type {
  name = "com.aarnphm.agents.board",
  title = "Agents",
  description = "Every agent pane on this server, the ones that need you first.",

  create = function(self)
    self.cache.rows = {}
    -- Rex runs create again after a config reload. A board that was already open must not close a shell then.
    local new = not self.state.opened and not self.state.block_id
    self.state.opened = true
    refresh(self)
    if new then replace_opener(self, 10) end
    self:every(2, function() refresh(self) end)
  end,

  close = stop_walk,

  -- One handler, not a keys table: Rex runs keys before key, so shortcuts would eat typed letters.
  key = press,

  on = {
    paste = paste,
    mouse = function(self, ev)
      if ev.kind == "wheel" and ev.dy and ev.dy ~= 0 then wheel(self, ev.dy) end
      if ev.kind == "press" then click(self, ev) end
    end,
  },

  methods = METHODS,

  draw = function(self, frame)
    local rows = self.cache.rows or {}
    local body, bar = frame:cut_bottom(1) -- both cuts return the upper or left part first
    local menu = self.cache.spawn
    bar:hints(self.cache.typing and {
      { key = "ctrl+]", label = "stop typing in " .. self.cache.typing.name },
    } or menu and menu.step == 1 and {
      { key = "enter", label = "arguments" },
      { key = "tab", label = "machine" },
      { key = "esc", label = "cancel" },
    } or menu and menu.step == 2 and {
      { key = "enter", label = "directory" },
      { key = "esc", label = "back" },
    } or menu and {
      { key = "enter", label = "new tab" },
      { key = "ctrl+s", label = "split" },
      { key = "ctrl+o", label = "new session" },
      { key = "tab", label = "complete" },
      { key = "esc", label = "back" },
    } or self.cache.line and opens_file(self.cache.line) and {
      { key = "enter", label = "dock left" },
      { key = "ctrl+f", label = "float" },
      { key = "tab", label = "complete" },
      { key = "esc", label = "cancel" },
    } or self.cache.line and {
      { key = "enter", label = self.cache.line.task and "choose a model" or "run" },
      { key = "tab", label = "complete" },
      { key = "esc", label = "cancel" },
    } or {
      { key = "enter", label = "go" },
      { key = "h/l", label = "pane" },
      { key = "n", label = "new" },
      { key = "i", label = "type" },
      { key = "s", label = "task" },
      { key = "x", label = "interrupt" },
      { key = "o", label = "open file" },
      { key = "ctrl+u/d", label = "scroll" },
      { key = ":", label = "command" },
      { key = "q", label = "close" },
    })
    local message = self.cache.notice or self.cache.routing and "choosing a model…" or self.cache.error
    if message then
      body, bar = body:cut_bottom(1)
      bar:print(1, 1, COLOR.blocked(message))
    end
    if menu then
      body, bar = body:cut_bottom(math.min(spawn_height(menu), body.height))
      draw_spawn(menu, bar)
      if body.height < 2 then return end
    end
    local line = self.cache.line
    if line then
      local matches
      body, bar = body:cut_bottom(1)
      local name = line.task and " task " or " : "
      bar:print(1, 1, ACTIVE(name), BAR(string.rep(" ", bar.width)))
      local _, input = bar:cut_left(#name + 1)
      input:field(line.field)
      if #line.matches > 0 then
        body, matches = body:cut_bottom(math.min(#line.matches, math.max(1, body.height - 4)))
        matches:list { items = line.matches, selected = line.at, selected_style = SELECTED }
      end
      body, bar = body:cut_bottom(1)
      bar:print(1, 1, DIM(line.problem or line.dir))
    end
    if #rows == 0 then
      if body.height >= 7 then
        draw_mark(body, 2, 2)
        body:print(9, 3, BOLD "No agents running.")
        body:print(9, 4, DIM "Press n to start one.")
      else
        body:print(1, 1, DIM "No agents running. Press n to start one.")
      end
      return
    end

    local items, _, at = {}, selected(self)
    for i, r in ipairs(rows) do
      items[i] = {
        i == at and r.state or (COLOR[r.state] or DIM)(r.state),
        r.app,
        r.session,
        r.cwd or "",
        age(r.since),
        verdict_text(self, r) or r.msg or r.kind or "",
      }
    end
    local list, rule
    local share = math.max(3, math.floor(body.height * LIST_SHARE + 0.5))
    list, body = body:cut_top(math.min(share, #rows, body.height))
    local items_height = list.height + 1
    rule, body = body:cut_top(1)
    rule:print(1, 1, DIM(string.rep("─", rule.width)))
    list:list {
      items = items,
      selected = at,
      selected_style = SELECTED,
      columns = {
        8,
        12,
        { width = "auto", max_width = 24 },
        { width = "auto", max_width = 18 },
        { width = 4, align = "right" },
        "auto",
      },
    }
    draw_tab(self, body, items_height)
  end,
}
