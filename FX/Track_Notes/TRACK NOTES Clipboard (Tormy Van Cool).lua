-- TRACK NOTES helper 1.2: links the system clipboard with the JSFX and opens web links.
-- Needs the SWS extension. Run it once per REAPER session; running it again restarts it.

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

local function loop()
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

