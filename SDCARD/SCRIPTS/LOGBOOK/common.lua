-- Pilot Logbook: code shared by the recorder (lgbook.lua), viewer and widget
--
-- Must run on Lua 5.2 (EdgeTX 2.9/2.10) and on Lua 5.3 with 32-bit floats (2.12):
-- no "//" operator, no table library, no string methods, integer-only clock math.

local DIR = "/SCRIPTS/LOGBOOK/"
local MODELS = DIR .. "models.csv"   -- model,group,FLIGHT|SIM,arm source
local PILOTS = DIR .. "pilots.txt"   -- one name per line, "*" marks who is flying

local lib = { DIR = DIR, LOG = DIR .. "logbook.csv" }

-- Shared memory between recorder and widget (color radios only)
lib.SHM_BEAT = 14    -- getTime() of the recorder's last run
lib.SHM_TIME = 15    -- seconds of the running flight, -1 when stopped
lib.SHM_CMD = 16     -- widget command; odd values so other scripts cannot trigger it
lib.CMD_START = 760131
lib.CMD_STOP = 760132

-- Text that is safe as one CSV field
function lib.clean(s)
  s = string.gsub(s, "[%c,\"]", " ")
  s = string.match(s, "^%s*(.-)%s*$")
  return s
end

function lib.modelName()
  local info = model.getInfo()
  local name = lib.clean(info.name or "")
  if name == "" then name = info.filename or "Unnamed" end
  return name
end

function lib.read(path)
  local f = io.open(path, "r")
  if not f then return "" end
  local all = ""
  while true do
    local chunk = io.read(f, 512)
    if not chunk or chunk == "" then break end
    all = all .. chunk
  end
  io.close(f)
  return all
end

function lib.write(path, text, mode)
  local f = io.open(path, mode or "w")
  if not f then return false end
  local ok = io.write(f, text)
  io.close(f)
  return ok and true or false
end

local ROW = "([^,\r\n]*),([^,\r\n]*),(%u+),?([^,\r\n]*)"

function lib.settings(name)
  local s = { group = "", kind = "FLIGHT", arm = "TELEM" }
  for n, g, k, a in string.gmatch(lib.read(MODELS), ROW) do
    if n == name then
      s.group, s.kind = g, k
      s.arm = a ~= "" and a or "TELEM"
    end
  end
  return s
end

function lib.saveSettings(name, s)
  local out = ""
  for n, g, k, a in string.gmatch(lib.read(MODELS), ROW) do
    if n ~= name then out = out .. n .. "," .. g .. "," .. k .. "," .. a .. "\n" end
  end
  return lib.write(MODELS, out .. name .. "," .. s.group .. "," .. s.kind .. "," .. s.arm .. "\n")
end

-- Returns the list of names and the name of who is flying ("" if nobody is selected)
function lib.pilots()
  local list, current = {}, ""
  for line in string.gmatch(lib.read(PILOTS), "[^\r\n]+") do
    local star, name = string.match(line, "^(%*?)(.*)$")
    name = string.sub(lib.clean(name), 1, 15)
    if name ~= "" then
      list[#list + 1] = name
      if star == "*" then current = name end
    end
  end
  return list, current
end

function lib.savePilots(list, current)
  local out = ""
  for i = 1, #list do
    out = out .. (list[i] == current and "*" or "") .. list[i] .. "\n"
  end
  return lib.write(PILOTS, out)
end

-- Arm state: true, false, or nil when unknown (no telemetry).
-- arm is "TELEM", "<source>:<value>" (for example "sf:1024"), or "MANUAL" for no
-- automatic detection (started and stopped with the widget only).
--
-- Flight controllers mark "disarmed" in the FM (flight mode) sensor: Betaflight ends
-- it with * ! or ?, INAV sends OK, WAIT or !ERR, ArduPilot adds * if RC_OPTIONS bit 12
-- is set. Some never send a mark, so "armed" is believed only after a mark was seen;
-- memo.seen remembers that between calls.
function lib.armed(arm, memo)
  if arm == "MANUAL" then return false end
  local source, value = string.match(arm, "^(.-):(%-?%d+)$")
  if source then return getValue(source) == tonumber(value) end

  local fm = getValue("FM")
  if type(fm) ~= "string" or fm == "" or fm == "!FS!" then return nil end
  if string.find(fm, "[%*!%?]$") or fm == "OK" or fm == "WAIT" or fm == "!ERR" then
    memo.seen = true
    return false
  end
  if memo.seen then return true end
  return nil
end

return lib
