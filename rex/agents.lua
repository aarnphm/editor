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

local function collect(self)
  local rows, list, err = {}, rex.call("session.list", {})
  if not list then return nil, err end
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
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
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
            if row.app then
              row.state = record and record.state or "unknown"
              row.kind, row.msg = record and record.kind, record and record.msg
              row.since = record and record.updated_at
              row.path = process and process.foreground and process.foreground.cwd
              row.cwd = basename(row.path)
              row.home = process and process.home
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
  self.cache.spare = spare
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

local function load_preview(self)
  local row = selected(self)
  if not row then
    self.cache.preview, self.cache.top = nil, nil
    return
  end
  if self.cache.top_of ~= row.block_id then
    self.cache.top, self.cache.top_of = nil, row.block_id
  end
  local top = self.cache.top
  local size = term(row, "size")
  local columns = size and size.columns or 80
  local area = { from = { tag = "active", x = 0, y = 0 } }
  if top then
    area = {
      from = { tag = "screen", x = 0, y = top },
      to = { tag = "screen", x = columns - 1, y = math.min(self.cache.last, top + self.cache.height - 1) },
    }
  end
  local out, err = term(row, "format", { format = "vt", trim = true, area = area })
  if self.state.block_id ~= row.block_id or self.cache.top ~= top then return end
  if not out and top then
    -- The history was cleared or trimmed.
    self.cache.top = nil
    return load_preview(self)
  end
  local lines, now, blank = {}, {}, nil
  local filled = 0
  for line in ((out and out.content or tostring(err)) .. "\n"):gmatch "(.-)\n" do
    lines[#lines + 1], now, blank = spans(line, now)
    if not blank then filled = #lines end
  end
  if not top then
    for i = #lines, filled + 1, -1 do
      lines[i] = nil
    end
  end
  self.cache.preview = lines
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
  local row, height = selected(self), self.cache.height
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
  end
  self:redraw()
  if self.cache.again then
    self.cache.again = false
    return refresh(self)
  end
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
  load_preview(self)
  self:redraw()
end

-- Rex wraps errors in transport details; keep the part a person can act on.
local function reason(err)
  return (tostring(err):gsub("^.- failed: ", ""):gsub("^netapi: ", ""):gsub("%s*%(status=.*$", ""))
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
  local row = selected(self)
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
  if not record then return "it reports no state; press enter to go to it" end
  if record.state == "blocked" then return "it is waiting on a dialog; press enter to go to it" end
end

local function send_prompt(row, text)
  local why = refuses_text(row)
  if why then return nil, why end
  return term(row, "input", { parts = { { paste = text }, { key = "enter" } } })
end

local function interrupt(self)
  local row = selected(self)
  if not row then return end
  if row.state ~= "working" then return notice(self, "only a working agent can be interrupted") end
  local ok, err = term(row, "input", { parts = { { key = "escape" } } })
  notice(self, ok and "sent escape" or ("not sent: " .. reason(err)))
end

-- Command line: `open @path[:line]` and `argon <task>`, relative to the selected agent's directory.

local COMMANDS = {}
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
local function create(self, method, args, label)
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
  if method ~= "session.create" then args.focus = true end
  local made, err = rex.call(method, args)
  if not made or not self.cache.hosted then return made, err end
  local window = made.initial_windows and made.initial_windows[1] or made
  local shown
  shown, err = show(self, made.session_id or row.session_id, window.window_id or row.window_id)
  if not shown then notice(self, "opened in session " .. (row and row.session or label) .. ": " .. reason(err)) end
  return made
end

local function split(self, layout)
  local ok, err =
    create(self, "session.new_split", { direction = "horizontal", side = "after", layout = layout }, "agents")
  if not ok then notice(self, "could not open a pane: " .. reason(err)) end
end

-- Opened files dock to the left of the board, or float over it.
local function place(self, line, layout)
  local method, args = "session.new_split", { direction = "horizontal", side = "before", layout = layout }
  if line.float then
    method, args = "session.new_layer", { bounds = { 0.08, 0.07, 0.84, 0.86 }, layout = layout }
  end
  local ok, err = create(self, method, args, "agents")
  if not ok then notice(self, "could not open a pane: " .. reason(err)) end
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
  place(self, line, shell(line.dir, command, nil, line.host))
end

function COMMANDS.argon(self, line, rest)
  if rest == "" then return notice(self, "usage: argon <task>, with @path for files") end
  split(
    self,
    shell(line.dir, { "argon", "--workspace", line.dir, "--browser", "none", "--", rest }, EXIT_KEEP, line.host)
  )
end

-- The @path being typed at the end of the line, and the text before it.
local function mention(text)
  local head, query = text:match "^(open%s+@)(.*)$"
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

local function complete(self)
  local line = self.cache.line
  local head, query = mention(line.field.text)
  line.serial = line.serial + 1
  local serial = line.serial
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

local function open_line(self, text, target)
  stop_walk(self)
  local row = selected(self)
  self.cache.line = {
    field = rex.tui.field { text = text },
    target = target,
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

local function prompt(self)
  local row = selected(self)
  if not row then return end
  local why = refuses_text(row)
  if why then return notice(self, why) end
  open_line(self, "", row)
end

local function accept(line)
  local head = mention(line.field.text)
  local match = line.matches[line.at]
  if head and match then line.field.text = head .. match end
  return match
end

local function run_line(self)
  local line = self.cache.line
  if line.target then
    self.cache.line = nil
    if not line.field.text:match "%S" then return self:redraw() end
    local ok, err = send_prompt(line.target, line.field.text)
    return notice(self, ok and "sent" or ("not sent: " .. reason(err)))
  end
  local name, rest = line.field.text:match "^%s*(%S+)%s*(.-)%s*$"
  if name and not COMMANDS[name] then return notice(self, "unknown command: " .. name) end
  self.cache.line = nil
  self:redraw()
  if name then COMMANDS[name](self, line, rest) end
end

local function opens_file(line) return not line.target and line.field.text:match "^%s*open%s" ~= nil end

local function line_key(self, ev)
  local line = self.cache.line
  local _, query = mention(line.field.text)
  if ev.key == "esc" or ev.key == "ctrl+c" then
    self.cache.line = nil
  elseif ev.key == "up" or ev.key == "ctrl+p" then
    line.at = math.max(1, line.at - 1)
  elseif ev.key == "down" or ev.key == "ctrl+n" then
    line.at = math.min(math.max(1, #line.matches), line.at + 1)
  elseif ev.key == "tab" then
    if accept(line) then complete(self) end
  elseif ev.key == "enter" or (ev.key == "ctrl+f" and opens_file(line)) then
    line.float = ev.key == "ctrl+f"
    -- A path typed in full wins over the highlighted match.
    local typed = query and query ~= "" and not line.host and rex.fs.exists(absolute(line.dir, query))
    for _, match in ipairs(line.host and line.matches or {}) do
      typed = typed or match == query or match == query .. "/"
    end
    if query and not line.target and not typed and not query:match ":%d+$" then accept(line) end
    run_line(self)
  elseif line.field:key(ev) then
    complete(self)
  end
  self:redraw()
end

-- Spawn menu: start an agent here or on one of the server's hosts.

-- cl and chat are zsh functions, so they need an interactive zsh.
local SPAWN = {
  { label = "cl opus", key = "c", run = "cl opus" },
  { label = "chat", key = "x", run = "chat" },
  { label = "argon", key = "a", run = 'argon --tui --workspace "$PWD"' },
}

local function spawn_menu(self)
  local row, here, at = selected(self), "this machine", 1
  if self.cache.hosted then
    local out = rex.exec({ "hostname" }, { timeout = 2 })
    here = out and out.ok and out.stdout:match "^[^.%s]+" or here
  end
  local hosts = { { label = here } }
  local listed, err = rex.call("hosts.list", {})
  for _, h in ipairs(listed and listed.hosts or {}) do
    hosts[#hosts + 1] = { label = h.label or h.id, id = h.id }
    if row and row.host == h.id then at = #hosts end
  end
  self.cache.spawn = {
    at = 1,
    host = at,
    hosts = hosts,
    dir = workdir(self),
    from = row and row.host,
    home = row and row.home or rex.fs.home_dir(),
  }
  if not listed then notice(self, "could not list hosts: " .. reason(err)) end
  self:redraw()
end

-- The directory under home when it moves to another host, where home has a different path.
local function spawn_dir(menu)
  if menu.hosts[menu.host].id == menu.from then return menu.dir end
  local inside = (menu.dir .. "/"):sub(1, #menu.home + 1) == menu.home .. "/"
  return inside and "~" .. menu.dir:sub(#menu.home + 1) or "~"
end

local function spawn(self, beside)
  local menu = self.cache.spawn
  local agent, host, dir = SPAWN[menu.at], menu.hosts[menu.host], spawn_dir(menu)
  self.cache.spawn = nil
  self:redraw()
  local command = { "zsh", "-ic", 'cd -- "${1/#\\~/$HOME}" || cd; ' .. agent.run, "zsh", dir }
  local layout = shell(nil, command, EXIT_KEEP, host.id)
  if beside then return split(self, layout) end
  local label = host.id and (agent.label .. " @ " .. host.label) or agent.label
  local ok, err = create(self, "session.new_window", { window_label = label, layout = layout }, agent.label)
  if not ok then notice(self, "could not start " .. agent.label .. " on " .. host.label .. ": " .. reason(err)) end
end

local function spawn_key(self, ev)
  local menu, key = self.cache.spawn, ev.key
  if key == "esc" or key == "ctrl+c" or key == "q" or key == "n" then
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
    return spawn(self)
  elseif key == "s" then
    return spawn(self, true)
  else
    for i, agent in ipairs(SPAWN) do
      if key == agent.key then
        menu.at = i
        return spawn(self)
      end
    end
  end
  self:redraw()
end

local function draw_mark(frame, x, y)
  frame:print(x, y, PANE "██ ", LIT "██")
  frame:print(x, y + 1, PANE "▀▀ ", LIT "▀▀")
  frame:print(x, y + 2, PANE "██ ██")
  frame:print(x, y + 3, PANE "▀▀ ▀▀")
end

local function draw_spawn(menu, frame)
  local x = 1
  if frame.width >= 40 and frame.height >= 4 then
    draw_mark(frame, 2, 1)
    x = 9
  end
  local _, body = frame:cut_left(x - 1)
  local hosts = {}
  for i, h in ipairs(menu.hosts) do
    hosts[#hosts + 1] = (i == menu.host and ACTIVE or TAB)(" " .. h.label .. " ")
  end
  for i, agent in ipairs(SPAWN) do
    local text = " " .. agent.key .. "  " .. agent.label .. string.rep(" ", 10 - #agent.label)
    body:print(1, i, (i == menu.at and SELECTED or BAR)(text))
  end
  body:print(1, #SPAWN + 1, table.unpack(hosts))
  body:print(1, #SPAWN + 2, DIM(" in " .. spawn_dir(menu)))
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

local SHORTCUTS = {
  j = function(self) move(self, 1) end,
  k = function(self) move(self, -1) end,
  enter = jump,
  s = prompt,
  x = interrupt,
  r = refresh,
  n = spawn_menu,
  o = function(self) open_line(self, "open @") end,
  [":"] = function(self) open_line(self, "") end,
  q = function(self) self:close() end,
  ["ctrl+u"] = function(self) scroll_half(self, -1) end,
  ["ctrl+d"] = function(self) scroll_half(self, 1) end,
  pageup = function(self) scroll_half(self, -2) end,
  pagedown = function(self) scroll_half(self, 2) end,
  G = follow,
}
SHORTCUTS["shift+g"], SHORTCUTS["end"] = follow, follow
SHORTCUTS.down, SHORTCUTS.up = SHORTCUTS.j, SHORTCUTS.k

local function press(self, ev)
  if self.cache.line then return line_key(self, ev) end
  if self.cache.spawn then return spawn_key(self, ev) end
  local run = SHORTCUTS[ev.key]
  if run then run(self) end
end

-- Only a method learns which client pressed its key, so the keys that can move an app are methods.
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

rex.block_type {
  name = "com.aarnphm.agents.board",
  title = "Agents",
  description = "Every agent pane on this server, the ones that need you first.",

  create = function(self)
    self.cache.rows = {}
    refresh(self)
    self:every(2, function() refresh(self) end)
  end,

  close = stop_walk,

  -- One handler, not a keys table: Rex runs keys before key, so shortcuts would eat typed letters.
  key = press,

  on = {
    mouse = function(self, ev)
      if ev.kind == "wheel" and ev.dy and ev.dy ~= 0 then wheel(self, ev.dy) end
    end,
  },

  methods = {
    enter = pressed("Go or Confirm", "Press enter on the board.", { key = "enter" }),
    new = pressed("New Agent", "Press n on the board.", { key = "n", text = "n" }),
    float = pressed(
      "Open in a Floating Pane",
      "Press ctrl+f on the board, which opens the typed path in a floating pane.",
      { key = "ctrl+f" }
    ),
    list = {
      description = "Return the agents on this server, and the client that last pressed enter, n or ctrl+f.",
      run = function(self)
        refresh(self)
        return { agents = rex.json.array(self.cache.rows), last_client = self.cache.client }
      end,
    },
  },

  draw = function(self, frame)
    local rows = self.cache.rows or {}
    local body, bar = frame:cut_bottom(1) -- both cuts return the upper or left part first
    local menu = self.cache.spawn
    bar:hints(menu and {
      { key = "enter", label = "new tab" },
      { key = "s", label = "split" },
      { key = "tab", label = "machine" },
      { key = "esc", label = "cancel" },
    } or self.cache.line and opens_file(self.cache.line) and {
      { key = "enter", label = "dock left" },
      { key = "ctrl+f", label = "float" },
      { key = "tab", label = "complete" },
      { key = "esc", label = "cancel" },
    } or self.cache.line and {
      { key = "enter", label = self.cache.line.target and "send" or "run" },
      { key = "tab", label = "complete" },
      { key = "esc", label = "cancel" },
    } or {
      { key = "enter", label = "go" },
      { key = "n", label = "new" },
      { key = "s", label = "prompt" },
      { key = "x", label = "interrupt" },
      { key = "o", label = "open file" },
      { key = "ctrl+u/d", label = "scroll" },
      { key = ":", label = "command" },
      { key = "q", label = "close" },
    })
    local message = self.cache.notice or self.cache.error
    if message then
      body, bar = body:cut_bottom(1)
      bar:print(1, 1, COLOR.blocked(message))
    end
    if menu then
      body, bar = body:cut_bottom(math.min(#SPAWN + 2, body.height))
      draw_spawn(menu, bar)
      if body.height < 2 then return end
    end
    local line = self.cache.line
    if line then
      local matches
      body, bar = body:cut_bottom(1)
      local name = line.target and (" " .. line.target.app .. " ") or " : "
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
        r.msg or r.kind or "",
      }
    end
    local list, rule
    list, body = body:cut_top(math.min(math.max(3, math.floor(body.height * LIST_SHARE + 0.5)), body.height))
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
    local lines = self.cache.preview or {}
    self.cache.height = body.height
    local first = self.cache.top and 0 or math.max(0, #lines - body.height)
    for y = 1, math.min(body.height, #lines) do
      body:print(1, y, table.unpack(lines[first + y]))
    end
    if self.cache.top then
      body:print_right(1, ACTIVE((" row %d of %d, G for live "):format(self.cache.top + 1, self.cache.last + 1)))
    end
  end,
}
