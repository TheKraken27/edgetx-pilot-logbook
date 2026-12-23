# Pilot Logbook for EdgeTX radios

Logs every flight on the radio: date, start, finish, duration, UAS group (1-4),
real flight or simulator, model name and pilot. Written for color radios (TX16S, TX15)
and black-and-white ones (Boxer, Zorro, Pocket, TX12, MT12) on EdgeTX 2.9 or later.

## Tested on

| Radio | Firmware |
|---|---|
| RadioMaster TX16S (4-in-1 module) | EdgeTX 2.9.2 "Providence" |
| RadioMaster TX15 (ELRS) | EdgeTX 2.12.0 "Queen Anne's Revenge" |

Other radios and versions have only been tested in a mock radio. If you try one, please
open an issue to say how it went.

## Screenshots

These are previews with example data, drawn by running the scripts in a mock radio.
Fonts and colors on your radio will differ a little.

**Home screen widget** (color radios): small, stopped and logging

<img src="docs/images/widget_home_480x272.png" width="180" alt="Small home screen widget, green, showing 0:12:34, pilot Alex, logging">
<img src="docs/images/widget_start_480x272.png" width="320" alt="Full screen widget with a green START button and pilot, group and type selectors">
<img src="docs/images/widget_stop_480x272.png" width="320" alt="Full screen widget with a running timer and a red STOP button">

**Pilot Logbook tool** on a color radio

<img src="docs/images/totals_480x272.png" width="400" alt="Totals page: flight count and time per group and for sim">
<img src="docs/images/flights_480x272.png" width="400" alt="Flights page: date, start, finish, duration, group and model">
<img src="docs/images/pilots_480x272.png" width="400" alt="Pilots page: list of pilots, a star marks who is flying">
<img src="docs/images/setup_480x272.png" width="400" alt="Setup page: group, type, arm source and live arm state">

**The same tool** on a black-and-white radio

<img src="docs/images/bw_totals_128x64.png" width="260" alt="Totals page on a black-and-white screen">
<img src="docs/images/bw_flights_128x64.png" width="260" alt="Flights page on a black-and-white screen">
<img src="docs/images/bw_setup_128x64.png" width="260" alt="Setup page on a black-and-white screen">

## Install or update

1. Copy the `SCRIPTS` and `WIDGETS` folders from `SDCARD` onto the root of the radio's
   SD card and merge them with the ones already there. Replace files when asked. Your flights and
   settings are kept.
2. Check the radio's date and time. The log uses that clock.
3. Start the recorder. In **Global Functions** (radio settings) add:
   - **Switch:** ON
   - **Function:** Lua Script
   - **Value:** `lgbook`
   - **Repeat:** On
   - **Enable:** on

   This covers every model. If you added `lgbook` as a Special Function in a model
   before, delete it there, or each flight is logged twice.

## Widget (color radios)

A manual flight timer that needs no telemetry, arm switch or flight controller.

1. Long press the home screen, open the screen setup, choose a zone and pick **Logbook**.
   Use a normal zone: widgets in the top bar cannot go full screen.
2. On the home screen the widget shows the flight time and pilot. Green means logging.
3. Long press it and choose **Full screen** to get the START/STOP button and the
   pilot, group and type selectors. Tap them, or use the wheel and ENTER.
4. Tap the X, or press RTN, to go back. The timer keeps running.

START and STOP only control the log. **They do not arm or disarm the aircraft.**

They work on every model and take priority over automatic detection:

- A flight started with START runs until STOP, whatever the arm switch does.
- STOP also ends a flight that started automatically. The next one starts after the
  aircraft has been disarmed and armed again.
- Pilot, group and type are locked during a flight.
- If you forget STOP and turn the radio off, the flight ends at the last save.

To use the widget alone, set **Arm** to `Widget only` (see below).

On black-and-white radios, use a spare switch instead: set it up as in "Arm by switch",
and flip it when you take off and land.

## Set up each model

Open the tools page (SYS key), run **Pilot Logbook**, and go to **Setup**. ENTER
changes the selected line.

- **Group:** 1 to 4
- **Type:** Flight or Simulator
- **Arm:** how the radio knows you are armed (see below)
- **Now:** shows ARMED or Disarmed live, so you can check that it works

### Arm by switch

Works with any aircraft and with simulators.

1. Power off the aircraft. The switch really will arm it.
2. Select **Arm** and press ENTER.
3. Put the arm switch in its disarmed position and press ENTER.
4. Flip it to armed and leave it there for a second.

The line then shows the switch, for example `SF down`.

Any switch will do. If your arm channel is always on (for example to keep ELRS dynamic
power active), pick a spare switch and flip it when you take off and land.

This tracks the switch, not the aircraft: if the flight controller refuses to arm,
the time still counts.

### Arm by telemetry

This is the default. It uses the flight controller's own report through the `FM`
sensor (ELRS or Crossfire), so only real arming counts. Discover sensors on the
model's Telemetry page first.

- **Betaflight, INAV:** works as is, with telemetry enabled.
- **ArduPilot:** turn on bit 12 of `RC_OPTIONS` (add 4096 to its value).
- **PX4:** does not report arming. Use the switch.

`Now` should read Disarmed, then ARMED when you arm. If it says `No arm signal` while
disarmed, the flight controller does not report arming: use the switch. If it says
`No telemetry`, there is no link or no `FM` sensor.

### Widget only

Turns automatic detection off. Select **Arm**, press ENTER, then turn the wheel.

To go back to telemetry, select **Arm**, press ENTER, then a PAGE key.

## Pilots

On the **Pilots** page, choose **+ Add pilot** and spell the name with the wheel and
ENTER, or by tapping. `<` deletes a letter and `OK` saves.

- The `*` marks who is flying. Select another name and press ENTER to switch pilot, or
  use the widget.
  The choice stays until you change it, also after a restart.
- Press ENTER on the marked name to rename it. Clear the name to remove it. Flights
  already logged keep the old name.
- The pilot is recorded at arming, so switch pilots before the flight.
- On the **Totals** page, scroll to see each pilot or all pilots together.

## Sounds

| Sound | Meaning |
|---|---|
| One high beep on arming | Recording a real flight |
| Two high beeps on arming | Recording sim time |
| One low tone on arming | Recording, but this model has no group set |
| Two falling tones on disarming | Flight saved |
| Two long low tones | Could not write to the SD card, or `LOGBOOK` folder missing |

In the flight list, `G2` is a real Group 2 flight, `S2` is Group 2 sim time, and
`G?` or `S?` has no group.

## Good to know

- All armed time counts, including on the ground.
- Arming for less than 10 seconds is not logged. Change `MIN_SECONDS` in
  `lgbook.lua` to adjust.
- Progress is saved every 30 seconds. After a power loss, at most about 30 seconds
  of the flight is lost.
- With telemetry, losing the link for up to a minute does not end the flight. After
  that it ends at the moment the link was lost.
- EdgeTX pauses the recorder while any tool is open. Disarm before opening tools.
- Settings follow the model name. If you rename a model, set it up again.
- The log is `/SCRIPTS/LOGBOOK/logbook.csv`. It opens in Excel. To fix a wrong
  entry, edit that file on a computer and save it as CSV. Back it up now and then.
- A log started before pilots were added has no `Pilot` title above its last column.
  You can type it in on a computer.

## Tests

`pip install lupa pillow`, then `python tests/test_logbook.py`. This runs the scripts
in a mock radio, not real firmware. `python tests/screenshots.py` redraws the pictures above.

## License

[MIT](LICENSE)
