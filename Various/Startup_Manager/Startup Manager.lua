-- @description Startup Manager: view, delete and add __startup.lua actions
-- @version 1.0
-- @author Tormy Van Cool
-- @about
--   Requires REAPER 6.71+ and the ReaImGui extension (install via ReaPack).

local TITLE = 'Startup Manager'

if not reaper.ImGui_GetBuiltinPath then
  reaper.MB('This script needs ReaImGui.\n\nInstall it with ReaPack:\n' ..
    'Extensions > ReaPack > Browse packages > "ReaImGui", then restart REAPER.', TITLE, 0)
  return
end
if not reaper.kbd_enumerateActions then
  reaper.MB('This script needs REAPER 6.71 or newer.', TITLE, 0)
  return
end

package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua;' .. package.path
local ImGui = require 'imgui' '0.9'

local STARTUP = reaper.GetResourcePath() .. '/Scripts/__startup.lua'

---------------------------------------------------------------- file I/O

local function read_file(path)
  local f, err, code = io.open(path, 'rb')
  if not f then
    if code == 2 then return '' end -- file does not exist yet
    return nil, err
  end
  local text = f:read('*a')
  f:close()
  return text
end

local function write_file(path, text)
  local f, err = io.open(path, 'wb')
  if not f then return false, err end
  local ok, werr = f:write(text)
  local closed, cerr = f:close()
  if not ok or not closed then return false, werr or cerr end
  return true
end

-- Split into lines, each keeping its own line ending
local function split_lines(text)
  local lines = {}
  for line in text:gmatch('[^\n]*\n?') do
    if line ~= '' then lines[#lines + 1] = line end
  end
  return lines
end

---------------------------------------------------------------- actions

local function load_actions()
  local section = reaper.SectionFromUniqueID(0) -- Main section
  local list, by_id = {}, {}
  local i = 0
  while true do
    local cmd, name = reaper.kbd_enumerateActions(section, i)
    if not cmd or cmd == 0 then break end
    local named = reaper.ReverseNamedCommandLookup(cmd)
    local id = (named and named ~= '') and ('_' .. named) or tostring(cmd)
    local action = { id = id, name = name, search = (name .. ' ' .. id):lower() }
    list[#list + 1] = action
    by_id[id] = action
    i = i + 1
  end
  table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
  return list, by_id
end

---------------------------------------------------------------- parsing

-- Separate a line into code and trailing "--" comment (quote aware)
local function split_comment(line)
  local quote, i = nil, 1
  while i <= #line do
    local c = line:sub(i, i)
    if quote then
      if c == '\\' then i = i + 1
      elseif c == quote then quote = nil end
    elseif c == '"' or c == "'" then quote = c
    elseif line:sub(i, i + 1) == '--' then
      return line:sub(1, i - 1), line:sub(i + 2)
    end
    i = i + 1
  end
  return line, ''
end

local function trim(s) return (s:match('^%s*(.-)%s*$')) end

local function lookup_id(expr)
  return expr:match('^reaper%.NamedCommandLookup%s*%(%s*"([^"]+)"%s*%)$')
      or expr:match("^reaper%.NamedCommandLookup%s*%(%s*'([^']+)'%s*%)$")
      or expr:match('^(%d+)$')
end

local function parse(lines, by_id)
  local codes, comments, closing = {}, {}, nil

  for i, raw in ipairs(lines) do
    local line = raw:gsub('[\r\n]+$', ''):gsub('^\239\187\191', '')
    local code, comment = '', ''
    if closing then -- inside a --[[ block comment ]]
      if line:find(closing, 1, true) then closing = nil end
    else
      code, comment = split_comment(line)
      local eq = comment:match('^%[(=*)%[')
      if eq then
        local close = ']' .. eq .. ']'
        if not comment:find(close, 1, true) then closing = close end
        comment = ''
      end
    end
    codes[i] = trim((trim(code):gsub(';$', '')))
    comments[i] = trim(comment)
  end

  local function used_elsewhere(var, a, b)
    for i, code in ipairs(codes) do
      if i ~= a and i ~= b and (' ' .. code .. ' '):find('[^%w_]' .. var .. '[^%w_]') then
        return true
      end
    end
    return false
  end

  local entries = {}
  for i, code in ipairs(codes) do
    local entry
    local call = code:match('^reaper%.Main_OnCommand%s*(%b())$')
    local file = code:match('^dofile%s*(%b())$')

    if call then
      local first = call:sub(2, -2):match('^%s*(.-)%s*,%s*%-?%d+%s*$')
      if first then
        local id = lookup_id(first)
        if id then
          entry = { id = id, lines = { i } }
        else
          -- ID kept in a variable on the line before, either
          --   x = reaper.NamedCommandLookup("_RS...")  +  Main_OnCommand(x, 0)
          --   x = "_RS..."  +  Main_OnCommand(reaper.NamedCommandLookup(x), 0)
          local wrapped = first:match('^reaper%.NamedCommandLookup%s*%(%s*([%a_][%w_]*)%s*%)$')
          local name = wrapped or first:match('^[%a_][%w_]*$')
          for j = i - 1, 1, -1 do
            if not name then break end
            if codes[j] ~= '' then
              local var, expr = codes[j]:gsub('^local%s+', ''):match('^([%a_][%w_]*)%s*=%s*(.+)$')
              if var == name then
                if wrapped then
                  id = expr:match('^"([^"]+)"$') or expr:match("^'([^']+)'$")
                else
                  id = lookup_id(expr)
                end
              end
              if id then
                entry = { id = id, lines = { i } }
                if not used_elsewhere(var, i, j) then entry.lines = { j, i } end
              end
              break
            end
          end
        end
      end
    elseif file then
      entry = { lines = { i }, file = file:match('([^/\\"\'%[%]]+%.lua)') or file:sub(2, -2) }
    end

    if entry then
      local action = entry.id and by_id[entry.id]
      local comment = comments[i] ~= '' and comments[i]
        or (i > 1 and codes[i - 1] == '' and comments[i - 1] ~= '' and comments[i - 1])
      entry.name = (action and action.name) or comment or entry.file
        or (entry.id .. '  (action not found)')
      -- a "-- Start script:" header belongs to the entry below it
      local head = entry.lines[1] - 1
      if head > 0 and codes[head] == '' and comments[head]:match('^Start script:') then
        table.insert(entry.lines, 1, head)
      end
      entries[#entries + 1] = entry
    end
  end
  return entries
end

---------------------------------------------------------------- saving

local function compiles(text)
  return load((text:gsub('^\239\187\191', '')), '@__startup.lua', 't')
end

local function build(lines, entries, to_delete, actions, selected)
  local drop = {}
  for i, e in ipairs(entries) do
    if to_delete[i] then
      for _, n in ipairs(e.lines) do drop[n] = true end
    end
  end

  local out = {}
  for i, line in ipairs(lines) do
    if not drop[i] then out[#out + 1] = line end
  end
  local text = table.concat(out)
  local eol = table.concat(lines):find('\r\n', 1, true) and '\r\n' or '\n'

  for _, a in ipairs(actions) do
    if selected[a.id] then
      if text ~= '' and text:sub(-1) ~= '\n' then text = text .. eol end
      local arg = a.id:match('^_') and ('reaper.NamedCommandLookup(%q)'):format(a.id) or a.id
      text = text .. ('reaper.Main_OnCommand(%s, 0) -- %s'):format(arg, (a.name:gsub('[\r\n]', ' '))) .. eol
    end
  end
  return text
end

local function save(original, text)
  if text == original then return true end
  if read_file(STARTUP) ~= original then
    return false, '__startup.lua was changed by something else while this window was open.\n' ..
      'Nothing was written. Run the script again.'
  end
  if compiles(original) then
    local ok, err = compiles(text)
    if not ok then
      return false, 'The result would not be valid Lua, so nothing was written.\n\n' .. tostring(err)
    end
  end
  if original ~= '' then
    local ok, err = write_file(STARTUP .. '.bak', original)
    if not ok then return false, 'Could not create the backup:\n' .. tostring(err) end
  end
  local ok, err = write_file(STARTUP, text)
  if not ok then return false, 'Could not write __startup.lua:\n' .. tostring(err) end
  return true
end

---------------------------------------------------------------- UI

local original, read_err = read_file(STARTUP)
if not original then
  reaper.MB('Could not read __startup.lua:\n' .. tostring(read_err), TITLE, 0)
  return
end

local lines = split_lines(original)
local actions, by_id = load_actions()
local entries = parse(lines, by_id)

local in_startup = {}
for _, e in ipairs(entries) do
  if e.id then in_startup[e.id] = true end
end

local to_delete, selected, filter = {}, {}, ''
local visible_actions = actions

local ctx = ImGui.CreateContext(TITLE)
local clipper = ImGui.CreateListClipper(ctx)
ImGui.Attach(ctx, clipper)

local function apply_filter()
  local words = {}
  for w in filter:lower():gmatch('%S+') do words[#words + 1] = w end
  visible_actions = {}
  for _, a in ipairs(actions) do
    local match = true
    for _, w in ipairs(words) do
      if not a.search:find(w, 1, true) then match = false break end
    end
    if match then visible_actions[#visible_actions + 1] = a end
  end
end

local function draw_startup_table()
  local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_ScrollY
  if not ImGui.BeginTable(ctx, 'startup', 2, flags, 0, 180) then return end
  ImGui.TableSetupScrollFreeze(ctx, 0, 1)
  ImGui.TableSetupColumn(ctx, 'Startup package', ImGui.TableColumnFlags_WidthStretch)
  ImGui.TableSetupColumn(ctx, 'Delete', ImGui.TableColumnFlags_WidthFixed, 60)
  ImGui.TableHeadersRow(ctx)
  for i, e in ipairs(entries) do
    ImGui.TableNextRow(ctx)
    ImGui.TableNextColumn(ctx)
    ImGui.Text(ctx, e.name)
    ImGui.TableNextColumn(ctx)
    local _, checked = ImGui.Checkbox(ctx, '##del' .. i, to_delete[i] or false)
    to_delete[i] = checked
  end
  ImGui.EndTable(ctx)
end

local function draw_action_list()
  ImGui.Text(ctx, 'Action list (click to select or unselect)')
  ImGui.SetNextItemWidth(ctx, -1)
  local changed
  changed, filter = ImGui.InputTextWithHint(ctx, '##filter', 'Filter by name or ID', filter)
  if changed then apply_filter() end

  local flags = ImGui.TableFlags_Borders | ImGui.TableFlags_RowBg | ImGui.TableFlags_ScrollY
  -- negative height leaves room for the buttons below
  if not ImGui.BeginTable(ctx, 'actions', 1, flags, 0, -40) then return end
  ImGui.ListClipper_Begin(clipper, #visible_actions)
  while ImGui.ListClipper_Step(clipper) do
    local first, last = ImGui.ListClipper_GetDisplayRange(clipper)
    for row = first, last - 1 do
      local a = visible_actions[row + 1]
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      local label = a.name .. (in_startup[a.id] and '  [already in startup]' or '') .. '##' .. a.id
      if ImGui.Selectable(ctx, label, selected[a.id] or false) then
        selected[a.id] = not selected[a.id] or nil
      end
    end
  end
  ImGui.EndTable(ctx)
end

-- Returns true when the window should close
local function on_ok()
  -- don't add an action twice, unless its current line is being deleted
  local kept = {}
  for i, e in ipairs(entries) do
    if e.id and not to_delete[i] then kept[e.id] = true end
  end
  local add = {}
  for id in pairs(selected) do
    if not kept[id] then add[id] = true end
  end

  local ok, err = save(original, build(lines, entries, to_delete, actions, add))
  if not ok then reaper.MB(err, TITLE, 0) end
  return ok
end

local function loop()
  ImGui.SetNextWindowSize(ctx, 620, 600, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, TITLE, true, ImGui.WindowFlags_NoCollapse)
  if visible then
    draw_startup_table()
    if #entries == 0 then ImGui.TextDisabled(ctx, 'No startup entries found.') end
    ImGui.Spacing(ctx)
    draw_action_list()

    if ImGui.Button(ctx, 'OK', 90) and on_ok() then open = false end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Cancel', 90) then open = false end
    ImGui.SameLine(ctx)
    local count = 0
    for _ in pairs(selected) do count = count + 1 end
    ImGui.Text(ctx, count .. ' action(s) selected')
    ImGui.End(ctx)
  end
  if open then reaper.defer(loop) end
end

reaper.defer(loop)
