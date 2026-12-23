-- Pilot Logbook: home screen widget (color radios only)
--
-- Shows the running flight time and pilot. Full screen adds a START/STOP button and
-- pilot, group and type selectors (EdgeTX gives touches only to full screen widgets).
-- START and STOP control the log only, never the aircraft. The recorder (lgbook.lua)
-- does the timing and saving; this widget sends it commands through shared memory.
-- Lua limits: see the note at the top of /SCRIPTS/LOGBOOK/common.lua.

local lib
local GREEN, RED

local function reload(w)
  w.name = lib.modelName()
  w.settings = lib.settings(w.name)
  w.pilots, w.current = lib.pilots()
end

local function create(zone)
  if not lib then
    local load = loadScript("/SCRIPTS/LOGBOOK/common.lua")
    lib = load and load()
    GREEN, RED = lcd.RGB(0, 130, 60), lcd.RGB(190, 30, 30)
  end
  return { zone = zone, sel = 1, last = 0 }
end

-- Called on every refresh and background run
local function poll(w)
  local now = getTime()
  -- A pause means a tool was open, where names and settings may have been changed
  if not w.polled or now - w.polled > 100 then reload(w) end
  w.polled = now
  local age = now - getShmVar(lib.SHM_BEAT)
  w.alive = age >= 0 and age < 200
  local secs = w.alive and getShmVar(lib.SHM_TIME) or -1
  w.flying = secs >= 0
  if w.flying then w.last = secs end
end

-- drawing ------------------------------------------------------------------

-- Draws text centered in a box with the largest font that fits
local function center(x, y, width, height, text, color)
  local fonts = { XXLSIZE, DBLSIZE, MIDSIZE, 0, SMLSIZE }
  for i = 1, #fonts do
    local tw, th = lcd.sizeText(text, fonts[i])
    if tw <= width and th <= height or i == #fonts then
      lcd.drawText(x + math.max(0, math.floor((width - tw) / 2)),
        y + math.max(0, math.floor((height - th) / 2)), text, fonts[i] + color)
      return
    end
  end
end

local function hms(s)
  return string.format("%d:%02d:%02d", (s - s % 3600) / 3600,
    (s % 3600 - s % 60) / 60, s % 60)
end

local function pilotText(w)
  if w.current ~= "" then return w.current end
  return #w.pilots > 0 and "Select" or "No pilot"
end

local function typeText(w)
  return w.settings.kind == "SIM" and "Sim" or "Flight"
end

local function drawSmall(w)
  local W, H = w.zone.w, w.zone.h
  lcd.drawFilledRectangle(0, 0, W, H, w.flying and GREEN or COLOR_THEME_SECONDARY1)
  if not w.alive then
    center(2, 0, W - 4, H, "Log off", COLOR_THEME_PRIMARY2)
  elseif H < 60 then
    center(2, 0, W - 4, H, hms(w.flying and w.last or 0), COLOR_THEME_PRIMARY2)
  else
    local line = math.floor(H / 4)
    center(2, 0, W - 4, H - 2 * line, hms(w.last), COLOR_THEME_PRIMARY2)
    center(2, H - 2 * line, W - 4, line, pilotText(w), COLOR_THEME_PRIMARY2)
    center(2, H - line, W - 4, line, w.flying and "LOGGING" or "Stopped", COLOR_THEME_PRIMARY2)
  end
end

-- Full screen boxes: 1 = START/STOP, 2 = pilot, 3 = group, 4 = type, 5 = close
local function box(i)
  local W, H = LCD_W, LCD_H
  if i == 1 then
    return math.floor(W * 0.1), math.floor(H * 0.44), math.floor(W * 0.8), math.floor(H * 0.26)
  elseif i == 5 then
    local h = math.floor(H * 0.14)
    return W - 2 * h, 0, 2 * h, h
  end
  local bw = math.floor(W / 3)
  return (i - 2) * bw + 4, math.floor(H * 0.75), bw - 8, math.floor(H * 0.23)
end

local function drawFull(w)
  local W, H = LCD_W, LCD_H
  local head = math.floor(H * 0.14)
  lcd.drawFilledRectangle(0, 0, W, H, COLOR_THEME_SECONDARY3)
  lcd.drawFilledRectangle(0, 0, W, head, COLOR_THEME_SECONDARY1)
  lcd.drawText(8, math.floor(head / 6), w.name, COLOR_THEME_PRIMARY2)
  local x, y, bw, bh = box(5)
  center(x, y, bw, bh, "X", COLOR_THEME_PRIMARY2)

  if not w.alive then
    center(4, math.floor(H * 0.3), W - 8, math.floor(H * 0.12), "Recorder is not running", RED)
    center(4, math.floor(H * 0.45), W - 8, math.floor(H * 0.1), "Add a Global Function:", COLOR_THEME_PRIMARY1)
    center(4, math.floor(H * 0.56), W - 8, math.floor(H * 0.1), "ON, Lua Script, lgbook", COLOR_THEME_PRIMARY1)
    return
  end

  center(4, head, W - 8, math.floor(H * 0.2), hms(w.last), COLOR_THEME_PRIMARY1)
  center(4, math.floor(H * 0.34), W - 8, math.floor(H * 0.09),
    "Log only, does not arm the aircraft", COLOR_THEME_PRIMARY1)

  local group = w.settings.group
  local labels = { w.flying and "STOP" or "START", "Pilot", "Group", "Type" }
  local values = { "", pilotText(w), group ~= "" and group or "Not set", typeText(w) }
  for i = 1, 4 do
    x, y, bw, bh = box(i)
    if i == w.sel then -- frame around the selected box
      lcd.drawFilledRectangle(x - 4, y - 4, bw + 8, bh + 8, COLOR_THEME_FOCUS)
    end
    if i == 1 then
      lcd.drawFilledRectangle(x, y, bw, bh, w.flying and RED or GREEN)
      center(x, y, bw, bh, labels[1], COLOR_THEME_PRIMARY2)
    else
      -- locked while flying: these are written to the log at the start of a flight
      lcd.drawFilledRectangle(x, y, bw, bh, w.flying and COLOR_THEME_SECONDARY3 or COLOR_THEME_PRIMARY2)
      local half = math.floor(bh / 2)
      center(x + 2, y, bw - 4, half, labels[i], COLOR_THEME_SECONDARY1)
      center(x + 2, y + half, bw - 4, half, values[i], COLOR_THEME_PRIMARY1)
    end
  end
end

-- input --------------------------------------------------------------------

local function press(w, i)
  if i == 5 then
    if lcd.exitFullScreen then lcd.exitFullScreen() end
  elseif not w.alive then
    return
  elseif i == 1 then
    setShmVar(lib.SHM_CMD, w.flying and lib.CMD_STOP or lib.CMD_START)
  elseif w.flying then
    return
  elseif i == 2 then
    if #w.pilots == 0 then return end
    local nextPilot = 1
    for n = 1, #w.pilots do
      if w.pilots[n] == w.current then nextPilot = n % #w.pilots + 1 end
    end
    w.current = w.pilots[nextPilot]
    lib.savePilots(w.pilots, w.current)
  else
    if i == 3 then
      w.settings.group = string.format("%d", (tonumber(w.settings.group) or 0) % 4 + 1)
    else
      w.settings.kind = w.settings.kind == "SIM" and "FLIGHT" or "SIM"
    end
    lib.saveSettings(w.name, w.settings)
  end
end

local function handle(w, event, touch)
  if event == EVT_VIRTUAL_NEXT then w.sel = w.sel % 4 + 1
  elseif event == EVT_VIRTUAL_PREV then w.sel = (w.sel - 2) % 4 + 1
  elseif event == EVT_VIRTUAL_ENTER then press(w, w.sel)
  elseif event == EVT_VIRTUAL_EXIT then press(w, 5)
  elseif touch and event == EVT_TOUCH_TAP then
    for i = 1, 5 do
      local x, y, bw, bh = box(i)
      if touch.x >= x and touch.x < x + bw and touch.y >= y and touch.y < y + bh then
        if i < 5 then w.sel = i end
        press(w, i)
        return
      end
    end
  end
end

local function refresh(w, event, touch)
  if not lib then
    lcd.drawText(2, 2, "LOGBOOK folder missing", SMLSIZE + COLOR_THEME_PRIMARY1)
    return
  end
  if event and not w.full then
    w.sel = 1
    w.polled = nil                 -- just opened: another widget may have changed things
  end
  w.full = event ~= nil
  poll(w)
  if event then
    if event ~= 0 then handle(w, event, touch) end
    drawFull(w)
  else
    drawSmall(w)
  end
end

local function background(w)
  if lib then poll(w) end
end

return { name = "Logbook", options = {}, create = create, update = function() end,
         refresh = refresh, background = background }
