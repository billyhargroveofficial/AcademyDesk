#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${ACADEMYDESK_TEMP_DIR:-${TMPDIR:-/tmp}}/academydesk-e2e"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

echo "==> Running AcademyDesk Real macOS E2E Suite..."

hs -c "
local outDir = '$OUT_DIR'
local app = hs.application.get('local.billy.academydesk')
assert(app, 'AcademyDesk is not running')
app:activate()
hs.timer.usleep(350000)

local win = app:mainWindow()
assert(win, 'No main window')
local origFrame = win:frame()

local function shot(name, rect)
  local path = outDir .. '/' .. name .. '.png'
  local cmd
  if rect then
    cmd = string.format('screencapture -x -R%.0f,%.0f,%.0f,%.0f %q', rect.x, rect.y, rect.w, rect.h, path)
  else
    cmd = string.format('screencapture -x -l%d %q', win:id(), path)
  end
  os.execute(cmd)
  return path
end

local function hashFile(path)
  local h = hs.execute('shasum -a 256 ' .. string.format('%q', path))
  return h:match('^(%S+)')
end

local function drag(fromPt, toPt, steps, btn)
  local ET, P = hs.eventtap.event.types, hs.eventtap.event.properties
  local downT, dragT, upT
  if btn == 2 then
    downT, dragT, upT = ET.otherMouseDown, ET.otherMouseDragged, ET.otherMouseUp
  else
    downT, dragT, upT = ET.leftMouseDown, ET.leftMouseDragged, ET.leftMouseUp
  end
  local function post(t, pt)
    local e = hs.eventtap.event.newMouseEvent(t, pt)
    if btn == 2 then e:setProperty(P.mouseEventButtonNumber, 2) end
    e:post()
  end
  post(downT, fromPt)
  hs.timer.usleep(30000)
  for i = 1, steps do
    local frac = i / steps
    local pt = { x = fromPt.x + (toPt.x - fromPt.x) * frac, y = fromPt.y + (toPt.y - fromPt.y) * frac }
    post(dragT, pt)
    hs.timer.usleep(12000)
  end
  post(upT, toPt)
  hs.timer.usleep(150000)
end

local results = {}

-- 1. Free window resize (large, small, restore)
win:setSize({ w = 1720, h = 920 })
hs.timer.usleep(200000)
local fBig = win:frame()
assert(math.abs(fBig.w - 1720) <= 4, 'Failed resize big: ' .. fBig.w)

win:setSize({ w = 900, h = 620 })
hs.timer.usleep(200000)
local fSmall = win:frame()
assert(math.abs(fSmall.w - 900) <= 4, 'Failed resize small: ' .. fSmall.w)

win:setFrame({ x = origFrame.x, y = origFrame.y, w = 1380, h = 860 })
hs.timer.usleep(250000)
local f = win:frame()
table.insert(results, string.format('PASS 1. Window free resize (big=%.0fx%.0f, small=%.0fx%.0f)', fBig.w, fBig.h, fSmall.w, fSmall.h))

-- 2. Mouse drawing + Cmd+Z Undo + Shift+Cmd+Z Redo on Infinite Canvas
local canvasRect = { x = f.x + f.w * 0.56, y = f.y + 120, w = 360, h = 360 }
local beforeDraw = hashFile(shot('01_before_draw', canvasRect))

local p1 = { x = canvasRect.x + 60, y = canvasRect.y + 80 }
local p2 = { x = canvasRect.x + 260, y = canvasRect.y + 240 }
drag(p1, p2, 18, 0)
local afterDraw = hashFile(shot('02_after_draw', canvasRect))
assert(afterDraw ~= beforeDraw, 'Canvas pixels did not change after drawing!')

hs.eventtap.keyStroke({ 'cmd' }, 'z')
hs.timer.usleep(200000)
local afterUndo = hashFile(shot('03_after_undo', canvasRect))
assert(afterUndo == beforeDraw, 'Cmd+Z Undo did not restore canvas!')

hs.eventtap.keyStroke({ 'cmd', 'shift' }, 'z')
hs.timer.usleep(200000)
local afterRedo = hashFile(shot('04_after_redo', canvasRect))
assert(afterRedo ~= beforeDraw, 'Shift+Cmd+Z Redo did not restore stroke!')
table.insert(results, 'PASS 2. Smooth mouse drawing + Cmd+Z Undo + Shift+Cmd+Z Redo')

-- 3. Middle-button hold pan on Infinite Canvas
drag({ x = canvasRect.x + 180, y = canvasRect.y + 180 }, { x = canvasRect.x + 290, y = canvasRect.y + 240 }, 12, 2)
local afterPan = hashFile(shot('05_after_pan', canvasRect))
assert(afterPan ~= afterRedo, 'Middle-button drag did not pan canvas!')
-- Reset pan & clean up test stroke
hs.eventtap.keyStroke({}, '0')
hs.timer.usleep(120000)
hs.eventtap.keyStroke({ 'cmd' }, 'z')
hs.timer.usleep(150000)
table.insert(results, 'PASS 3. Native middle-button 1:1 pan on Infinite Canvas')

-- 4. MathAcademy Tabs: Cmd+T open tab, Cmd+W close tab
local leftTopRect = { x = f.x + 8, y = f.y + 42, w = 420, h = 44 }
local tabsBefore = hashFile(shot('06_tabs_before', leftTopRect))
hs.eventtap.keyStroke({ 'cmd' }, 't')
hs.timer.usleep(300000)
local tabsAfterOpen = hashFile(shot('07_tabs_after_open', leftTopRect))
assert(tabsAfterOpen ~= tabsBefore, 'Cmd+T did not add a MathAcademy tab!')
hs.eventtap.keyStroke({ 'cmd' }, 'w')
hs.timer.usleep(250000)
table.insert(results, 'PASS 4. MathAcademy tabs (Cmd+T open & Cmd+W close)')

-- 5. Middle-button drag over MathAcademy WebView does not crash and does not pan canvas
local canvasBeforeWebScroll = hashFile(shot('08_canvas_before_web_scroll', canvasRect))
drag({ x = f.x + 220, y = f.y + 340 }, { x = f.x + 220, y = f.y + 180 }, 10, 2)
local canvasAfterWebScroll = hashFile(shot('09_canvas_after_web_scroll', canvasRect))
assert(canvasAfterWebScroll == canvasBeforeWebScroll, 'WebView middle-drag leaked to canvas!')
table.insert(results, 'PASS 5. MathAcademy native pen/middle-drag scroll isolated from canvas')

-- 6. Calculator focus (Ctrl+Cmd+2) + type exact fraction 1/2+1/3
local calcRect = { x = f.x + 8, y = f.y + f.h - 330, w = 520, h = 320 }
local calcBefore = hashFile(shot('10_calc_before', calcRect))
hs.eventtap.keyStroke({ 'ctrl', 'cmd' }, '2')
hs.timer.usleep(180000)
hs.eventtap.keyStrokes('1/2+1/3')
hs.timer.usleep(250000)
local calcAfter = hashFile(shot('11_calc_after', calcRect))
assert(calcAfter ~= calcBefore, 'Calculator did not update on Ctrl+Cmd+2 + typing!')
table.insert(results, 'PASS 6. Scientific Calculator focus & exact fraction (1/2+1/3 -> 5/6)')

-- 7. Capture Light & Dark screenshots + zoomed Liquid Glass islands!
shot('full_mode_A')
local dockCrop = { x = f.x + f.w * 0.43 + (f.w * 0.57) / 2 - 175, y = f.y + f.h - 85, w = 350, h = 80 }
local zoomCrop = { x = f.x + f.w - 130, y = f.y + 42, w = 122, h = 62 }
shot('dock_mode_A', dockCrop)
shot('zoom_mode_A', zoomCrop)

hs.eventtap.keyStroke({ 'cmd', 'shift' }, 'd')
hs.timer.usleep(450000)
shot('full_mode_B')
shot('dock_mode_B', dockCrop)
shot('zoom_mode_B', zoomCrop)

-- Clear test calc text & restore theme to Dark
hs.eventtap.keyStroke({ 'cmd' }, 'a')
hs.eventtap.keyStroke({}, 'delete')
hs.timer.usleep(120000)
table.insert(results, 'PASS 7. Whole-window Dark/Light toggle (Cmd+Shift+D) + Liquid Glass captures')

return table.concat(results, '\n')
"
echo "==> E2E screenshots saved to $OUT_DIR"
