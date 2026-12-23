-- Pilot Logbook: background recorder (EdgeTX function script, color and B&W)
--
-- Start it with a Special or Global Function: switch ON -> Lua Script -> lgbook.
-- That switch only loads the script. Arming is detected as chosen on the Setup page
-- of the Pilot Logbook tool; the widget's START and STOP override it. Lua limits: see /SCRIPTS/LOGBOOK/common.lua.

local MIN_SECONDS = 10        -- shorter arms are treated as bench tests, not logged
local CHECKPOINT_TICKS = 3000 -- save progress every 30 s (1 tick = 10 ms)
local RESUME_SECONDS = 300    -- a restart shorter than this continues the same flight
local LINK_LOST_TICKS = 6000  -- telemetry gone this long ends the flight when it was lost

local HEADER = "Date,Start,Finish,Duration,Seconds,Type,Group,Model,Pilot\n"

local lib, ACTIVE
local settings
local memo = {}
local flight          -- flight in progress, nil when landed
local interrupted     -- flight found on the SD card after a restart
local firstRun, lastRun
local manual = false  -- started with the widget: runs until its STOP button
local ignoreArmed = false -- stopped with the widget: wait until really disarmed
local lastTick = 0    -- last moment we knew we were armed
local lastSave = 0

local function clockText()
  local t = getDateTime()
  return string.format("%02d:%02d:%02d", t.hour, t.min, t.sec),
         string.format("%d-%02d-%02d", t.year, t.mon, t.day)
end

local function row(fl)
  local s = (fl.ticks - fl.ticks % 100) / 100
  local h = (s - s % 3600) / 3600
  local m = (s % 3600 - s % 60) / 60
  return string.format("%s,%s,%s,%d:%02d:%02d,%d,%s,%s,%s,%s",
    fl.date, fl.start, fl.finish, h, m, s % 60, s, fl.kind, fl.group, fl.name, fl.pilot)
end

local function alarm()
  playTone(300, 600, 100, 0)
  playTone(300, 600, 100, 0)
end

-- Appending (rather than rewriting) means a power cut can only lose the newest line
local function checkpoint(mode)
  return lib.write(ACTIVE, getRtcTime() .. (manual and "m," or ",") .. row(flight) .. "\n", mode)
end

local function store(fl)
  if fl.ticks >= MIN_SECONDS * 100 then
    local text = row(fl) .. "\n"
    local f = io.open(lib.LOG, "r")
    if f then io.close(f) else text = HEADER .. text end
    if not lib.write(lib.LOG, text, "a") then
      alarm()
      return
    end
    playTone(900, 120, 40, 0)
    playTone(600, 160, 0, 0)
  end
  lib.write(ACTIVE, "")
end

local function begin(now)
  local name = lib.modelName()
  settings = lib.settings(name)
  local _, pilot = lib.pilots()
  local time, date = clockText()
  flight = { date = date, start = time, finish = time, ticks = 0, name = name,
             kind = settings.kind, group = settings.group, pilot = pilot }
  lastTick = now
  lastSave = now
  if not checkpoint("w") then
    alarm()                              -- SD card or LOGBOOK folder problem
  elseif settings.group == "" then
    playTone(400, 500, 0, 0)             -- low: no group set for this model
  else
    playTone(1200, 120, 80, 0)           -- one beep: real flight
    if settings.kind == "SIM" then playTone(1200, 120, 0, 0) end -- two beeps: sim
  end
end

local function advance(now)
  flight.ticks = flight.ticks + (now - lastTick)
  flight.finish = clockText()
  lastTick = now
end

local function init()
  local load = loadScript("/SCRIPTS/LOGBOOK/common.lua")
  if not load then
    alarm()                              -- LOGBOOK folder missing
    return
  end
  lib = load()
  ACTIVE = lib.DIR .. "active.txt"
  if setShmVar then setShmVar(lib.SHM_CMD, 0) end

  local last
  for line in string.gmatch(lib.read(ACTIVE), "([^\n]*)\n") do last = line end
  if not last then return end
  local rtc, byHand, date, start, finish, secs, kind, group, name, pilot = string.match(last,
    "^(%d+)(m?),([^,]*),([^,]*),([^,]*),[^,]*,(%d+),(%u+),([^,]*),([^,]*),?(.*)$")
  if rtc then
    interrupted = { rtc = tonumber(rtc), date = date, start = start, finish = finish,
                    ticks = tonumber(secs) * 100, kind = kind, group = group,
                    name = name, pilot = pilot }
    -- It was armed before the restart, so an unmarked flight mode means still armed
    if name == lib.modelName() then
      memo.seen = true
      manual = byHand == "m"
    end
  end
end

local function recover(now, armed)
  local fl = interrupted
  interrupted = nil
  local gap = getRtcTime() - fl.rtc
  if armed and gap >= 0 and gap <= RESUME_SECONDS and fl.name == lib.modelName() then
    flight = fl
    flight.ticks = flight.ticks + gap * 100
    lastTick = now
    lastSave = now
  else
    manual = false
    store(fl)
  end
end

local function finish()
  local done = flight
  flight = nil
  store(done)
end

-- Combines the widget's buttons with automatic arm detection
local function wantFlight()
  local armed = lib.armed(settings.arm, memo)
  local cmd = setShmVar and getShmVar(lib.SHM_CMD)
  if cmd == lib.CMD_START then
    manual, ignoreArmed = true, false
    setShmVar(lib.SHM_CMD, 0)
  elseif cmd == lib.CMD_STOP then
    manual, ignoreArmed = false, true
    setShmVar(lib.SHM_CMD, 0)
  end
  if armed == false then ignoreArmed = false end
  if manual then return true end
  if ignoreArmed then return false end
  return armed
end

local function publish(now)
  if not setShmVar then return end
  setShmVar(lib.SHM_BEAT, now)
  setShmVar(lib.SHM_TIME, flight and (flight.ticks - flight.ticks % 100) / 100 or -1)
end

local function update(now)
  if not firstRun then firstRun = now end
  -- A pause means a tool was open, where the settings may have been changed
  if not lastRun or now - lastRun > 100 then settings = lib.settings(lib.modelName()) end
  lastRun = now

  local armed = wantFlight()

  if interrupted then
    -- After a restart telemetry needs a moment to come back
    if armed == nil and now - firstRun < LINK_LOST_TICKS then return end
    recover(now, armed)
    if not flight then return end
  end

  if armed then
    if not flight then
      begin(now)
    elseif now - lastTick >= 100 then
      advance(now)
      if now - lastSave >= CHECKPOINT_TICKS then
        lastSave = now
        checkpoint("a")
      end
    end
  elseif flight then
    if armed == nil then
      if now - lastTick > LINK_LOST_TICKS then finish() end
    else
      -- After a long gap (tool open, link lost) the real landing time is unknown,
      -- so the flight ends at the last moment we knew it was armed.
      if now - lastTick <= 300 then advance(now) end
      finish()
    end
  end
end

local function tick()
  if not lib then return end
  local now = getTime()
  update(now)
  publish(now)
end

return { init = init, run = tick, background = tick }
