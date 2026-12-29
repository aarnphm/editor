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
local DIM, BOLD, SELECTED = style { dim = true }, style { bold = true }, style { reverse = true }
local COLOR = {
  blocked = style { fg = { light = "#bc5215", dark = "#fdb2a2" }, bold = true },
  error = style { fg = { light = "#af3029", dark = "#d14d41" }, bold = true },
  done = style { fg = { light = "#66800b", dark = "#cdd597" } },
  working = style { fg = { light = "#205ea6", dark = "#4385be" } },
  idle = DIM,
  unknown = DIM,
}

local function term(row, method, args)
  return rex.call(TERM .. "." .. method, { session_id = row.session_id, block_id = row.block_id, args = args or {} })
end

local function basename(path) return (path or ""):match "([^/]+)$" end

-- The agent in a pane: by its status record, else by its foreground program.
local function identify(record, process)
  if record and record.effective_app then return record.effective_app end
  local fg = process and process.foreground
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
            local row =
              { session_id = s.session_id, session = s.label or "?", window_id = w.window_id, block_id = b.block_id }
            local status, process = term(row, "program_status"), term(row, "process")
            local record = most_urgent(status and status.records)
            row.app = identify(record, process)
            if row.app then
              row.state = record and record.state or "unknown"
              row.kind, row.msg = record and record.kind, record and record.msg
              row.since = record and record.updated_at
              row.path = process and process.foreground and process.foreground.cwd
              row.cwd = basename(row.path)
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

local function load_preview(self)
  local row = selected(self)
  if not row then
    self.cache.preview = nil
    return
  end
  local out = term(row, "format", { trim = true, area = { from = { tag = "active", x = 0, y = 0 } } })
  local lines = {}
  for line in ((out and out.content or "") .. "\n"):gmatch "(.-)\n" do
    lines[#lines + 1] = line
  end
  while lines[#lines] == "" do
    lines[#lines] = nil
  end
  local size = term(row, "size")
  if self.state.block_id ~= row.block_id then return end
  self.cache.preview, self.cache.columns = lines, size and size.columns or 80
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
    self:set_title(waiting > 0 and ("Agents (" .. waiting .. " waiting)") or "Agents")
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

local function prompt(self)
  local row = selected(self)
  if not row then return end
  local why = refuses_text(row)
  if why then return notice(self, why) end
  local text = self:input { title = "Prompt " .. row.app .. " in " .. row.session }
  if not text or text == "" then return end
  local ok, err = send_prompt(row, text)
  notice(self, ok and "sent" or ("not sent: " .. reason(err)))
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

local function absolute(dir, path)
  if path:sub(1, 1) == "/" then return path end
  if path == "~" or path:sub(1, 2) == "~/" then return rex.fs.home_dir() .. path:sub(2) end
  return dir .. "/" .. path
end

local function split(self, dir, command, exit)
  local ok, err = rex.call("session.new_split", {
    session_id = self.cache.session_id,
    anchor_id = self.id,
    direction = "horizontal",
    side = "after",
    focus = true,
    layout = { block = { flavor = TERM .. ".shell", options = { command = command, cwd = dir, exit = exit } } },
  })
  if not ok then notice(self, "could not open a pane: " .. reason(err)) end
end

function COMMANDS.open(self, dir, rest)
  local path = rest:gsub("^@", "")
  if path == "" then return notice(self, "usage: open @path") end
  local file, line = absolute(dir, path), nil
  if not rex.fs.exists(file) then
    local bare, number = file:match "^(.-):(%d+)$"
    if bare then
      file, line = bare, number
    end
  end
  local command = { "/bin/sh", "-c", 'exec ${VISUAL:-${EDITOR:-vi}} "$@"', "sh" }
  if line then command[#command + 1] = "+" .. line end
  command[#command + 1] = file
  split(self, dir, command)
end

function COMMANDS.argon(self, dir, rest)
  if rest == "" then return notice(self, "usage: argon <task>, with @path for files") end
  split(self, dir, { "argon", "--workspace", dir, "--browser", "none", "--", rest }, EXIT_KEEP)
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

local function find_files(self, dir, query)
  if query:match "^[/~]" then return list_dir(dir, query) end
  self.cache.env = self.cache.env or { PATH = rex.exec.login_path() }
  local literal = function(t) return (t:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?{}|\\]", "\\%0")) end
  local out = rex.exec({
    "fd",
    "--type",
    "f",
    "--hidden",
    "--exclude",
    ".git",
    "--ignore-case",
    "--max-results",
    "200",
    "--full-path",
    "^" .. literal(dir) .. "/.*" .. literal(query),
  }, { cwd = dir, env = self.cache.env, timeout = 3 })
  if not out or not out.ok then return nil end
  local found = {}
  for line in out.stdout:gmatch "[^\n]+" do
    found[#found + 1] = (line:gsub("^%./", ""))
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
    local ok, found = pcall(find_files, self, line.dir, query)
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

local function open_line(self, text)
  self.cache.line = { field = rex.tui.field { text = text }, dir = workdir(self), matches = {}, at = 1, serial = 0 }
  complete(self)
end

local function accept(line)
  local head = mention(line.field.text)
  local match = line.matches[line.at]
  if head and match then line.field.text = head .. match end
  return match
end

local function run_line(self)
  local line = self.cache.line
  local name, rest = line.field.text:match "^%s*(%S+)%s*(.-)%s*$"
  if name and not COMMANDS[name] then return notice(self, "unknown command: " .. name) end
  self.cache.line = nil
  self:redraw()
  if name then COMMANDS[name](self, line.dir, rest) end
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
    local typed = query and query ~= "" and rex.fs.exists(absolute(line.dir, query))
    if query and not typed and not query:match ":%d+$" then accept(line) end
    run_line(self)
  elseif line.field:key(ev) then
    complete(self)
  end
  self:redraw()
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
  o = function(self) open_line(self, "open @") end,
  [":"] = function(self) open_line(self, "") end,
  q = function(self) self:close() end,
}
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

  -- One handler, not a keys table: Rex runs keys before key, so shortcuts would eat typed letters.
  key = function(self, ev)
    if self.cache.line then return line_key(self, ev) end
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
    bar:hints {
      { key = "enter", label = "go" },
      { key = "s", label = "prompt" },
      { key = "x", label = "interrupt" },
      { key = "o", label = "open file" },
      { key = ":", label = "command" },
      { key = "q", label = "close" },
    }
    local message = self.cache.notice or self.cache.error
    if message then
      body, bar = body:cut_bottom(1)
      bar:print(1, 1, COLOR.blocked(message))
    end
    local line = self.cache.line
    if line then
      local menu
      body, bar = body:cut_bottom(1)
      bar:print(1, 1, BOLD ":")
      local _, input = bar:cut_left(2)
      input:field(line.field)
      if #line.matches > 0 then
        body, menu = body:cut_bottom(math.min(#line.matches, math.max(1, body.height - 4)))
        menu:list { items = line.matches, selected = line.at, selected_style = SELECTED }
      end
      body, bar = body:cut_bottom(1)
      bar:print(1, 1, DIM(line.problem or line.dir))
    end
    if #rows == 0 then
      body:print(1, 1, DIM "No agents running.")
      return
    end

    local items, _, at = {}, selected(self)
    for i, r in ipairs(rows) do
      items[i] =
        { (COLOR[r.state] or DIM)(r.state), r.app, r.session, r.cwd or "", age(r.since), r.msg or r.kind or "" }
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
    local first = math.max(0, #lines - body.height)
    for y = 1, math.min(body.height, #lines) do
      body:print(1, y, rex.text.truncate(lines[first + y], body.width))
    end
  end,
}
