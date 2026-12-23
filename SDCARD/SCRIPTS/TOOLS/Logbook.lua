-- TNS|Pilot Logbook|TNE
-- Pilot Logbook: viewer and setup (EdgeTX tool, color and B&W)
-- Page keys or header taps change page, wheel or +/- scrolls, ENTER selects, EXIT leaves.
-- Lua limits: see the note at the top of /SCRIPTS/LOGBOOK/common.lua.

local lib
local STEP = 16               -- remember the file position of every 16th flight

local COLOR = lcd.sizeText ~= nil
local W, H = LCD_W, LCD_H
local TABS = { "Totals", "Flights", "Pilots", "Setup" }

local page = 1
local sel = 1
local top = 1
local detail

-- log scan state
local file, rest, restPos
local loading = true
local count = 0
local anchors = {}
local ALL = "All pilots"
local totals = { [ALL] = {} } -- totals[pilot][FLIGHT, SIM, 1-4 or ?]
local views = { ALL }         -- pilots that can be shown on the Totals page
local view = 1

-- cached rows of the flight list
local cache = {}
local cacheKey

local name, settings
local pilots, current
local saveFailed = false
local memo = {}               -- for lib.armed

local capture                 -- waiting for the arm switch to be flipped
local edit                    -- pilot name editor
local KEYS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 -<!" -- "<" deletes, "!" is OK
local COLS = 10
local SWITCHES = { "sa", "sb", "sc", "sd", "se", "sf", "sg", "sh", "si", "sj",
                   "SW1", "SW2", "SW3", "SW4", "SW5", "SW6" }

local textH, rowH, headH, rows

local function parse(line)
  local d, s, f, dur, secs, k, g, n, p = string.match(line,
    "^([^,]*),([^,]*),([^,]*),([^,]*),(%d+),(%u+),([^,]*),([^,\r]*),?([^\r]*)")
  if not d then return nil end
  return { date = d, start = s, finish = f, dur = dur, secs = tonumber(secs),
           kind = k, group = g, name = n, pilot = p }
end

local function hms(s)
  return string.format("%d:%02d:%02d", (s - s % 3600) / 3600,
    (s % 3600 - s % 60) / 60, s % 60)
end

local function pilotLabel(p)
  return p ~= "" and p or "No pilot"
end

local function addView(p)
  if not totals[p] then
    totals[p] = {}
    views[#views + 1] = p
  end
end

local function addTotal(who, key, secs)
  local t = totals[who][key]
  if not t then
    t = { n = 0, secs = 0 }
    totals[who][key] = t
  end
  t.n = t.n + 1
  t.secs = t.secs + secs
end

local function addFlight(r)
  local who = pilotLabel(r.pilot)
  addView(who)
  local key = r.kind == "SIM" and "SIM" or "FLIGHT"
  local group = string.match(r.group, "^[1-4]$") or "?"
  addTotal(ALL, key, r.secs)
  addTotal(who, key, r.secs)
  if key == "FLIGHT" then
    addTotal(ALL, group, r.secs)
    addTotal(who, group, r.secs)
  end
end

-- Reads one block per call so a long log never stalls the radio
local function scan()
  local chunk = file and io.read(file, 512)
  if not chunk or chunk == "" then
    if file then io.close(file) end
    file = nil
    rest = nil
    loading = false
    return
  end
  rest = rest .. chunk
  while true do
    local nl = string.find(rest, "\n", 1, true)
    if not nl then break end
    local r = parse(string.sub(rest, 1, nl - 1))
    if r then
      if count % STEP == 0 then anchors[count / STEP + 1] = restPos end
      count = count + 1
      addFlight(r)
    end
    rest = string.sub(rest, nl + 1)
    restPos = restPos + nl
  end
end

-- Loads flights lo..hi (1 = oldest) into the cache
local function fetch(lo, hi)
  local key = lo .. "-" .. hi
  if key == cacheKey then return end
  cacheKey = key
  cache = {}
  local f = io.open(lib.LOG, "r")
  if not f then return end
  local block = (lo - 1 - (lo - 1) % STEP) / STEP
  io.seek(f, anchors[block + 1])
  local idx = block * STEP
  local buf = ""
  while idx < hi do
    local chunk = io.read(f, 512)
    if not chunk or chunk == "" then break end
    buf = buf .. chunk
    while idx < hi do
      local nl = string.find(buf, "\n", 1, true)
      if not nl then break end
      local r = parse(string.sub(buf, 1, nl - 1))
      if r then
        idx = idx + 1
        if idx >= lo then cache[idx] = r end
      end
      buf = string.sub(buf, nl + 1)
    end
  end
  io.close(f)
end

local function init()
  local load = loadScript("/SCRIPTS/LOGBOOK/common.lua")
  if load then
    lib = load()
    name = lib.modelName()
    settings = lib.settings(name)
    pilots, current = lib.pilots()
    if current ~= "" then
      addView(current)
      view = #views
    end
  end

  if COLOR then
    local _, h = lcd.sizeText("0")
    textH = h
    headH = h + 16
    rowH = math.min(h + 12, math.floor((H - headH) / 8)) -- 8 rows must fit
  else
    textH, headH, rowH = 8, 8, 8
  end
  rows = math.floor((H - headH) / rowH)

  rest, restPos = "", 0
  file = lib and io.open(lib.LOG, "r")
end

-- drawing ------------------------------------------------------------------

local function rowY(i)
  return headH + (i - 1) * rowH
end

-- Highlights row i if selected; returns text y and text flags
local function beginRow(i, selected)
  local y = rowY(i)
  if COLOR then
    local ty = y + math.floor((rowH - textH) / 2)
    if selected then
      lcd.drawFilledRectangle(0, y, W, rowH, COLOR_THEME_FOCUS)
      return ty, COLOR_THEME_PRIMARY2
    end
    return ty, COLOR_THEME_PRIMARY1
  end
  return y, selected and INVERS or 0
end

local function header()
  if COLOR then
    lcd.clear(COLOR_THEME_SECONDARY3)
    lcd.drawFilledRectangle(0, 0, W, headH, COLOR_THEME_SECONDARY1)
    local tw = math.floor(W / 4)
    for i = 1, 4 do
      if i == page then
        lcd.drawFilledRectangle((i - 1) * tw, 0, tw, headH, COLOR_THEME_FOCUS)
      end
      lcd.drawText((i - 1) * tw + 8, 8, TABS[i], COLOR_THEME_PRIMARY2)
    end
  else
    lcd.clear()
    lcd.drawFilledRectangle(0, 0, W, 8)
    lcd.drawText(1, 0, page == 1 and views[view] or TABS[page], INVERS)
    lcd.drawText(W - 19, 0, page .. "/4", INVERS)
  end
end

local function message(a, b)
  local y, flags = beginRow(2, false)
  lcd.drawText(COLOR and 12 or 1, y, a, flags)
  if b then
    y, flags = beginRow(3, false)
    lcd.drawText(COLOR and 12 or 1, y, b, flags)
  end
end

local function pair(i, label, value, selected)
  local y, flags = beginRow(i, selected)
  lcd.drawText(COLOR and 12 or 1, y, label, flags)
  lcd.drawText(math.floor(W * 0.3), y, value, flags)
end

local function drawTotals()
  local shown = totals[views[view]]
  local lines = { "FLIGHT", "1", "2", "3", "4" }
  if shown["?"] then lines[6] = "?" end
  lines[#lines + 1] = "SIM"
  local first = 0
  if COLOR then                      -- B&W shows the pilot in the title bar
    pair(1, "Pilot", views[view], true)
    first = 1
  end
  for i = 1, #lines do
    local key = lines[i]
    local t = shown[key]
    local label = "Group " .. key
    if key == "FLIGHT" then label = "Flight"
    elseif key == "SIM" then label = "Sim"
    elseif key == "?" then label = "No group" end
    local y, flags = beginRow(first + i, false)
    lcd.drawText(COLOR and 12 or 1, y, label, flags)
    lcd.drawText(math.floor(W * 0.42), y, "x" .. (t and t.n or 0), flags)
    local time = hms(t and t.secs or 0)
    if W <= 128 and #time > 7 then time = string.sub(time, 1, -4) end -- drop seconds
    lcd.drawText(math.floor(W * 0.66), y, time, flags)
  end
end

local function tag(r)
  local g = r.group ~= "" and r.group or "?"
  return (r.kind == "SIM" and "S" or "G") .. g
end

local function drawFlights()
  if count == 0 then
    message("No flights yet")
    return
  end
  if sel < top then top = sel end
  if sel >= top + rows then top = sel - rows + 1 end
  -- screen position 1 is the newest flight, which is the last one in the file
  local bottom = math.min(top + rows - 1, count)
  fetch(count - bottom + 1, count - top + 1)
  for pos = top, bottom do
    local r = cache[count - pos + 1]
    local y, flags = beginRow(pos - top + 1, pos == sel)
    if r then
      local from, to = string.sub(r.start, 1, 5), string.sub(r.finish, 1, 5)
      if COLOR then
        lcd.drawText(math.floor(W * 0.01), y, r.date, flags)
        lcd.drawText(math.floor(W * 0.23), y, from, flags)
        lcd.drawText(math.floor(W * 0.34), y, to, flags)
        lcd.drawText(math.floor(W * 0.45), y, r.dur, flags)
        lcd.drawText(math.floor(W * 0.60), y, tag(r), flags)
        lcd.drawText(math.floor(W * 0.68), y, r.name, flags)
      else
        local mo, da = string.match(r.date, "^%d+%-(%d+)%-(%d+)")
        local date = mo and (mo .. "/" .. da) or string.sub(r.date, 1, 5)
        lcd.drawText(1, y, date .. " " .. from .. "-" .. to .. " " .. tag(r), flags)
      end
    end
  end
end

local function drawDetail()
  local r = detail
  pair(1, "Date", r.date)
  pair(2, "Start", r.start)
  pair(3, "Finish", r.finish)
  pair(4, "Time", r.dur)
  pair(5, "Type", (r.kind == "SIM" and "Sim" or "Flight") ..
    " G" .. (r.group ~= "" and r.group or "?"))
  pair(6, "Model", r.name)
  pair(7, "Pilot", pilotLabel(r.pilot))
end

local function drawPilots()
  local total = #pilots + 1
  if sel < top then top = sel end
  if sel >= top + rows then top = sel - rows + 1 end
  for pos = top, math.min(top + rows - 1, total) do
    local y, flags = beginRow(pos - top + 1, pos == sel)
    local p = pilots[pos]
    local text = "+ Add pilot"
    if p then text = (p == current and "* " or "  ") .. p end
    lcd.drawText(COLOR and 12 or 1, y, text, flags)
  end
end

local function gridBox()
  local y = headH + 2 * rowH
  if not COLOR then return 4, y, 12, 9 end
  return 0, y, math.floor(W / COLS), math.floor((H - y) / 4)
end

local function drawEditor()
  pair(1, "Name", edit.text .. (#edit.text < 15 and "_" or ""))
  local gx, gy, cw, ch = gridBox()
  for i = 1, #KEYS do
    local x = gx + (i - 1) % COLS * cw
    local y = gy + math.floor((i - 1) / COLS) * ch
    local c = string.sub(KEYS, i, i)
    if c == " " then c = "_" elseif c == "!" then c = "OK" end
    if COLOR then
      local flags = COLOR_THEME_PRIMARY1
      if i == edit.key then
        lcd.drawFilledRectangle(x, y, cw, ch, COLOR_THEME_FOCUS)
        flags = COLOR_THEME_PRIMARY2
      end
      lcd.drawText(x + math.floor(cw / 4), y + math.floor((ch - textH) / 2), c, flags)
    else
      lcd.drawText(x, y, c, i == edit.key and INVERS or 0)
    end
  end
end

local function armLabel()
  if settings.arm == "MANUAL" then return "Widget only" end
  local source, value = string.match(settings.arm, "^(.-):(%-?%d+)$")
  if not source then return "Telemetry" end
  local v = tonumber(value)
  local pos = v < 0 and "up" or v > 0 and "down" or "middle"
  return string.upper(source) .. " " .. pos
end

local function drawCapture()
  local lines = { "Power off aircraft!", "Set switch DISARMED,", "press ENTER.",
                  "", "PAGE: use telemetry", "EXIT: cancel" }
  if COLOR then lines[7] = "Wheel: widget only" end
  if capture.base then
    lines[2], lines[3] = "Now flip the switch", "to ARMED."
  end
  for i = 1, #lines do
    local y, flags = beginRow(i, false)
    lcd.drawText(COLOR and 12 or 1, y, lines[i], flags)
  end
end

local function drawSetup()
  pair(1, "Model", name)
  pair(2, "Group", settings.group ~= "" and settings.group or "Not set", sel == 1)
  pair(3, "Type", settings.kind == "SIM" and "Simulator" or "Flight", sel == 2)
  pair(4, "Arm", armLabel(), sel == 3)
  local armed = lib.armed(settings.arm, memo)
  local state = armed and "ARMED" or "Disarmed"
  if settings.arm == "MANUAL" then
    state = "Use the widget"
  elseif armed == nil then
    -- A flight mode that never carries a disarmed mark cannot tell us anything
    state = type(getValue("FM")) == "string" and "No arm signal" or "No telemetry"
  end
  pair(5, "Now", state)
  local t = getDateTime()
  pair(6, "Clock", string.format("%02d/%02d %02d:%02d", t.mon, t.day, t.hour, t.min))
  if saveFailed then
    pair(7, "ERROR", "Not saved")
  elseif t.year < 2024 then
    pair(7, "CHECK", "Set radio date")
  end
end

-- input --------------------------------------------------------------------

local function goPage(p)
  page = (p - 1) % #TABS + 1
  sel, top, detail = 1, 1, nil
end

local function move(d)
  if page == 1 then
    view = (view - 1 + (d > 0 and 1 or -1)) % #views + 1
    return
  end
  if detail or page == 2 and loading then return end
  local max = page == 2 and count or page == 3 and #pilots + 1 or 3
  sel = math.max(1, math.min(max, sel + d))
end

local function savePilots()
  saveFailed = not lib.savePilots(pilots, current)
  -- show the new pilot's totals first
  if current ~= "" then
    addView(current)
    for i = 1, #views do
      if views[i] == current then view = i end
    end
  end
end

-- Replaces entry edit.index: an empty name removes it, an existing one is reused
local function finishEdit()
  local new = lib.clean(edit.text)
  local index = edit.index
  edit = nil
  local list = {}
  for i = 1, #pilots do
    if i == index then
      if new ~= "" then list[#list + 1] = new end
    elseif pilots[i] ~= new then
      list[#list + 1] = pilots[i]
    end
  end
  if index > #pilots then
    if new == "" then return end
    list[#list + 1] = new
  end
  pilots = list
  current = new
  sel = 1
  savePilots()
end

local function editKey()
  local c = string.sub(KEYS, edit.key, edit.key)
  if c == "!" then
    finishEdit()
  elseif c == "<" then
    edit.text = string.sub(edit.text, 1, -2)
  elseif #edit.text < 15 then
    -- capital at the start of each word, lower case after it
    if string.find(edit.text, "%w$") then c = string.lower(c) end
    edit.text = edit.text .. c
  end
end

local function saveSettings()
  saveFailed = not lib.saveSettings(name, settings)
end

local function setArm(arm)
  settings.arm = arm
  capture = nil
  memo = {}
  saveSettings()
end

local function snapshot()
  local base = {}
  for i = 1, #SWITCHES do
    if getFieldInfo(SWITCHES[i]) then base[i] = getValue(SWITCHES[i]) end
  end
  return base
end

-- Accepts the first switch that moves and then holds still, so a 3-position
-- switch passing through the middle is not mistaken for its end position
local function watchSwitches()
  if not capture.base then return end
  local now = getTime()
  if capture.switch then
    local v = getValue(SWITCHES[capture.switch])
    if v == capture.base[capture.switch] then
      capture.switch = nil
    elseif v ~= capture.value then
      capture.value, capture.since = v, now
    elseif now - capture.since >= 50 then
      setArm(string.format("%s:%d", SWITCHES[capture.switch], v))
    end
    return
  end
  for i = 1, #SWITCHES do
    if capture.base[i] then
      local v = getValue(SWITCHES[i])
      if v ~= capture.base[i] then
        capture.switch, capture.value, capture.since = i, v, now
        return
      end
    end
  end
end

local function enter()
  if page == 2 then
    if detail then
      detail = nil
    elseif not loading then
      detail = cache[count - sel + 1]
    end
  elseif page == 3 then
    local p = pilots[sel]
    if p and p ~= current then
      current = p
      savePilots()
    else                             -- "Add pilot", or change who is flying now
      edit = { index = sel, text = p or "", key = 1 }
    end
  elseif page == 4 then
    if sel == 1 then
      settings.group = string.format("%d", (tonumber(settings.group) or 0) % 4 + 1)
      saveSettings()
    elseif sel == 2 then
      settings.kind = settings.kind == "SIM" and "FLIGHT" or "SIM"
      saveSettings()
    else
      capture = {}
    end
  end
end

local function tap(x, y)
  if y < headH then
    goPage(math.min(#TABS, math.floor(x / (W / #TABS)) + 1))
    return
  end
  local i = math.floor((y - headH) / rowH) + 1
  if page == 1 then
    move(1)
  elseif page == 2 then
    if detail then
      detail = nil
    elseif i <= rows and top + i - 1 <= count then
      sel = top + i - 1
      enter()
    end
  elseif page == 3 and i <= rows and top + i - 1 <= #pilots + 1 then
    sel = top + i - 1
    enter()
  elseif page == 4 and i >= 2 and i <= 4 then
    sel = i - 1
    enter()
  end
end

local function handleEditor(event, touch)
  local last = #KEYS
  local step = 0
  if event == EVT_VIRTUAL_EXIT then edit = nil
  elseif event == EVT_VIRTUAL_ENTER then editKey()
  elseif event == EVT_VIRTUAL_NEXT or event == EVT_VIRTUAL_NEXT_REPT then step = 1
  elseif event == EVT_VIRTUAL_PREV or event == EVT_VIRTUAL_PREV_REPT then step = -1
  elseif event == EVT_VIRTUAL_NEXT_PAGE then step = COLS
  elseif event == EVT_VIRTUAL_PREV_PAGE then step = -COLS
  elseif touch and event == EVT_TOUCH_TAP then
    local gx, gy, cw, ch = gridBox()
    local col = math.floor((touch.x - gx) / cw)
    local line = math.floor((touch.y - gy) / ch)
    if col >= 0 and col < COLS and line >= 0 and line < last / COLS then
      edit.key = line * COLS + col + 1
      editKey()
    end
  end
  if step ~= 0 then edit.key = (edit.key - 1 + step) % last + 1 end
end

local function handleCapture(event, touch)
  if event == EVT_VIRTUAL_EXIT then
    capture = nil
  elseif event == EVT_VIRTUAL_NEXT_PAGE or event == EVT_VIRTUAL_PREV_PAGE then
    setArm("TELEM")
  elseif COLOR and (event == EVT_VIRTUAL_NEXT or event == EVT_VIRTUAL_PREV) then
    setArm("MANUAL")
  elseif not capture.base and
         (event == EVT_VIRTUAL_ENTER or touch and event == EVT_TOUCH_TAP) then
    capture.base = snapshot()
  end
end

local function handle(event, touch)
  if edit then handleEditor(event, touch)
  elseif capture then handleCapture(event, touch)
  elseif event == EVT_VIRTUAL_EXIT then
    if not detail then return true end
    detail = nil
  elseif event == EVT_VIRTUAL_NEXT_PAGE then goPage(page + 1)
  elseif event == EVT_VIRTUAL_PREV_PAGE then goPage(page - 1)
  elseif event == EVT_VIRTUAL_NEXT or event == EVT_VIRTUAL_NEXT_REPT then move(1)
  elseif event == EVT_VIRTUAL_PREV or event == EVT_VIRTUAL_PREV_REPT then move(-1)
  elseif event == EVT_VIRTUAL_ENTER then enter()
  elseif touch and event == EVT_TOUCH_TAP then tap(touch.x, touch.y)
  elseif touch and event == EVT_TOUCH_SLIDE then
    if touch.swipeUp then move(rows) elseif touch.swipeDown then move(-rows) end
  end
  return false
end

local function run(event, touch)
  if not lib then
    header()
    message("LOGBOOK folder", "missing on SD card")
    return event == EVT_VIRTUAL_EXIT and 1 or 0
  end
  if event and event ~= 0 and handle(event, touch) then
    if file then io.close(file) end
    return 1
  end
  if loading then scan() end
  if capture then watchSwitches() end
  header()
  if edit then drawEditor()
  elseif capture then drawCapture()
  elseif page == 4 then drawSetup()
  elseif page == 3 then drawPilots()
  elseif loading then message("Loading...", count .. " flights")
  elseif page == 1 then drawTotals()
  elseif detail then drawDetail()
  else drawFlights() end
  return 0
end

return { init = init, run = run }
