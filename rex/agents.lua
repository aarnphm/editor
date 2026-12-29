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

local function collect(self)
  local rows, list, err = {}, rex.call("session.list", {})
  if not list then return nil, err end
  for _, s in ipairs(list.sessions) do
    local view = rex.call("session.view", { session_id = s.session_id })
    for _, w in ipairs(view and view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.block_id == self.id then self.cache.session_id = s.session_id end
          if b.creator_name == TERM then
            local row = {
              session_id = s.session_id,
              session = s.label or "?",
              window_id = w.window_id,
              block_id = b.block_id,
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
  self.cache.preview, self.cache.columns = lines, columns
end

local function full_screen(row)
  local modes = term(row, "modes")
  for _, m in ipairs(modes and modes.modes or {}) do
    if m.set and m.name:find "^alt_screen" then return true end
  end
  return false
end

-- by is in half pages. A full-screen agent keeps no history in Rex, so it gets the page key itself.
local function scroll(self, by)
  local row, height = selected(self), self.cache.height
  if not row or not height then return end
  if full_screen(row) then
    term(row, "input", { parts = { { key = by < 0 and "page_up" or "page_down" } } })
    self:after(0.2, function()
      load_preview(self)
      self:redraw()
    end)
    return
  end
  local last = last_row(row)
  if not last then return end
  local bottom = math.max(0, last - height + 1)
  local top = math.max(0, (self.cache.top or bottom) + by * math.max(1, math.floor(height / 2)))
  self.cache.last = last
  self.cache.top = top < bottom and top or nil
  load_preview(self)
  self:redraw()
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

-- The app showing this board. A block's keys arrive with no client, so ask who owns the pane.
local function app_client(self)
  local listing, err = rex.call("session.list_blocks", { session_id = self.cache.session_id })
  if not listing then return nil, reason(err) end
  for _, b in ipairs(listing.blocks) do
    if b.block_id == self.id and b.owner then return b.owner end
  end
  return nil, "no Rex app owns this pane"
end

local function jump(self)
  local row = selected(self)
  if not row then return end
  local ok, err = rex.call("session.focus_block", { session_id = row.session_id, block_id = row.block_id })
  if not ok then return notice(self, "jump failed: " .. reason(err)) end
  if row.session_id == self.cache.session_id then return end
  local client
  client, err = app_client(self)
  if client then
    ok, err = rex.call("client.perform", {
      client_id = client,
      action = "session.select",
      session_id = self.cache.session_id,
      args = { session_id = row.session_id, window_id = row.window_id },
    })
    if ok then return end
  end
  notice(self, "app stayed here: " .. reason(err))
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
local MIN_LIST_WIDTH = 48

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

local function split(self, layout)
  local ok, err = rex.call("session.new_split", {
    session_id = self.cache.session_id,
    anchor_id = self.id,
    direction = "horizontal",
    side = "after",
    focus = true,
    layout = layout,
  })
  if not ok then notice(self, "could not open a pane: " .. reason(err)) end
end

function COMMANDS.open(self, dir, rest, host, home)
  local path = rest:gsub("^@", "")
  if path == "" then return notice(self, "usage: open @path") end
  local file, line = absolute(dir, path, home), nil
  if host or not rex.fs.exists(file) then
    local bare, number = file:match "^(.-):(%d+)$"
    if bare then
      file, line = bare, number
    end
  end
  local command = { "/bin/sh", "-c", 'exec ${VISUAL:-${EDITOR:-vi}} "$@"', "sh" }
  if line then command[#command + 1] = "+" .. line end
  command[#command + 1] = file
  split(self, shell(dir, command, nil, host))
end

function COMMANDS.argon(self, dir, rest, host)
  if rest == "" then return notice(self, "usage: argon <task>, with @path for files") end
  split(self, shell(dir, { "argon", "--workspace", dir, "--browser", "none", "--", rest }, EXIT_KEEP, host))
end

-- The @path being typed at the end of the line, and the text before it.
local function mention(text)
  local head, query = text:match "^(open%s+@)(.*)$"
  if head then return head, query end
  head, query = text:match "^(.*%s@)(%S*)$"
  return head, query
end

local function rank(path, query)
  local name, q = (basename(path) or path):lower(), query:lower()
  if name == q then
    return 0
  elseif name:sub(1, #q) == q then
    return 1
  elseif name:find(q, 1, true) then
    return 2
  end
  return 3
end

local function list_dir(dir, query)
  local parent, name = query:match "^(.*/)([^/]*)$"
  if not parent then return {} end
  local found = {}
  for _, e in ipairs(rex.fs.list(absolute(dir, parent)) or {}) do
    if e.name:sub(1, #name):lower() == name:lower() then
      found[#found + 1] = parent .. e.name .. (e.kind == "directory" and "/" or "")
    end
  end
  return found
end

-- Walk the tree once per command line and search that list on each key: the walk is the slow part.
-- Short paths go first, so the match limit drops the deep ones.
local LIST = [[
mkdir -p "${1%/*}" || exit 1
if command -v fd >/dev/null; then
  fd --type f --hidden --exclude .git --strip-cwd-prefix
else
  rg --no-config --files --hidden --glob '!.git'
fi 2>/dev/null | awk '{ print length "\t" $0 }' | LC_ALL=C sort -n | cut -f2- >"$1"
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
    { "/bin/sh", "-c", script, "sh", table.unpack(args) },
    { cwd = dir, env = self.cache.env, timeout = 10 }
  )
  return out and out.ok and out.stdout or nil
end

local function index_file(self) return rex.fs.home_dir() .. "/.cache/rex-agents/" .. self.id:gsub("%W", "-") end

local function find_files(self, line, query)
  if query:match "^[/~]" then return list_dir(line.dir, query) end
  local index = index_file(self)
  if not line.listed then
    -- Keys typed during the walk wait for it.
    if line.listing then return {}, true end
    line.listing = true
    line.listed = sh(self, LIST, { index }, line.dir) ~= nil
    line.listing = false
    if not line.listed then return nil end
    self:after(0, function() line.again(self) end)
    return {}, true
  end
  local out = sh(self, FIND, { index, query }, line.dir)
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
  -- rex.fs and rex.exec see this machine only.
  if not head or line.host then
    line.matches, line.at = {}, 1
    return self:redraw()
  end
  self:after(0.08, function()
    if self.cache.line ~= line or line.serial ~= serial then return end
    local ok, found, pending = pcall(find_files, self, line, query)
    if pending then
      line.problem = "Listing files in " .. line.dir
      return self:redraw()
    end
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
  local row = selected(self)
  self.cache.line = {
    field = rex.tui.field { text = text },
    target = target,
    dir = workdir(self),
    host = row and row.host,
    home = row and row.home,
    problem = row and row.host and "On another machine, so paths do not complete.",
    matches = {},
    at = 1,
    serial = 0,
  }
  self.cache.line.again = function()
    if self.cache.line then complete(self) end
  end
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
  if name then COMMANDS[name](self, line.dir, rest, line.host, line.home) end
end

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
  elseif ev.key == "enter" then
    -- A path typed in full wins over the highlighted match.
    local typed = query and query ~= "" and not line.host and rex.fs.exists(absolute(line.dir, query))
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
  local row, hosts, at = selected(self), { { label = "this machine" } }, 1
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
  local ok, err = rex.call("session.new_window", {
    session_id = self.cache.session_id,
    window_label = host.id and (agent.label .. " @ " .. host.label) or agent.label,
    layout = layout,
    focus = true,
  })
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
  ["ctrl+u"] = function(self) scroll(self, -1) end,
  ["ctrl+d"] = function(self) scroll(self, 1) end,
  pageup = function(self) scroll(self, -2) end,
  pagedown = function(self) scroll(self, 2) end,
  G = follow,
}
SHORTCUTS["shift+g"], SHORTCUTS["end"] = follow, follow
SHORTCUTS.down, SHORTCUTS.up = SHORTCUTS.j, SHORTCUTS.k

rex.block_type {
  name = "com.aarnphm.agents.board",
  title = "Agents",
  description = "Every agent pane on this server, the ones that need you first.",

  create = function(self)
    self.cache.rows = {}
    refresh(self)
    self:every(2, function() refresh(self) end)
  end,

  close = function(self) rex.exec({ "/bin/rm", "-f", index_file(self) }, { timeout = 2 }) end,

  -- One handler, not a keys table: Rex runs keys before key, so shortcuts would eat typed letters.
  key = function(self, ev)
    if self.cache.line then return line_key(self, ev) end
    if self.cache.spawn then return spawn_key(self, ev) end
    local run = SHORTCUTS[ev.key]
    if run then run(self) end
  end,

  methods = {
    list = {
      description = "Return the agents on this server.",
      run = function(self)
        refresh(self)
        return { agents = rex.json.array(self.cache.rows) }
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
    -- The preview is the agent's own screen, so it keeps that width. Give spare width to the list.
    local columns = self.cache.columns or body.width
    if body.width >= columns + 1 + MIN_LIST_WIDTH then
      list, body = body:cut_left(body.width - columns - 1)
      rule, body = body:cut_left(1)
      for y = 1, rule.height do
        rule:print(1, y, DIM "│")
      end
    else
      list, body = body:cut_top(math.min(#rows, math.max(3, math.floor(body.height / 3))))
      rule, body = body:cut_top(1)
      rule:print(1, 1, DIM(string.rep("─", rule.width)))
    end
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
