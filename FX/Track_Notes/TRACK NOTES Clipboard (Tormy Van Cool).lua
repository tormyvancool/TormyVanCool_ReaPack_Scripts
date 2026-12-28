-- TRACK NOTES helper 1.3: system clipboard, web links and an "N" badge on tracks with a note.
-- Needs the SWS extension, plus js_ReaScriptAPI for the badge. Run it once per REAPER session; running it again restarts it.

local BADGE = true             -- orange "N" left of the record button of tracks with a note (TCP); click it to open the note
local BADGE_SIZE = 18          -- badge diameter in pixels
local BADGE_BUTTON = "tcp.recarm"  -- the badge sits left of this, e.g. "tcp.fx" or "tcp.mute"
local BADGE_GAP = 2            -- pixels between badge and button; negative overlaps it

local MARK_NAMES = false       -- true also puts a mark in front of the track name
local MARK = "⚠ "              -- any text or symbol you like, for example "● " or "[N] -> "
-- without js_ReaScriptAPI there is no badge, so the names are marked instead
local use_badge = BADGE and reaper.JS_Composite ~= nil
local mark_names = MARK_NAMES or (BADGE and not use_badge)

-- marks used by earlier versions of this script
local OLD_MARKS = { "[N] -> ", "[N] → ", "[N] ", "⚠️ ", "⚠ " }

local function starts(text, prefix) return text:sub(1, #prefix) == prefix end

-- the name without the mark(s) this script added; applied = the mark it remembers
local function unmarked(name, applied)
  local list = { MARK, table.unpack(OLD_MARKS) }
  if applied ~= "1" then table.insert(list, 1, applied) end
  local again = true
  while again do
    again = false
    for _, m in ipairs(list) do
      if m ~= "" and starts(name, m) then name, again = name:sub(#m + 1), true break end
      if name == (m:gsub("%s+$", "")) then name, again = "", true break end
    end
  end
  return name
end

local MAX = 16000      -- same limit as in the JSFX
local SEQ = 20000      -- the JSFX bumps this slot every time you copy or cut

if not reaper.CF_GetClipboard then
  reaper.MB("Please install the SWS extension first (sws-extension.org).", "Track Notes clipboard", 0)
  return
end

-- running the action again restarts it; the button lights up while it runs
if reaper.set_action_options then reaper.set_action_options(1 | 2 | 4) end

reaper.gmem_attach("TrackNotesClip")
local windows = reaper.GetOS():match("Win") ~= nil
local last_seq = reaper.gmem_read(SEQ)
local last_clip = nil
local LINK_SEQ, LINK = 20001, 30000
local last_link = reaper.gmem_read(LINK_SEQ)

local function open_link()
  local bytes = {}
  for i = 1, math.min(math.floor(reaper.gmem_read(LINK)), 2000) do
    bytes[i] = string.char(math.floor(reaper.gmem_read(LINK + i)) & 255)
  end
  local url = table.concat(bytes)
  -- web addresses only: never files or programs
  if url:match('^https?://[^%s"<>]+$') then reaper.CF_ShellExecute(url) end
end

local function to_plugin(text)
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\t", "    ")
  local n = math.min(#text, MAX)
  -- do not cut a UTF-8 character in half
  while n > 0 and n < #text and (text:byte(n + 1) & 0xC0) == 0x80 do n = n - 1 end
  for i = 1, n do reaper.gmem_write(i, text:byte(i)) end
  reaper.gmem_write(0, n)
end

local function from_plugin()
  local bytes = {}
  for i = 1, math.floor(reaper.gmem_read(0)) do
    bytes[i] = string.char(math.floor(reaper.gmem_read(i)))
  end
  return table.concat(bytes)
end

-- true / false if the track has Track Notes with / without text, nil if unknown
local function note_state(track)
  local found = false
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, param = reaper.TrackFX_GetParamName(track, fx, 0)
    if param == "TrackNotes has note" then
      -- an offline plug-in cannot be read: leave the name as it is
      if reaper.TrackFX_GetOffline(track, fx) then return nil end
      if reaper.TrackFX_GetParam(track, fx, 0) > 0.5 then return true end
      found = true
    end
  end
  return false
end

local function update_marks()
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    local state = note_state(track)
    if not mark_names then state = false end
    -- we remember the mark we added, so a name typed by the user is never cut
    local _, ours = reaper.GetSetMediaTrackInfo_String(track, "P_EXT:TRACKNOTES_MARK", "", false)
    local _, name = reaper.GetSetMediaTrackInfo_String(track, "P_NAME", "", false)
    if state == true then
      if ours ~= "" or not starts(name, MARK) then
        local want = MARK .. (ours ~= "" and unmarked(name, ours) or name)
        if name ~= want then reaper.GetSetMediaTrackInfo_String(track, "P_NAME", want, true) end
        if ours ~= MARK then reaper.GetSetMediaTrackInfo_String(track, "P_EXT:TRACKNOTES_MARK", MARK, true) end
      end
    elseif state == false and ours ~= "" then
      reaper.GetSetMediaTrackInfo_String(track, "P_NAME", unmarked(name, ours), true)
      reaper.GetSetMediaTrackInfo_String(track, "P_EXT:TRACKNOTES_MARK", "", true)
    end
  end
end

-- the badge ---------------------------------------------------------------

local main = reaper.GetMainHwnd()
local arrange = reaper.JS_Window_FindChildByID(main, 1000)

-- walk across the screen at the height of a track until REAPER says "this is the
-- track panel", then take the window at that spot (no window names needed)
local function find_tcp()
  local _, left, _, right = reaper.JS_Window_GetRect(main)
  local _, ay = reaper.JS_Window_ClientToScreen(arrange, 0, 0)
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    local y = reaper.GetMediaTrackInfo_Value(track, "I_TCPY")
    local height = reaper.GetMediaTrackInfo_Value(track, "I_TCPH")
    if height > 0 and y >= 0 then
      local sy = math.floor(ay + y + height / 2)
      for x = left + 5, right - 5, 8 do
        local _, info = reaper.GetThingFromPoint(x, sy)
        if info:sub(1, 3) == "tcp" then return reaper.JS_Window_FromPoint(x, sy) end
      end
      break   -- one visible track is enough
    end
  end
end

local function new_bitmap()
  local bm = reaper.JS_LICE_CreateBitmap(true, BADGE_SIZE, BADGE_SIZE)
  reaper.JS_LICE_Clear(bm, 0)
  local c = (BADGE_SIZE - 1) / 2
  reaper.JS_LICE_FillCircle(bm, c, c, c, 0xFFFF8C00, 1, "COPY", true)
  local l, r, t, b = BADGE_SIZE * 0.3, BADGE_SIZE * 0.68, BADGE_SIZE * 0.25, BADGE_SIZE * 0.72
  for dx = 0, 1 do   -- two passes make the letter bold
    reaper.JS_LICE_Line(bm, l + dx, b, l + dx, t, 0xFFFFFFFF, 1, "COPY", true)
    reaper.JS_LICE_Line(bm, l + dx, t, r + dx, b, 0xFFFFFFFF, 1, "COPY", true)
    reaper.JS_LICE_Line(bm, r + dx, b, r + dx, t, 0xFFFFFFFF, 1, "COPY", true)
  end
  return bm
end

local badges = {}   -- per track: bitmap, position, cached button offset
local noted = {}
local next_check, tcp = 0, nil

local function hide(b)
  if b.shown then reaper.JS_Composite_Unlink(b.hwnd, b.bm, true) end
  b.shown = false
end

local function remove(track)
  hide(badges[track])
  reaper.JS_LICE_DestroyBitmap(badges[track].bm)
  badges[track] = nil
end

-- ask REAPER what lies under points of the track panel until we meet the button;
-- returns its left edge and vertical middle, relative to the panel's left and the track's top
local function find_button(track, ox, top, width, height)
  local function is_button(x, y)
    local tr, info = reaper.GetThingFromPoint(ox + x, top + y)
    return tr == track and info == BADGE_BUTTON
  end
  for y = 2, height - 1, 5 do
    for x = 2, width - 1, 6 do
      if is_button(x, y) then
        local first, last = y, y
        while first > 0 and is_button(x, first - 1) do first = first - 1 end
        while last + 1 < height and is_button(x, last + 1) do last = last + 1 end
        while x > 0 and is_button(x - 1, y) do x = x - 1 end
        return x, (first + last) // 2
      end
    end
  end
end

-- show the note's window, or close it if it is already open
local function toggle_note(track)
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local _, param = reaper.TrackFX_GetParamName(track, fx, 0)
    if param == "TrackNotes has note" and reaper.TrackFX_GetParam(track, fx, 0) > 0.5 then
      reaper.TrackFX_Show(track, fx, reaper.TrackFX_GetFloatingWindow(track, fx) and 2 or 3)
      return
    end
  end
end

local mouse_was_down, pressed = false, nil

-- the track whose badge is under the mouse, if any
local function badge_under_mouse()
  local mx, my = reaper.GetMousePosition()
  if reaper.JS_Window_FromPoint(mx, my) ~= tcp then return end
  local x, y = reaper.JS_Window_ScreenToClient(tcp, mx, my)
  for track, b in pairs(badges) do
    if b.shown and x >= b.x and x < b.x + BADGE_SIZE and y >= b.y and y < b.y + BADGE_SIZE then
      return track
    end
  end
end

-- a click = pressed and released on the same badge
local function check_click()
  local down = reaper.JS_Mouse_GetState(1) == 1
  if down and not mouse_was_down then
    pressed = badge_under_mouse()
  elseif not down and mouse_was_down and pressed then
    if badge_under_mouse() == pressed and reaper.ValidatePtr(pressed, "MediaTrack*") then
      toggle_note(pressed)
    end
    pressed = nil
  end
  mouse_was_down = down
end

local function update_badges()
  local now = reaper.time_precise()
  if not tcp or not reaper.JS_Window_IsWindow(tcp) or now >= next_check then
    next_check = now + 0.5
    if not tcp or not reaper.JS_Window_IsWindow(tcp) then tcp = find_tcp() end
    noted = {}
    for i = 0, reaper.CountTracks(0) - 1 do
      local track = reaper.GetTrack(0, i)
      if note_state(track) then noted[#noted + 1] = track end
    end
  end
  if not tcp then return end

  local ox, oy = reaper.JS_Window_ClientToScreen(tcp, 0, 0)
  local _, ay = reaper.JS_Window_ClientToScreen(arrange, 0, 0)
  local _, width, view = reaper.JS_Window_GetClientSize(tcp)
  local seen = {}

  for _, track in ipairs(noted) do
    if reaper.ValidatePtr(track, "MediaTrack*") then
      seen[track] = true
      local b = badges[track]
      if not b then b = { bm = new_bitmap(), retry = 0 } badges[track] = b end

      local height = reaper.GetMediaTrackInfo_Value(track, "I_TCPH")
      local top = ay + reaper.GetMediaTrackInfo_Value(track, "I_TCPY")
      local y = top - oy      -- track top inside the panel window
      local visible = height > 0 and reaper.IsTrackVisible(track, false)

      if visible and y >= 0 and y + height <= view then
        local key = width .. "x" .. height
        -- look again when the size changes, and now and then for theme changes
        if b.key ~= key or now >= b.retry then
          local bx, by = find_button(track, ox, top, width, height)
          if bx then
            b.bx, b.by, b.key, b.retry = bx, by, key, now + 3
          else
            if b.key ~= key then b.bx, b.by = nil, nil end
            b.key, b.retry = key, now + 3
          end
        end
      end

      local x, by
      if b.bx then
        x, by = b.bx - BADGE_SIZE - BADGE_GAP, y + b.by - BADGE_SIZE // 2
      else
        x, by = width - BADGE_SIZE - 2, y + 1      -- fallback: top right corner
      end
      x = math.floor(math.max(0, math.min(x, width - BADGE_SIZE)))
      by = math.floor(math.max(y, by))

      if visible and by >= 0 and by + BADGE_SIZE <= view then
        if not b.shown or b.hwnd ~= tcp or b.x ~= x or b.y ~= by then
          if b.shown and b.hwnd ~= tcp then hide(b) end
          local ok = reaper.JS_Composite(tcp, x, by, BADGE_SIZE, BADGE_SIZE, b.bm, 0, 0, BADGE_SIZE, BADGE_SIZE, true)
          b.shown, b.hwnd, b.x, b.y = ok == 1, tcp, x, by
        end
      else
        hide(b)
      end
    end
  end

  for track in pairs(badges) do
    if not seen[track] then remove(track) end
  end
  check_click()
end

reaper.atexit(function()
  for track in pairs(badges) do remove(track) end
end)

local next_mark = 0

local function loop()
  if reaper.time_precise() >= next_mark then
    next_mark = reaper.time_precise() + 0.5
    update_marks()
  end
  if use_badge then update_badges() end

  local link = reaper.gmem_read(LINK_SEQ)
  if link ~= last_link then
    last_link = link
    open_link()
  end
  local seq = reaper.gmem_read(SEQ)
  if seq ~= last_seq then
    -- copied inside Track Notes: send it to the system clipboard
    last_seq = seq
    local text = from_plugin()
    if windows then text = text:gsub("\n", "\r\n") end
    reaper.CF_SetClipboard(text)
    last_clip = reaper.CF_GetClipboard()
  else
    -- copied somewhere else: make it available to Track Notes
    local clip = reaper.CF_GetClipboard()
    if clip ~= last_clip then
      last_clip = clip
      to_plugin(clip)
    end
  end
  reaper.defer(loop)
end

loop()
