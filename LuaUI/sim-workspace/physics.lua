-- Draw Cat 最小物理手感验证（纯 Lua 2D 物理，无引擎物理）
-- 参考：技术文档/DrawCat物理参数与手感还原.md
-- 玩法循环：在画布任意位置按住拖动 → 松开后猫按画线延长/形变窜出 → 稍停 → 快速收缩回弹。
-- 地图：一条无限长平面（地面 + 滚动刻度桩）。

-- ===== 1. 序列化参数（来自 Unity Addressables 提取） =====
local GRAVITY                    = 9.81
local CAT_GRAVITY_SCALE          = 1.7
local BODY_COUNT                 = 4
local SEGMENT_LENGTH             = 0.5    -- 基础段长（世界单位）
local BODY_RADIUS                = 0.28   -- 猫段圆半径（世界单位）
local BODY_MASS                  = 0.25   -- 猫身 mass 0.15~0.4

local DEFAULT_MOVE_SPEED         = 3.0    -- 默认移动速度（m/s）
local DRAW_MOVE_SPEED            = 8.0    -- 绘制延长移动速度（m/s）
local SHORTEN_MOVE_SPEED         = 20.0   -- 收缩速度（m/s）
local LONG_DRAW_NORMAL_DURATION  = 0.5
local LONG_DRAW_TIME_COMPRESSION = 1.1
local DRAW_MOVE_EASE_STRENGTH    = 1.0
local DRAW_MOVE_EASE_DURATION    = 0.3
local ANGLE_RETURN               = 2.0    -- 朝向回正倍率
local SPLINE_OFFSET              = 0.1    -- 样条平滑偏移
local COYOTE_TIME                = 0.15   -- 土狼时间（s）
local MAX_VELOCITY_CHANGE        = 5.0    -- 每步最大速度变化

local SQUASH_AMOUNT_X            = 0.15
local SQUASH_AMOUNT_Y            = 0.20
local SQUASH_DURATION            = 0.35
local SQUASH_FREQUENCY           = 18.0

-- ===== 2. 渲染与场景常量（模拟器专用，单位：px） =====
local CANVAS_W                   = 1600
local CANVAS_H                   = 900
local PPU                        = 80     -- 1 世界单位 = 80px
local GROUND_SCREEN_Y            = -200   -- 地面 Y = 0 对应的屏幕中心偏移
local GROUND_HEIGHT              = 220    -- 地面块厚度
local CAT_SCREEN_OFFSET_X        = -240   -- 猫质心在屏幕上的默认 X 偏移

-- 模板 GUID（必须与 build-drawcat-save.mjs 一致）
local TPL_BODY_HEAD              = 1073742101
local TPL_BODY_SEG               = 1073742102
local TPL_BODY_TAIL              = 1073742103
local TPL_LINK                   = 1073742104
local TPL_GROUND_BAR             = 1073742105
local TPL_TICK                   = 1073742106
local TPL_DRAW_SEG               = 1073742107
local TPL_WHEEL                  = 1073742108

-- 画线与收缩参数
local MIN_DRAW_DIST_PX           = 10     -- 采样最小间距（px）
local MAX_DRAW_POINTS            = 48     -- 预览线最大段数
local MAX_EXTEND_FACTOR          = 4.5    -- 最大延长倍率（相对基础总长）
local HOLD_AFTER_EXTEND          = 0.32   -- 延长到位后短暂停留再收缩（s）
local CONSTRAINT_ITERS           = 6      -- 距离约束迭代次数
local FIXED_DT                   = 1 / 60
local MAX_FRAME_DT               = 0.05

-- 刻度桩
local TICK_COUNT                 = 24
local TICK_SPACING_U             = 1.0    -- 每 1 世界单位一个刻度

-- ===== 3. 状态 =====
local STATE_IDLE       = 'IDLE'
local STATE_DRAWING    = 'DRAWING'
local STATE_EXTENDING  = 'EXTENDING'
local STATE_HOLDING    = 'HOLDING'
local STATE_SHORTENING = 'SHORTENING'

local started       = false
local built         = false
local state         = STATE_IDLE
local simAccum      = 0
local simTime       = 0
local hudAccum      = 0

local bodies        = {}   -- 4 段刚体 { x, y, vx, vy, r, grounded }
local curSegLen     = SEGMENT_LENGTH
local targetSegLen  = SEGMENT_LENGTH
local baseTotalLen  = SEGMENT_LENGTH * (BODY_COUNT - 1)
local coyoteTimer   = 0
local camX          = 0

-- 绘制轨迹（UI 画布中心坐标系，单位 px；以及转成世界相对偏移）
local drawPtsPx     = {}
local drawCount     = 0
local isPointerDown = false

-- 延长 / 保持 / 收缩状态数据
local targetOffsets = {}   -- 相对头段或起点的目标偏移 { dx, dy }
local extendTimer   = 0
local extendDur     = 0.3
local holdTimer     = 0
local squashTimer   = 0
local lastDrawLen   = 0
local lastSpeed     = 0
local isGroundedAny = false

-- 控件引用
local worldRoot     = nil
local inputArea     = nil
local resetBtn      = nil
local statusText    = nil
local bodyViews     = {}
local linkViews     = {}
local wheelViews    = {}
local groundBar     = nil
local tickViews     = {}
local drawSegViews  = {}

-- ===== 4. 工具函数 =====
local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function lerp(a, b, t)
  return a + (b - a) * t
end

local function limitVelocityChange(dv, maxDv)
  if dv > maxDv then return maxDv end
  if dv < -maxDv then return -maxDv end
  return dv
end

local function easeOutCubic(t)
  local u = 1 - clamp(t, 0, 1)
  return 1 - u * u * u
end

local function getControlRoot()
  local obj = script.object
  if not obj then return nil end
  return obj
end

local function findSiblingOrChild(name)
  local obj = script.object
  if not obj then return nil end
  local c = obj:GetChild(name)
  if c then return c end
  local p = obj.parent
  if p then
    c = p:GetChild(name)
    if c then return c end
  end
  return nil
end

local function spawnTemplate(tplIndex, parent, name)
  if not parent then return nil end
  local ok, c = pcall(game.InstantiateClientUIControl, tplIndex, parent)
  if not ok or c == nil then
    print('[DrawCat] Instantiate 失败 tpl=' .. tostring(tplIndex) .. ' err=' .. tostring(c))
    return nil
  end
  if name and c.name ~= nil then
    pcall(function() c.name = name end)
  end
  c:SetActive(true)
  c:SetVisible(true)
  return c
end

local function worldToScreen(wx, wy)
  local sx = (wx - camX) * PPU + CAT_SCREEN_OFFSET_X
  local sy = wy * PPU + GROUND_SCREEN_Y
  return sx, sy
end

local function uiPosToCentered(ux, uy)
  -- CursorEventData:GetUIPos() 原点在画布左下角
  return ux - CANVAS_W * 0.5, uy - CANVAS_H * 0.5
end

-- ===== 5. 初始化 / 重置 =====
local function resetCat()
  bodies = {}
  local startY = BODY_RADIUS
  for i = 1, BODY_COUNT do
    -- bodies[1] 为尾段，bodies[BODY_COUNT] 为头段（向右行进）
    local x = (i - BODY_COUNT) * SEGMENT_LENGTH
    bodies[i] = {
      x = x,
      y = startY,
      vx = 0,
      vy = 0,
      r = BODY_RADIUS,
      grounded = true
    }
  end
  curSegLen = SEGMENT_LENGTH
  targetSegLen = SEGMENT_LENGTH
  camX = bodies[BODY_COUNT].x
  coyoteTimer = COYOTE_TIME
  state = STATE_IDLE
  extendTimer = 0
  holdTimer = 0
  squashTimer = 0
  lastDrawLen = 0
  drawPtsPx = {}
  drawCount = 0
  targetOffsets = {}
  isPointerDown = false
end

local function buildViews()
  if built then return true end
  local parent = worldRoot or getControlRoot()
  if not parent then return false end

  -- 地面长条
  groundBar = spawnTemplate(TPL_GROUND_BAR, parent, 'GroundBar')
  if not groundBar then return false end
  groundBar:SetSizeDelta(CANVAS_W * 2, GROUND_HEIGHT)
  groundBar:SetAnchoredPosition(0, GROUND_SCREEN_Y - GROUND_HEIGHT * 0.5)

  -- 地面刻度桩（循环复用，表现无限长平面）
  tickViews = {}
  for i = 1, TICK_COUNT do
    local t = spawnTemplate(TPL_TICK, parent, 'Tick_' .. i)
    if t then
      tickViews[i] = t
    end
  end

  -- 预览绘制线段池
  drawSegViews = {}
  for i = 1, MAX_DRAW_POINTS do
    local s = spawnTemplate(TPL_DRAW_SEG, parent, 'DrawSeg_' .. i)
    if s then
      s:SetVisible(false)
      drawSegViews[i] = s
    end
  end

  -- 猫身连接条（画在节点下面）
  linkViews = {}
  for i = 1, BODY_COUNT - 1 do
    local lk = spawnTemplate(TPL_LINK, parent, 'CatLink_' .. i)
    if lk then
      linkViews[i] = lk
    end
  end

  -- 两个轮子（文档：2 个 Wheel）
  wheelViews = {}
  for i = 1, 2 do
    local wh = spawnTemplate(TPL_WHEEL, parent, 'CatWheel_' .. i)
    if wh then
      wheelViews[i] = wh
    end
  end

  -- 4 段猫身刚体（头/身/尾不同模板）
  bodyViews = {}
  for i = 1, BODY_COUNT do
    local tpl = TPL_BODY_SEG
    if i == BODY_COUNT then
      tpl = TPL_BODY_HEAD
    elseif i == 1 then
      tpl = TPL_BODY_TAIL
    end
    local b = spawnTemplate(tpl, parent, 'CatBody_' .. i)
    if b then
      bodyViews[i] = b
    end
  end

  built = true
  print('[DrawCat] buildViews 完成：bodies=' .. #bodyViews .. ' links=' .. #linkViews .. ' ticks=' .. #tickViews)
  return true
end

-- ===== 6. 样条平滑与画线解析 =====
local function smoothDrawPoints(rawPts, count)
  if count < 3 or SPLINE_OFFSET <= 0 then
    return rawPts, count
  end
  local out = {}
  out[1] = { x = rawPts[1].x, y = rawPts[1].y }
  for i = 2, count - 1 do
    local prev = rawPts[i - 1]
    local curr = rawPts[i]
    local nextPt = rawPts[i + 1]
    local ax = (prev.x + nextPt.x) * 0.5
    local ay = (prev.y + nextPt.y) * 0.5
    out[i] = {
      x = lerp(curr.x, ax, SPLINE_OFFSET),
      y = lerp(curr.y, ay, SPLINE_OFFSET)
    }
  end
  out[count] = { x = rawPts[count].x, y = rawPts[count].y }
  return out, count
end

local function sampleCurveTargets()
  if drawCount < 2 then return false end
  local pts, count = smoothDrawPoints(drawPtsPx, drawCount)

  -- 计算总弧长（世界单位）
  local cumLen = { 0 }
  local totalPx = 0
  for i = 2, count do
    local dx = pts[i].x - pts[i - 1].x
    local dy = pts[i].y - pts[i - 1].y
    totalPx = totalPx + math.sqrt(dx * dx + dy * dy)
    cumLen[i] = totalPx
  end
  local totalU = totalPx / PPU
  if totalU < 0.25 then return false end

  local maxTotalU = baseTotalLen * MAX_EXTEND_FACTOR
  local desiredTotalU = clamp(totalU, baseTotalLen * 1.15, maxTotalU)
  local scale = desiredTotalU / totalU
  lastDrawLen = desiredTotalU

  -- 按等弧长采样 BODY_COUNT 个目标相对偏移（以起点为原点）
  local originX = pts[1].x
  local originY = pts[1].y
  local sampled = {}
  for bi = 1, BODY_COUNT do
    local frac = (bi - 1) / (BODY_COUNT - 1)
    local targetDist = frac * totalPx
    local segIdx = 2
    while segIdx < count and cumLen[segIdx] < targetDist do
      segIdx = segIdx + 1
    end
    local d0 = cumLen[segIdx - 1]
    local d1 = cumLen[segIdx]
    local t = 0
    if d1 > d0 then
      t = (targetDist - d0) / (d1 - d0)
    end
    local px = lerp(pts[segIdx - 1].x, pts[segIdx].x, t)
    local py = lerp(pts[segIdx - 1].y, pts[segIdx].y, t)
    sampled[bi] = {
      dx = (px - originX) / PPU * scale,
      dy = (py - originY) / PPU * scale
    }
  end

  -- 保证画线方向：如果整体是从右往左画，就保持尾→头的直观映射
  targetOffsets = sampled
  targetSegLen = desiredTotalU / (BODY_COUNT - 1)

  -- 按原版 longDrawNormalDuration / longDrawTimeCompression 计算延长耗时
  local rawDur = desiredTotalU / DRAW_MOVE_SPEED
  if rawDur > LONG_DRAW_NORMAL_DURATION then
    rawDur = LONG_DRAW_NORMAL_DURATION + (rawDur - LONG_DRAW_NORMAL_DURATION) / LONG_DRAW_TIME_COMPRESSION
  end
  extendDur = clamp(rawDur, 0.14, 0.65)
  extendTimer = 0
  holdTimer = 0
  state = STATE_EXTENDING
  return true
end

-- ===== 7. 输入事件 =====
local function onPointerDown(eventData)
  if not built then return end
  isPointerDown = true
  state = STATE_DRAWING
  local ux, uy = eventData:GetUIPos()
  local cx, cy = uiPosToCentered(ux, uy)
  drawPtsPx = { { x = cx, y = cy } }
  drawCount = 1
end

local function onPointerDrag(eventData)
  if not isPointerDown or state ~= STATE_DRAWING then return end
  if drawCount >= MAX_DRAW_POINTS then return end
  local ux, uy = eventData:GetUIPos()
  local cx, cy = uiPosToCentered(ux, uy)
  local prev = drawPtsPx[drawCount]
  local dx = cx - prev.x
  local dy = cy - prev.y
  if dx * dx + dy * dy >= MIN_DRAW_DIST_PX * MIN_DRAW_DIST_PX then
    drawCount = drawCount + 1
    drawPtsPx[drawCount] = { x = cx, y = cy }
  end
end

local function onPointerUp(eventData)
  if not isPointerDown then return end
  isPointerDown = false
  if state ~= STATE_DRAWING then return end
  if eventData then
    local ux, uy = eventData:GetUIPos()
    local cx, cy = uiPosToCentered(ux, uy)
    local prev = drawPtsPx[drawCount]
    local dx = cx - prev.x
    local dy = cy - prev.y
    if dx * dx + dy * dy >= 4 and drawCount < MAX_DRAW_POINTS then
      drawCount = drawCount + 1
      drawPtsPx[drawCount] = { x = cx, y = cy }
    end
  end

  if not sampleCurveTargets() then
    -- 画线太短：当作小跳/轻点，给一个向前的短脉冲
    local head = bodies[BODY_COUNT]
    head.vx = head.vx + limitVelocityChange(DEFAULT_MOVE_SPEED * 0.8, MAX_VELOCITY_CHANGE)
    head.vy = head.vy + limitVelocityChange(3.2, MAX_VELOCITY_CHANGE)
    state = STATE_IDLE
  end
  drawPtsPx = {}
  drawCount = 0
end

local function bindInput()
  if inputArea then
    inputArea:AddCursorEventListener(Enum.CursorEventType.CursorDown, onPointerDown)
    inputArea:AddCursorEventListener(Enum.CursorEventType.CursorBeginDrag, onPointerDrag)
    inputArea:AddCursorEventListener(Enum.CursorEventType.CursorDrag, onPointerDrag)
    inputArea:AddCursorEventListener(Enum.CursorEventType.CursorEndDrag, onPointerUp)
    inputArea:AddCursorEventListener(Enum.CursorEventType.CursorUp, onPointerUp)
    print('[DrawCat] 已绑定 InputArea 光标事件')
  else
    print('[DrawCat] 警告：未找到 InputArea')
  end

  if resetBtn then
    resetBtn:AddCursorEventListener(Enum.CursorEventType.CursorClick, function()
      resetCat()
      print('[DrawCat] 重置猫到起点')
    end)
  end
end

-- ===== 8. 物理步进 =====
local function stepPhysics(dt)
  simTime = simTime + dt
  local tail = bodies[1]
  local head = bodies[BODY_COUNT]

  -- 1) 按状态更新目标段长与驱动力
  if state == STATE_EXTENDING then
    extendTimer = extendTimer + dt
    local progress = clamp(extendTimer / extendDur, 0, 1)
    local eased = lerp(progress, easeOutCubic(progress), DRAW_MOVE_EASE_STRENGTH)

    curSegLen = lerp(SEGMENT_LENGTH, targetSegLen, eased)

    -- 尾段作为锚点参考，把身体朝绘制形状拉长展开（同时带前冲）
    local anchorX = tail.x
    local anchorY = math.max(tail.y, BODY_RADIUS)
    local gain = 14.0
    if extendTimer <= DRAW_MOVE_EASE_DURATION then
      gain = gain * (1 + 0.5 * DRAW_MOVE_EASE_STRENGTH)
    end
    for i = 2, BODY_COUNT do
      local off = targetOffsets[i]
      if off then
        local tx = anchorX + off.dx * eased
        local ty = math.max(BODY_RADIUS, anchorY + off.dy * eased)
        local b = bodies[i]
        local desiredVx = clamp((tx - b.x) * gain, -DRAW_MOVE_SPEED * 2.2, DRAW_MOVE_SPEED * 2.2)
        local desiredVy = clamp((ty - b.y) * gain, -DRAW_MOVE_SPEED * 2.2, DRAW_MOVE_SPEED * 2.2)
        b.vx = b.vx + limitVelocityChange(desiredVx - b.vx, MAX_VELOCITY_CHANGE)
        b.vy = b.vy + limitVelocityChange(desiredVy - b.vy, MAX_VELOCITY_CHANGE)
      end
    end

    if progress >= 1 then
      state = STATE_HOLDING
      holdTimer = 0
    end

  elseif state == STATE_HOLDING then
    holdTimer = holdTimer + dt
    if holdTimer >= HOLD_AFTER_EXTEND then
      state = STATE_SHORTENING
      targetSegLen = SEGMENT_LENGTH
    end

  elseif state == STATE_SHORTENING then
    -- 快速收缩：头段尽量稳住，尾段与中段高速向头段拉拢
    local shrinkStep = SHORTEN_MOVE_SPEED * dt / (BODY_COUNT - 1)
    curSegLen = curSegLen - shrinkStep
    if curSegLen <= SEGMENT_LENGTH then
      curSegLen = SEGMENT_LENGTH
      state = STATE_IDLE
      squashTimer = SQUASH_DURATION
    end

    for i = 1, BODY_COUNT - 1 do
      local b = bodies[i]
      local dx = head.x - b.x
      local dy = head.y - b.y
      local dist = math.sqrt(dx * dx + dy * dy)
      local wantedDist = (BODY_COUNT - i) * curSegLen
      if dist > wantedDist + 0.01 then
        local nx = dx / dist
        local ny = dy / dist
        local pullSpeed = clamp((dist - wantedDist) * 18.0, 0, SHORTEN_MOVE_SPEED)
        local dvx = nx * pullSpeed - b.vx
        local dvy = ny * pullSpeed - b.vy
        b.vx = b.vx + limitVelocityChange(dvx, MAX_VELOCITY_CHANGE)
        b.vy = b.vy + limitVelocityChange(dvy, MAX_VELOCITY_CHANGE)
      end
    end
    -- 收缩时轻微前惯性
    head.vx = head.vx + limitVelocityChange(DEFAULT_MOVE_SPEED * 0.25 * dt * 8, MAX_VELOCITY_CHANGE)
  else
    -- IDLE / DRAWING：自然落地与轻阻尼，给一点默认前滚趋势只在刚落地时保留惯性
    curSegLen = lerp(curSegLen, SEGMENT_LENGTH, clamp(dt * 10, 0, 1))
  end

  -- 2) 重力、阻尼与积分
  local g = -GRAVITY * CAT_GRAVITY_SCALE
  isGroundedAny = false
  local speedSum = 0
  for i = 1, BODY_COUNT do
    local b = bodies[i]
    local gFactor = (state == STATE_EXTENDING) and 0.45 or 1.0
    local dvY = limitVelocityChange(g * gFactor * dt, MAX_VELOCITY_CHANGE)
    b.vy = b.vy + dvY

    -- 空气阻尼
    local damp = b.grounded and 0.90 or 0.985
    b.vx = b.vx * damp

    -- 积分位置
    b.x = b.x + b.vx * dt
    b.y = b.y + b.vy * dt
    speedSum = speedSum + math.sqrt(b.vx * b.vx + b.vy * b.vy)
  end
  lastSpeed = speedSum / BODY_COUNT

  -- 3) 距离约束求解（4 段链）
  for _ = 1, CONSTRAINT_ITERS do
    for i = 1, BODY_COUNT - 1 do
      local a = bodies[i]
      local b = bodies[i + 1]
      local dx = b.x - a.x
      local dy = b.y - a.y
      local dist = math.sqrt(dx * dx + dy * dy)
      if dist < 0.0001 then
        dx = 0.0001
        dy = 0
        dist = 0.0001
      end
      local diff = (dist - curSegLen) / dist
      -- 收缩时让头段更重（锚定），延长时让尾段更重（锚定）
      local wa, wb = 0.5, 0.5
      if state == STATE_SHORTENING then
        wa, wb = 0.85, 0.15
      elseif state == STATE_EXTENDING then
        wa, wb = 0.2, 0.8
      end
      a.x = a.x + dx * diff * wa
      a.y = a.y + dy * diff * wa
      b.x = b.x - dx * diff * wb
      b.y = b.y - dy * diff * wb
    end

    -- 地面碰撞约束（无限水平平面 y = 0）
    for i = 1, BODY_COUNT do
      local b = bodies[i]
      if b.y < b.r then
        b.y = b.r
        if b.vy < 0 then
          b.vy = 0
        end
        b.grounded = true
        isGroundedAny = true
      else
        b.grounded = false
      end
    end
  end

  -- 4) 朝向回正（angleReturnMagnification）：接地或空闲时让 y 差缓慢趋近水平
  if state == STATE_IDLE then
    local avgY = 0
    for i = 1, BODY_COUNT do avgY = avgY + bodies[i].y end
    avgY = avgY / BODY_COUNT
    for i = 1, BODY_COUNT do
      local b = bodies[i]
      local dy = avgY - b.y
      b.vy = b.vy + limitVelocityChange(dy * ANGLE_RETURN * dt, MAX_VELOCITY_CHANGE)
    end
  end

  -- 5) 土狼时间更新
  if isGroundedAny then
    coyoteTimer = COYOTE_TIME
  else
    coyoteTimer = math.max(0, coyoteTimer - dt)
  end

  -- 6) 压扁动画计时
  if squashTimer > 0 then
    squashTimer = math.max(0, squashTimer - dt)
  end

  -- 7) 镜头平滑跟随猫质心 X
  local cx = 0
  for i = 1, BODY_COUNT do cx = cx + bodies[i].x end
  cx = cx / BODY_COUNT
  camX = lerp(camX, cx, clamp(dt * 6.5, 0, 1))
end

-- ===== 9. 渲染同步 =====
local function renderScene()
  if not built then return end

  -- 压扁缩放（收缩完成或落地时程序化弹动）
  local sxScale = 1
  local syScale = 1
  if squashTimer > 0 then
    local t = 1 - squashTimer / SQUASH_DURATION
    local decay = 1 - t
    local wave = math.sin(t * SQUASH_FREQUENCY)
    sxScale = 1 + SQUASH_AMOUNT_X * wave * decay
    syScale = 1 - SQUASH_AMOUNT_Y * wave * decay
  end

  -- 1) 地面刻度桩（按 camX 滚动回绕）
  local minTickWorldX = math.floor(camX - 10)
  for i = 1, TICK_COUNT do
    local tv = tickViews[i]
    if tv then
      local wx = minTickWorldX + (i - 1) * TICK_SPACING_U
      local sx, _ = worldToScreen(wx, 0)
      local isMajor = (math.floor(wx + 0.5) % 5 == 0)
      local h = isMajor and 42 or 20
      tv:SetSizeDelta(isMajor and 8 or 4, h)
      tv:SetAnchoredPosition(sx, GROUND_SCREEN_Y - h * 0.5)
    end
  end

  -- 2) 预览画线（仅 DRAWING 阶段显示）
  for i = 1, MAX_DRAW_POINTS do
    local sv = drawSegViews[i]
    if sv then
      if state == STATE_DRAWING and i < drawCount then
        local p1 = drawPtsPx[i]
        local p2 = drawPtsPx[i + 1]
        local dx = p2.x - p1.x
        local dy = p2.y - p1.y
        local len = math.sqrt(dx * dx + dy * dy)
        local angDeg = math.atan(dy, dx) * 180 / math.pi
        sv:SetVisible(true)
        sv:SetAnchoredPosition((p1.x + p2.x) * 0.5, (p1.y + p2.y) * 0.5)
        sv:SetSizeDelta(math.max(8, len + 4), 10)
        sv:SetLocalRotation(0, 0, angDeg)
      else
        sv:SetVisible(false)
      end
    end
  end

  -- 3) 猫身连接条
  for i = 1, BODY_COUNT - 1 do
    local lv = linkViews[i]
    if lv then
      local a = bodies[i]
      local b = bodies[i + 1]
      local ax, ay = worldToScreen(a.x, a.y)
      local bx, by = worldToScreen(b.x, b.y)
      local dx = bx - ax
      local dy = by - ay
      local len = math.sqrt(dx * dx + dy * dy)
      local angDeg = math.atan(dy, dx) * 180 / math.pi
      lv:SetAnchoredPosition((ax + bx) * 0.5, (ay + by) * 0.5)
      lv:SetSizeDelta(math.max(10, len), 30 * syScale)
      lv:SetLocalRotation(0, 0, angDeg)
    end
  end

  -- 4) 轮子（跟在尾段与头段底部）
  local wheelBodyIdx = { 1, BODY_COUNT }
  for i = 1, 2 do
    local wv = wheelViews[i]
    if wv then
      local b = bodies[wheelBodyIdx[i]]
      local wx, wy = worldToScreen(b.x, b.y - b.r * 0.55)
      wv:SetAnchoredPosition(wx, wy)
      wv:SetLocalRotation(0, 0, -(b.x * 180))
    end
  end

  -- 5) 4 段猫身节点
  for i = 1, BODY_COUNT do
    local bv = bodyViews[i]
    if bv then
      local b = bodies[i]
      local bx, by = worldToScreen(b.x, b.y)
      local ang = 0
      if i < BODY_COUNT then
        local nb = bodies[i + 1]
        ang = math.atan(nb.y - b.y, nb.x - b.x) * 180 / math.pi
      elseif i > 1 then
        local pb = bodies[i - 1]
        ang = math.atan(b.y - pb.y, b.x - pb.x) * 180 / math.pi
      end
      bv:SetAnchoredPosition(bx, by)
      bv:SetLocalScale(sxScale, syScale, 1)
      bv:SetLocalRotation(0, 0, ang)
    end
  end
end

local function updateHud()
  if not statusText then return end
  local totalLen = curSegLen * (BODY_COUNT - 1)
  local txt = string.format(
    '状态: %s | 总长: %.2fm (目标 %.2fm) | 速度: %.2fm/s | X: %.2fm | 接地: %s (土狼 %.2fs)\n操作: 在屏幕任意位置按住拖动绘制曲线 → 松开延长窜出 → 自动收缩回弹',
    state,
    totalLen,
    targetSegLen * (BODY_COUNT - 1),
    lastSpeed,
    camX,
    isGroundedAny and '是' or '否',
    coyoteTimer
  )
  pcall(function() statusText.text = txt end)
end

-- ===== 10. 生命周期 =====
local function ensureStarted()
  if started then return end
  started = true
  worldRoot = findSiblingOrChild('WorldLayer') or getControlRoot()
  inputArea = findSiblingOrChild('InputLayer')
  resetBtn = findSiblingOrChild('ResetBtn')
  statusText = findSiblingOrChild('StatusText')
  resetCat()
  bindInput()
  script:EnableUpdate(true)
  print('[DrawCat] 初始化完成（等待 OnStart/OnUpdate 建控）')
end

function OnInit()
  ensureStarted()
end

function OnStart()
  ensureStarted()
  buildViews()
  renderScene()
  updateHud()
end

function OnUpdate(dt)
  if not started then ensureStarted() end
  if not built then
    if not buildViews() then return end
  end

  local frameDt = clamp(dt or 0, 0, MAX_FRAME_DT)
  simAccum = simAccum + frameDt
  while simAccum >= FIXED_DT do
    stepPhysics(FIXED_DT)
    simAccum = simAccum - FIXED_DT
  end

  renderScene()

  hudAccum = hudAccum + frameDt
  if hudAccum >= 0.1 then
    hudAccum = 0
    updateHud()
  end
end

function OnDestroy()
  print('[DrawCat] OnDestroy')
end
