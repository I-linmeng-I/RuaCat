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
local ANGLE_RETURN               = 2.0    -- 朝向回正倍率
local SPLINE_OFFSET              = 0.1    -- 样条平滑偏移
local COYOTE_TIME                = 0.15   -- 土狼时间（s）
local MAX_VELOCITY_CHANGE        = 5.0    -- 每步最大速度变化

local SQUASH_AMOUNT_X            = 0.15
local SQUASH_AMOUNT_Y            = 0.20
local SQUASH_DURATION            = 0.35
local SQUASH_FREQUENCY           = 18.0

-- ===== 1.1 可调手感参数（最小物理验证，对齐原版视频节奏） =====
local CONFIG = {
  extendSpeed = 6.5,          -- 生长速度：身体总长每秒增加多少（世界单位/秒）
  shrinkSpeed = 5.5,          -- 收缩速度：收缩开始时的身体总长收缩速度（世界单位/秒）
  shrinkAccel = 18.0,         -- 收缩加速度：越收缩越快（世界单位/秒²）
  reboundStrength = 1.0,      -- 收缩回弹力度：压扁弹动幅度倍率（0 = 关闭回弹）
  turnDuration = 0.06,        -- 转向时间：极短过渡，避免松手后卡在原地（秒）
  shrinkAlignDuration = 0.05, -- 收缩前归位时间：极短过渡（秒）
  extendMomentumCarry = 0.35, -- 伸长→收缩时保留的动量倍率（用于向上甩飞/腾空）
  shrinkMomentumCarry = 0.55, -- 收缩完成时保留给刚体的线速度倍率
  gravityTipTorque = 18.0     -- 倒立/倾斜时的重力倾覆力矩（sin(angle) 物理倒下）
}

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
local TPL_STAIR                  = 1073742109

-- 画线与收缩参数
local MIN_DRAW_DIST_PX           = 10     -- 采样最小间距（px）
local MAX_DRAW_POINTS            = 48     -- 预览线最大段数
local MAX_EXTEND_FACTOR          = 4.5    -- 最大延长倍率（相对基础总长）
local HOLD_AFTER_EXTEND          = 0.14   -- 延长到位后短暂停留再收缩（s）
local LOWER_BODY_COUNT          = 2      -- 固定不动的后两节（尾段 + 后身段）
local BODY_FILL_MAX              = 36     -- 沿绘制曲线填充的身体小段池上限（消除 3 段拉伸折角）
local BODY_FILL_STEP_U           = 0.14   -- 每段填充间距（世界单位，约 11px）
local CONSTRAINT_ITERS           = 6      -- 距离约束迭代次数
local FIXED_DT                   = 1 / 60
local MAX_FRAME_DT               = 0.05

-- 刻度桩
local TICK_COUNT                 = 24
local TICK_SPACING_U             = 1.0    -- 每 1 世界单位一个刻度

-- 场景阶梯（用于测试与场景交互）
local STAIR_COUNT                = 4
local STAIR_START_X              = 2.0    -- 阶梯最左端世界 X
local STAIR_STEP_W               = 0.8    -- 每级台阶宽度（世界单位）
local STAIR_STEP_H               = 0.35   -- 每级台阶高度（世界单位）

-- ===== 3. 状态 =====
local STATE_IDLE       = 'IDLE'
local STATE_DRAWING    = 'DRAWING'
local STATE_TURNING    = 'TURNING'
local STATE_EXTENDING  = 'EXTENDING'
local STATE_HOLDING    = 'HOLDING'
local STATE_ALIGNING   = 'ALIGNING'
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
local fixedLowerLen = SEGMENT_LENGTH * (LOWER_BODY_COUNT - 1)
local baseUpperLen  = SEGMENT_LENGTH * (BODY_COUNT - LOWER_BODY_COUNT)
local coyoteTimer   = 0
local camX          = 0

-- 绘制轨迹（UI 画布中心坐标系，单位 px；以及转成世界相对偏移）
local drawPtsPx     = {}
local drawCount     = 0
local isPointerDown = false

-- 延长 / 保持 / 收缩状态数据
local turnTimer     = 0
local extendTurnFromAngle = 0
local extendTurnToAngle = 0
local extendTurnDuration = 0
local extendTimer   = 0
local extendDur     = 0.3
local extendAnchorX = 0
local extendAnchorY = 0
local extendOffsetX = 0
local extendOffsetY = 0
local extendUpperStart = baseUpperLen
local extendUpperTarget = baseUpperLen
local extendCurveX = {}
local extendCurveY = {}
local extendCurveCum = {}
local extendCurveCount = 0
local extendStartTanX = 1
local extendStartTanY = 0
local extendStartX  = {}
local extendStartY  = {}
local extendStartAngle = {}
local alignTimer    = 0
local alignT        = 0
local alignStartX   = {}
local alignStartY   = {}
local alignStartAngle = {}
local alignTargetX  = {}
local alignTargetY  = {}
local shrinkForwardAngle = 0
local shortenTimer  = 0
local shrinkSpeedCur = 0
local shortenAnchorX = 0
local shortenAnchorY = 0
local shortenSegLen = SEGMENT_LENGTH
local shortenDirX = -1
local shortenDirY = 0
local shortenHeadAngle = 0
local shortenStartX = {}
local shortenStartY = {}
local curBodySBack  = -SEGMENT_LENGTH
local curBodySFront = SEGMENT_LENGTH * (BODY_COUNT - LOWER_BODY_COUNT)
local shortenTailCursor = 0
local shortenMaxTailCursor = 0
local shortenS3Start = 0
local holdTimer     = 0
local squashTimer   = 0
local pendingRebound = false

-- 动量追踪（用于伸长/收缩结束时自然抛出、翻滚、倒立）
local prevComX      = 0
local prevComY      = 0
local prevBodyAng   = 0
local trackVx       = 0
local trackVy       = 0
local trackOmega    = 0
local keepDrawLine  = false
local drawPtsKeep   = {}
local drawCountKeep = 0

-- 落地刚体状态（整条身体按一根刚性杆处理）
local rigidAngle    = 0
local rigidCenterX  = 0
local rigidCenterY  = BODY_RADIUS
local rigidVx       = 0
local rigidVy       = 0
local rigidOmega    = 0
local RIGID_TIP_STIFFNESS = 22.0
local RIGID_TIP_DAMPING   = 7.0
local RIGID_MAX_OMEGA     = 12.0
local lastDrawLen   = 0
local lastSpeed     = 0
local isGroundedAny = false

-- 控件引用
local worldRoot     = nil
local inputArea     = nil
local resetBtn      = nil
local statusText    = nil
local bodyViews     = {}
local fillViews     = {}
local wheelViews    = {}
local groundBar     = nil
local tickViews     = {}
local stairViews    = {}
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
  turnTimer = 0
  extendTimer = 0
  alignTimer = 0
  alignT = 0
  shortenTimer = 0
  extendStartX = {}
  extendStartY = {}
  extendStartAngle = {}
  extendCurveX = {}
  extendCurveY = {}
  extendCurveCum = {}
  extendCurveCount = 0
  alignStartX = {}
  alignStartY = {}
  alignStartAngle = {}
  alignTargetX = {}
  alignTargetY = {}
  shortenStartX = {}
  shortenStartY = {}
  holdTimer = 0
  squashTimer = 0
  pendingRebound = false
  rigidAngle = 0
  rigidCenterX = 0
  rigidCenterY = BODY_RADIUS
  rigidVx = 0
  rigidVy = 0
  rigidOmega = 0
  local sx, sy = 0, 0
  for i = 1, BODY_COUNT do
    sx = sx + bodies[i].x
    sy = sy + bodies[i].y
  end
  rigidCenterX = sx / BODY_COUNT
  rigidCenterY = sy / BODY_COUNT
  prevComX = rigidCenterX
  prevComY = rigidCenterY
  prevBodyAng = 0
  trackVx = 0
  trackVy = 0
  trackOmega = 0
  keepDrawLine = false
  drawPtsKeep = {}
  drawCountKeep = 0
  lastDrawLen = 0
  drawPtsPx = {}
  drawCount = 0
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

  -- 场景阶梯
  stairViews = {}
  for i = 1, STAIR_COUNT do
    local st = spawnTemplate(TPL_STAIR, parent, 'Stair_' .. i)
    if st then
      stairViews[i] = st
    end
  end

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

  -- 猫身曲线填充小段池（画在节点下面：用密集小段填满整条绘制曲线，不靠 3 段长条硬拉）
  fillViews = {}
  for i = 1, BODY_FILL_MAX do
    local lk = spawnTemplate(TPL_LINK, parent, 'CatFill_' .. i)
    if lk then
      lk:SetVisible(false)
      fillViews[i] = lk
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
  print('[DrawCat] buildViews 完成：bodies=' .. #bodyViews .. ' fill=' .. #fillViews .. ' ticks=' .. #tickViews)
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

local function headCollides(x, y)
  if y - BODY_RADIUS < 0 then return true end
  for i = 1, STAIR_COUNT do
    local x1 = STAIR_START_X + (i - 1) * STAIR_STEP_W
    local x2 = x1 + STAIR_STEP_W
    local y2 = i * STAIR_STEP_H
    local nx = clamp(x, x1, x2)
    local ny = clamp(y, 0, y2)
    local dx = x - nx
    local dy = y - ny
    if dx * dx + dy * dy < BODY_RADIUS * BODY_RADIUS then
      return true
    end
  end
  return false
end

local function sampleExtendCurve(dist)
  if extendCurveCount < 2 then return 0, 0 end
  local d = clamp(dist, 0, extendCurveCum[extendCurveCount])
  local segIdx = 2
  while segIdx < extendCurveCount and extendCurveCum[segIdx] < d do
    segIdx = segIdx + 1
  end
  local d0 = extendCurveCum[segIdx - 1]
  local d1 = extendCurveCum[segIdx]
  local t = 0
  if d1 > d0 then
    t = (d - d0) / (d1 - d0)
  end
  return lerp(extendCurveX[segIdx - 1], extendCurveX[segIdx], t),
    lerp(extendCurveY[segIdx - 1], extendCurveY[segIdx], t)
end

-- 支持负弧长沿曲线起点切线向后外推（用于尾段沿着画出线段滑入曲线）
local function sampleExtendCurveWithLead(dist)
  if extendCurveCount < 2 then return 0, 0 end
  if dist < 0 then
    return extendCurveX[1] + extendStartTanX * dist,
      extendCurveY[1] + extendStartTanY * dist
  end
  return sampleExtendCurve(dist)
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
  local desiredUpperU = desiredTotalU - fixedLowerLen
  local scale = desiredUpperU / totalU
  lastDrawLen = desiredTotalU

  -- 把绘制曲线映射到世界坐标；以后身段（bodies[2]）为线段起点
  local originX = pts[1].x
  local originY = pts[1].y
  extendCurveX = {}
  extendCurveY = {}
  extendCurveCum = {}
  extendCurveCount = count
  for i = 1, count do
    extendCurveX[i] = (pts[i].x - originX) / PPU * scale
    extendCurveY[i] = (pts[i].y - originY) / PPU * scale
    extendCurveCum[i] = cumLen[i] / PPU * scale
  end
  extendUpperStart = baseUpperLen
  extendUpperTarget = desiredUpperU
  targetSegLen = desiredTotalU / (BODY_COUNT - 1)

  -- 线性匀速增长：按增加的总长度计算耗时（更快、更干脆）
  local addedLen = desiredTotalU - baseTotalLen
  extendDur = clamp(addedLen / CONFIG.extendSpeed, 0.12, 0.85)
  extendTimer = 0
  holdTimer = 0
  pendingRebound = false
  keepDrawLine = true
  drawPtsKeep = {}
  drawCountKeep = drawCount
  for i = 1, drawCount do
    drawPtsKeep[i] = { x = drawPtsPx[i].x, y = drawPtsPx[i].y }
  end
  trackVx = 0
  trackVy = 0
  trackOmega = 0
  local csx, csy = 0, 0
  for i = 1, BODY_COUNT do
    csx = csx + bodies[i].x
    csy = csy + bodies[i].y
  end
  prevComX = csx / BODY_COUNT
  prevComY = csy / BODY_COUNT
  prevBodyAng = math.atan(bodies[BODY_COUNT].y - bodies[1].y, bodies[BODY_COUNT].x - bodies[1].x)
  extendAnchorX = bodies[LOWER_BODY_COUNT].x
  extendAnchorY = bodies[LOWER_BODY_COUNT].y
  extendOffsetX = 0
  extendOffsetY = 0
  extendStartX = {}
  extendStartY = {}
  extendStartAngle = {}
  for bi = 1, BODY_COUNT do
    extendStartX[bi] = bodies[bi].x
    extendStartY[bi] = bodies[bi].y
  end
  for bi = 1, LOWER_BODY_COUNT do
    local a = bodies[bi]
    local b = bodies[bi + 1]
    extendStartAngle[bi] = math.atan(b.y - a.y, b.x - a.x) * 180 / math.pi
  end

  -- 转向阶段：先把上半身转到曲线起始切线方向，转向完成前不开始伸长
  local curveStartAngle = 0
  extendStartTanX = 1
  extendStartTanY = 0
  for i = 2, extendCurveCount do
    local dx = extendCurveX[i] - extendCurveX[1]
    local dy = extendCurveY[i] - extendCurveY[1]
    local d2 = dx * dx + dy * dy
    if d2 > 0.000001 then
      local dlen = math.sqrt(d2)
      extendStartTanX = dx / dlen
      extendStartTanY = dy / dlen
      curveStartAngle = math.atan(dy, dx) * 180 / math.pi
      break
    end
  end
  local root = bodies[LOWER_BODY_COUNT]
  local upperStart = bodies[LOWER_BODY_COUNT + 1]
  extendTurnFromAngle = math.atan(upperStart.y - root.y, upperStart.x - root.x) * 180 / math.pi
  extendTurnToAngle = curveStartAngle
  extendTurnDuration = math.max(0, CONFIG.turnDuration)
  turnTimer = 0
  if extendTurnDuration <= 0 then
    extendTurnFromAngle = extendTurnToAngle
    state = STATE_EXTENDING
  else
    state = STATE_TURNING
  end
  return true
end

local function sampleCurveTangentDeg(dist)
  local eps = 0.04
  local x1, y1 = sampleExtendCurveWithLead(dist - eps)
  local x2, y2 = sampleExtendCurveWithLead(dist + eps)
  local dx = x2 - x1
  local dy = y2 - y1
  if dx * dx + dy * dy < 0.000001 then
    return math.atan(extendStartTanY, extendStartTanX) * 180 / math.pi
  end
  return math.atan(dy, dx) * 180 / math.pi
end
local function onPointerDown(eventData)
  if not built then return end
  isPointerDown = true
  state = STATE_DRAWING
  keepDrawLine = false
  drawPtsKeep = {}
  drawCountKeep = 0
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
local function surfaceYAt(x)
  if x < STAIR_START_X then return 0 end
  local idx = math.floor((x - STAIR_START_X) / STAIR_STEP_W) + 1
  if idx < 1 or idx > STAIR_COUNT then return 0 end
  return idx * STAIR_STEP_H
end

local function rigidPenetration(cx, cy, angle)
  local halfLen = SEGMENT_LENGTH * (BODY_COUNT - 1) * 0.5
  local ca = math.cos(angle)
  local sa = math.sin(angle)
  local maxPen = -math.huge
  for i = 1, BODY_COUNT do
    local off = (i - 1) * SEGMENT_LENGTH - halfLen
    local bx = cx + ca * off
    local by = cy + sa * off
    local pen = (surfaceYAt(bx) + BODY_RADIUS) - by
    if pen > maxPen then maxPen = pen end
  end
  return maxPen
end

local function stepRigidBody(dt)
  local halfLen = SEGMENT_LENGTH * (BODY_COUNT - 1) * 0.5
  local g = GRAVITY * CAT_GRAVITY_SCALE
  local totalMass = BODY_COUNT * BODY_MASS
  local invMass = 1 / totalMass
  local inertia = 0
  for i = 1, BODY_COUNT do
    local r = (i - 1) * SEGMENT_LENGTH - halfLen
    inertia = inertia + BODY_MASS * r * r
  end
  local invInertia = 1 / inertia

  -- 1) 重力与自由积分
  rigidVy = rigidVy - g * dt
  rigidCenterX = rigidCenterX + rigidVx * dt
  rigidCenterY = rigidCenterY + rigidVy * dt
  rigidAngle = rigidAngle + rigidOmega * dt
  while rigidAngle > math.pi do rigidAngle = rigidAngle - 2 * math.pi end
  while rigidAngle <= -math.pi do rigidAngle = rigidAngle + 2 * math.pi end

  -- 2) 用 4 个质点逐一检测局部支撑（重心在刚体中心，支撑只在一侧时自动产生力矩旋转）
  --    使用 CONTACT_SLOP 容差 + 同步冲量，消除平躺/背部着地时的逐帧交替抽搐
  local CONTACT_SLOP = 0.025
  local BALANCE_DEADZONE = 0.04
  local ca = math.cos(rigidAngle)
  local sa = math.sin(rigidAngle)
  local maxPen = 0
  local contactCount = 0
  local supportCount = 0
  local minRx = math.huge
  local maxRx = -math.huge
  local preVy = rigidVy
  local sumDvy = 0
  local sumDomega = 0

  for i = 1, BODY_COUNT do
    local off = (i - 1) * SEGMENT_LENGTH - halfLen
    local rx = ca * off
    local ry = sa * off
    local bx = rigidCenterX + rx
    local by = rigidCenterY + ry
    local pen = (surfaceYAt(bx) + BODY_RADIUS) - by
    if pen >= -CONTACT_SLOP then
      supportCount = supportCount + 1
      if rx < minRx then minRx = rx end
      if rx > maxRx then maxRx = rx end
    end
    if pen > 0 then
      contactCount = contactCount + 1
      if pen > maxPen then maxPen = pen end

      -- 对称计算每个接触点的冲量增量（不边算边改速度，避免 1→4 顺序偏置导致左右乱抖）
      local pointVy = rigidVy + rigidOmega * rx
      if pointVy < 0 then
        local denom = invMass + rx * rx * invInertia
        local jn = -pointVy / denom
        sumDvy = sumDvy + jn * invMass
        sumDomega = sumDomega + rx * jn * invInertia
      end
    end
  end

  if contactCount > 0 then
    rigidVy = rigidVy + sumDvy / contactCount
    rigidOmega = rigidOmega + sumDomega / contactCount
  end

  local grounded = (contactCount > 0)
  if grounded then
    -- 位置修正（抬出地面）
    rigidCenterY = rigidCenterY + maxPen
    if preVy < -1.8 then
      squashTimer = SQUASH_DURATION
    end

    -- 接地水平摩擦
    rigidVx = rigidVx * clamp(1 - 7.0 * dt, 0, 1)

    -- 重心与支撑区间判断（基于带容差的 supportCount）：
    -- 支撑点都在重心右侧 (minRx > deadzone) → 支撑力臂为正 → 逆时针旋转，左边往下掉
    -- 支撑点都在重心左侧 (maxRx < -deadzone) → 支撑力臂为负 → 顺时针旋转，右边往下掉
    -- 重心落在支撑区间内 → 平衡稳定
    local supportRx = 0
    if supportCount > 0 then
      if minRx > BALANCE_DEADZONE then
        supportRx = minRx
      elseif maxRx < -BALANCE_DEADZONE then
        supportRx = maxRx
      end
    end

    if supportRx ~= 0 then
      local torque = supportRx * totalMass * g
      rigidOmega = rigidOmega + torque * invInertia * dt
      rigidOmega = rigidOmega * clamp(1 - 2.4 * dt, 0, 1)
    else
      -- 两端都有支撑：强阻尼稳住，并在接近平躺（腹部/背部着地）时吸附静止消除微抖
      rigidOmega = rigidOmega * clamp(1 - 14.0 * dt, 0, 1)
      local sinAbs = math.abs(math.sin(rigidAngle))
      if sinAbs < 0.09 and math.abs(rigidOmega) < 0.6 and math.abs(rigidVy) < 0.8 then
        rigidAngle = (math.cos(rigidAngle) >= 0) and 0 or math.pi
        rigidOmega = 0
        if rigidVy < 0 then rigidVy = 0 end
      elseif math.abs(rigidOmega) < 0.08 then
        rigidOmega = 0
      end
    end

    if rigidOmega > RIGID_MAX_OMEGA then rigidOmega = RIGID_MAX_OMEGA end
    if rigidOmega < -RIGID_MAX_OMEGA then rigidOmega = -RIGID_MAX_OMEGA end

    -- 再次兜底修正穿透
    local pen2 = rigidPenetration(rigidCenterX, rigidCenterY, rigidAngle)
    if pen2 > 0 then
      rigidCenterY = rigidCenterY + pen2
    end
  else
    -- 空中无支撑：仅轻微空气阻尼
    rigidOmega = rigidOmega * clamp(1 - 0.5 * dt, 0, 1)
    rigidVx = rigidVx * clamp(1 - 0.2 * dt, 0, 1)
  end

  -- 阶梯侧面简单挡墙
  if rigidVx > 0 and rigidCenterY < STAIR_COUNT * STAIR_STEP_H then
    local headOff = halfLen * math.cos(rigidAngle)
    local hx = rigidCenterX + math.max(0, headOff)
    local nextGround = surfaceYAt(hx)
    if nextGround > rigidCenterY - BODY_RADIUS + 0.08 then
      rigidVx = 0
    end
  end

  if grounded then
    isGroundedAny = true
    if pendingRebound then
      squashTimer = SQUASH_DURATION
      pendingRebound = false
    end
  else
    isGroundedAny = false
  end

  ca = math.cos(rigidAngle)
  sa = math.sin(rigidAngle)
  local speedSum = 0
  for i = 1, BODY_COUNT do
    local b = bodies[i]
    local off = (i - 1) * SEGMENT_LENGTH - halfLen
    b.x = rigidCenterX + ca * off
    b.y = rigidCenterY + sa * off
    local vx = rigidVx - rigidOmega * sa * off
    local vy = rigidVy + rigidOmega * ca * off
    b.vx = vx
    b.vy = vy
    b.grounded = grounded
    speedSum = speedSum + math.sqrt(vx * vx + vy * vy)
  end
  lastSpeed = speedSum / BODY_COUNT
end

local function stepPhysics(dt)
  simTime = simTime + dt
  local tail = bodies[1]
  local head = bodies[BODY_COUNT]

  local wasTurning = (state == STATE_TURNING)
  local wasExtending = (state == STATE_EXTENDING)
  local wasAligning = (state == STATE_ALIGNING)
  local wasShortening = (state == STATE_SHORTENING)

  -- 1) 按状态更新目标段长与位置
  if state == STATE_TURNING then
    turnTimer = turnTimer + dt
    local t = 1
    if extendTurnDuration > 0 then
      t = clamp(turnTimer / extendTurnDuration, 0, 1)
    end
    local diff = extendTurnToAngle - extendTurnFromAngle
    while diff > 180 do diff = diff - 360 end
    while diff < -180 do diff = diff + 360 end
    local ang = extendTurnFromAngle + diff * t
    local rad = ang * math.pi / 180
    local ux, uy = math.cos(rad), math.sin(rad)
    local upperSegCount = BODY_COUNT - LOWER_BODY_COUNT
    for i = 1, BODY_COUNT do
      local b = bodies[i]
      if i <= LOWER_BODY_COUNT then
        b.x = extendStartX[i]
        b.y = extendStartY[i]
      else
        local dist = extendUpperStart * (i - LOWER_BODY_COUNT) / upperSegCount
        b.x = extendAnchorX + ux * dist
        b.y = math.max(BODY_RADIUS, extendAnchorY + uy * dist)
      end
      b.vx = 0
      b.vy = 0
    end
    if t >= 1 then
      state = STATE_EXTENDING
      extendTimer = 0
    end

  elseif state == STATE_EXTENDING then
    extendTimer = extendTimer + dt
    local progress = clamp(extendTimer / extendDur, 0, 1)
    curSegLen = lerp(SEGMENT_LENGTH, targetSegLen, progress)

    -- 后两节保持不动，上半身以后身段为起点沿着绘制曲线逐步长出去
    local prevHeadX = head.x
    local prevHeadY = head.y
    local upperLen = lerp(extendUpperStart, extendUpperTarget, progress)
    curBodySBack = -SEGMENT_LENGTH
    curBodySFront = upperLen
    local upperSegCount = BODY_COUNT - LOWER_BODY_COUNT
    for i = 1, BODY_COUNT do
      local b = bodies[i]
      if i <= LOWER_BODY_COUNT then
        b.x = extendStartX[i] + extendOffsetX
        b.y = math.max(BODY_RADIUS, extendStartY[i] + extendOffsetY)
      else
        local frac = (i - LOWER_BODY_COUNT) / upperSegCount
        local cx, cy = sampleExtendCurve(upperLen * frac)
        b.x = extendAnchorX + cx
        b.y = math.max(BODY_RADIUS, extendAnchorY + cy)
      end
      b.vx = 0
      b.vy = 0
    end

    -- 头碰到障碍时固定在碰撞点，身体受反向支撑力沿 -线段方向移动
    if headCollides(head.x, head.y) then
      local lo, hi = 0, 1
      if headCollides(prevHeadX, prevHeadY) then
        lo = 0
        hi = 0
      else
        for _ = 1, 12 do
          local mid = (lo + hi) * 0.5
          local mx = lerp(prevHeadX, head.x, mid)
          local my = lerp(prevHeadY, head.y, mid)
          if headCollides(mx, my) then
            hi = mid
          else
            lo = mid
          end
        end
      end
      local contactX = lerp(prevHeadX, head.x, lo)
      local contactY = lerp(prevHeadY, head.y, lo)
      local dx = contactX - head.x
      local dy = contactY - head.y
      for i = 1, BODY_COUNT do
        bodies[i].x = bodies[i].x + dx
        bodies[i].y = bodies[i].y + dy
      end
      for i = 1, LOWER_BODY_COUNT do
        bodies[i].y = math.max(BODY_RADIUS, bodies[i].y)
      end
      extendAnchorX = extendAnchorX + dx
      extendAnchorY = extendAnchorY + dy
      extendOffsetX = extendOffsetX + dx
      extendOffsetY = extendOffsetY + dy
    end

    if progress >= 1 then
      state = STATE_HOLDING
      holdTimer = 0
      curBodySBack = -SEGMENT_LENGTH
      curBodySFront = extendUpperTarget
    end

  elseif state == STATE_HOLDING then
    holdTimer = holdTimer + dt
    if holdTimer >= HOLD_AFTER_EXTEND then
      state = STATE_ALIGNING
      targetSegLen = SEGMENT_LENGTH
      pendingRebound = false
      alignTimer = 0
      alignT = 0
      shortenAnchorX = head.x
      shortenAnchorY = head.y
      local rootBody = bodies[LOWER_BODY_COUNT]
      local fdx = extendStartTanX
      local fdy = extendStartTanY
      local flen = math.sqrt(fdx * fdx + fdy * fdy)
      if flen < 0.0001 then
        fdx, fdy, flen = 1, 0, 1
      end
      fdx, fdy = fdx / flen, fdy / flen
      shrinkForwardAngle = math.atan(fdy, fdx) * 180 / math.pi
      shortenDirX = -fdx
      shortenDirY = -fdy
      local prevBody = bodies[BODY_COUNT - 1]
      shortenHeadAngle = math.atan(head.y - prevBody.y, head.x - prevBody.x) * 180 / math.pi

      alignStartX = {}
      alignStartY = {}
      alignStartAngle = {}
      alignTargetX = {}
      alignTargetY = {}
      for i = 1, BODY_COUNT do
        alignStartX[i] = bodies[i].x
        alignStartY[i] = bodies[i].y
      end
      for i = 1, LOWER_BODY_COUNT do
        alignStartAngle[i] = extendStartAngle[i] or shrinkForwardAngle
        alignTargetX[i] = alignStartX[i]
        alignTargetY[i] = alignStartY[i]
      end
      alignTargetX[LOWER_BODY_COUNT] = extendAnchorX
      alignTargetY[LOWER_BODY_COUNT] = extendAnchorY
      alignTargetX[1] = extendAnchorX + shortenDirX * SEGMENT_LENGTH
      alignTargetY[1] = extendAnchorY + shortenDirY * SEGMENT_LENGTH
    end

  elseif state == STATE_ALIGNING then
    alignTimer = alignTimer + dt
    local dur = math.max(0, CONFIG.shrinkAlignDuration)
    local t = 1
    if dur > 0 then
      t = clamp(alignTimer / dur, 0, 1)
    end
    alignT = t
    -- 收缩前归位：尾段和后身段转到线段起点的位置与方向，头和上半身不动
    for i = 1, BODY_COUNT do
      local b = bodies[i]
      if i <= LOWER_BODY_COUNT then
        b.x = lerp(alignStartX[i], alignTargetX[i], t)
        b.y = lerp(alignStartY[i], alignTargetY[i], t)
      else
        b.x = alignStartX[i]
        b.y = alignStartY[i]
      end
      b.vx = 0
      b.vy = 0
    end
    head.x = shortenAnchorX
    head.y = shortenAnchorY
    if t >= 1 then
      for i = 1, LOWER_BODY_COUNT do
        bodies[i].x = alignTargetX[i]
        bodies[i].y = alignTargetY[i]
      end
      state = STATE_SHORTENING
      shortenTimer = 0
      shrinkSpeedCur = CONFIG.shrinkSpeed
      shortenSegLen = curSegLen
      shortenStartX = {}
      shortenStartY = {}
      for i = 1, BODY_COUNT do
        shortenStartX[i] = bodies[i].x
        shortenStartY[i] = bodies[i].y
      end
      -- 尾部游标从曲线起点 0 沿着画出的线段往前爬，直到追到距离头段 baseUpperLen 处
      shortenTailCursor = 0
      shortenMaxTailCursor = math.max(0, extendUpperTarget - baseUpperLen)
      shortenS3Start = extendUpperTarget * 0.5
    end

  elseif state == STATE_SHORTENING then
    shortenTimer = shortenTimer + dt
    shrinkSpeedCur = shrinkSpeedCur + CONFIG.shrinkAccel * dt
    shortenTailCursor = shortenTailCursor + shrinkSpeedCur * dt
    local shrinkDone = shortenTailCursor >= shortenMaxTailCursor
    if shrinkDone then
      shortenTailCursor = shortenMaxTailCursor
    end

    -- 更新 HUD 显示用的当前平均段长
    local remainTotalLen = (extendUpperTarget - shortenTailCursor) + fixedLowerLen
    curSegLen = math.max(SEGMENT_LENGTH, remainTotalLen / (BODY_COUNT - 1))

    -- 收缩与伸长对称：头段与前半身先停在曲线上不动，尾部和后身段沿着画出的线段一点点往前爬回来，
    -- 追到前身段附近（距离 <= SEGMENT_LENGTH）时再顺着曲线一起收拢到头段后方
    curBodySBack = shortenTailCursor - SEGMENT_LENGTH
    curBodySFront = extendUpperTarget
    if extendCurveCount >= 2 then
      local s1 = shortenTailCursor - SEGMENT_LENGTH
      local s2 = shortenTailCursor
      local s3 = math.max(shortenS3Start, shortenTailCursor + SEGMENT_LENGTH)
      local sList = { s1, s2, s3 }
      for i = 1, BODY_COUNT - 1 do
        local b = bodies[i]
        local cx, cy = sampleExtendCurveWithLead(sList[i])
        b.x = extendAnchorX + cx
        b.y = math.max(BODY_RADIUS, extendAnchorY + cy)
        b.vx = 0
        b.vy = 0
      end
    else
      local progress = 1
      if shortenMaxTailCursor > 0.0001 then
        progress = clamp(shortenTailCursor / shortenMaxTailCursor, 0, 1)
      end
      for i = 1, BODY_COUNT - 1 do
        local b = bodies[i]
        local finalX = shortenAnchorX + shortenDirX * (BODY_COUNT - i) * SEGMENT_LENGTH
        local finalY = shortenAnchorY + shortenDirY * (BODY_COUNT - i) * SEGMENT_LENGTH
        b.x = lerp(shortenStartX[i], finalX, progress)
        b.y = lerp(shortenStartY[i], finalY, progress)
        b.vx = 0
        b.vy = 0
      end
    end
    head.x = shortenAnchorX
    head.y = shortenAnchorY
    head.vx = 0
    head.vy = 0

    if shrinkDone then
      curSegLen = SEGMENT_LENGTH
      state = STATE_IDLE
      pendingRebound = true
      keepDrawLine = false
      local sx, sy = 0, 0
      for i = 1, BODY_COUNT do
        sx = sx + bodies[i].x
        sy = sy + bodies[i].y
      end
      rigidCenterX = sx / BODY_COUNT
      rigidCenterY = sy / BODY_COUNT
      rigidAngle = math.atan(head.y - bodies[1].y, head.x - bodies[1].x)
      -- 原游戏收缩后无惯性：速度与角速度清零，原地下落
      rigidVx = 0
      rigidVy = 0
      rigidOmega = 0
    end

  else
    -- IDLE / DRAWING
    curSegLen = SEGMENT_LENGTH
  end

  local kinematic = wasTurning or wasExtending or wasAligning or wasShortening
    or state == STATE_TURNING or state == STATE_EXTENDING or state == STATE_ALIGNING or state == STATE_HOLDING or state == STATE_SHORTENING

  if not kinematic then
    -- IDLE / DRAWING：整条身体按一根刚体杆落地，不分段弯曲
    stepRigidBody(dt)
  else
    -- 运动学阶段实时追踪质心线速度与角速度，供收缩结束时继承动量
    local csx, csy = 0, 0
    for i = 1, BODY_COUNT do
      csx = csx + bodies[i].x
      csy = csy + bodies[i].y
    end
    local comX = csx / BODY_COUNT
    local comY = csy / BODY_COUNT
    local bodyAng = math.atan(bodies[BODY_COUNT].y - bodies[1].y, bodies[BODY_COUNT].x - bodies[1].x)
    local dAng = bodyAng - prevBodyAng
    while dAng > math.pi do dAng = dAng - 2 * math.pi end
    while dAng < -math.pi do dAng = dAng + 2 * math.pi end
    if dt > 0.0001 then
      local instVx = (comX - prevComX) / dt
      local instVy = (comY - prevComY) / dt
      local instOmega = dAng / dt
      local blend = (state == STATE_EXTENDING) and CONFIG.extendMomentumCarry or 0.45
      trackVx = lerp(trackVx, instVx, blend)
      trackVy = lerp(trackVy, instVy, blend)
      trackOmega = lerp(trackOmega, instOmega, 0.35)
    end
    prevComX = comX
    prevComY = comY
    prevBodyAng = bodyAng
    lastSpeed = math.sqrt(trackVx * trackVx + trackVy * trackVy)
    isGroundedAny = false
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

  -- 7) 镜头平滑跟随猫质心 X；延长/停留/收缩期间锁住镜头，保证尾段或头段在画面上不动
  if state == STATE_IDLE or state == STATE_DRAWING then
    local cx = 0
    for i = 1, BODY_COUNT do cx = cx + bodies[i].x end
    cx = cx / BODY_COUNT
    camX = lerp(camX, cx, clamp(dt * 6.5, 0, 1))
  end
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
    local strength = CONFIG.reboundStrength
    sxScale = 1 + SQUASH_AMOUNT_X * wave * decay * strength
    syScale = 1 - SQUASH_AMOUNT_Y * wave * decay * strength
  end

  -- 0) 场景阶梯
  for i = 1, STAIR_COUNT do
    local sv = stairViews[i]
    if sv then
      local wx = STAIR_START_X + (i - 0.5) * STAIR_STEP_W
      local h = i * STAIR_STEP_H
      local sx = worldToScreen(wx, 0)
      sv:SetSizeDelta(STAIR_STEP_W * PPU, h * PPU)
      sv:SetAnchoredPosition(sx, GROUND_SCREEN_Y + h * 0.5 * PPU)
    end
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

  -- 2) 预览画线（绘制中 + 伸长/停留/收缩期间保留显示，收缩完清除，与视频一致）
  local showPts = nil
  local showCount = 0
  if state == STATE_DRAWING then
    showPts = drawPtsPx
    showCount = drawCount
  elseif keepDrawLine and drawCountKeep >= 2 then
    showPts = drawPtsKeep
    showCount = drawCountKeep
  end
  for i = 1, MAX_DRAW_POINTS do
    local sv = drawSegViews[i]
    if sv then
      if showPts and i < showCount then
        local p1 = showPts[i]
        local p2 = showPts[i + 1]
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

  -- 3) 猫身填充渲染：伸长/停留/收缩期间沿着绘制曲线密集填充等距小段，真正贴合画出的线段！
  local useCurveFill = extendCurveCount >= 2 and (
    state == STATE_EXTENDING or state == STATE_HOLDING or state == STATE_ALIGNING or state == STATE_SHORTENING
  )
  local usedFill = 0
  if useCurveFill then
    local sStart = curBodySBack
    local sEnd = curBodySFront
    local span = math.max(0.05, sEnd - sStart)
    local segCount = math.max(1, math.min(BODY_FILL_MAX, math.ceil(span / BODY_FILL_STEP_U)))
    local step = span / segCount
    for k = 1, segCount do
      local fv = fillViews[k]
      if fv then
        local a0 = sStart + (k - 1) * step
        local a1 = sStart + k * step
        local cx0, cy0 = sampleExtendCurveWithLead(a0)
        local cx1, cy1 = sampleExtendCurveWithLead(a1)
        local wx0 = extendAnchorX + cx0
        local wy0 = math.max(BODY_RADIUS, extendAnchorY + cy0)
        local wx1 = extendAnchorX + cx1
        local wy1 = math.max(BODY_RADIUS, extendAnchorY + cy1)
        local ax, ay = worldToScreen(wx0, wy0)
        local bx, by = worldToScreen(wx1, wy1)
        local dx = bx - ax
        local dy = by - ay
        local len = math.sqrt(dx * dx + dy * dy)
        local angDeg = math.atan(dy, dx) * 180 / math.pi
        fv:SetVisible(true)
        fv:SetAnchoredPosition((ax + bx) * 0.5, (ay + by) * 0.5)
        -- 适当重叠 +12px，确保弯道处无缝隙
        fv:SetSizeDelta(math.max(14, len + 12), 32 * syScale)
        fv:SetLocalRotation(0, 0, angDeg)
      end
    end
    usedFill = segCount
  else
    -- IDLE / DRAWING / TURNING：只用 3 段连接 4 个刚体节点
    for i = 1, BODY_COUNT - 1 do
      local fv = fillViews[i]
      if fv then
        local a = bodies[i]
        local b = bodies[i + 1]
        local ax, ay = worldToScreen(a.x, a.y)
        local bx, by = worldToScreen(b.x, b.y)
        local dx = bx - ax
        local dy = by - ay
        local len = math.sqrt(dx * dx + dy * dy)
        local angDeg = math.atan(dy, dx) * 180 / math.pi
        fv:SetVisible(true)
        fv:SetAnchoredPosition((ax + bx) * 0.5, (ay + by) * 0.5)
        fv:SetSizeDelta(math.max(12, len + 6), 32 * syScale)
        fv:SetLocalRotation(0, 0, angDeg)
      end
    end
    usedFill = BODY_COUNT - 1
  end
  for k = usedFill + 1, BODY_FILL_MAX do
    local fv = fillViews[k]
    if fv then fv:SetVisible(false) end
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
      if useCurveFill and i == BODY_COUNT then
        ang = sampleCurveTangentDeg(curBodySFront)
      elseif useCurveFill and i == 1 then
        ang = sampleCurveTangentDeg(curBodySBack)
      elseif i == BODY_COUNT and (state == STATE_ALIGNING or state == STATE_SHORTENING) then
        ang = shortenHeadAngle
      elseif i <= LOWER_BODY_COUNT and state == STATE_ALIGNING then
        ang = lerp(alignStartAngle[i] or shrinkForwardAngle, shrinkForwardAngle, alignT)
      elseif i <= LOWER_BODY_COUNT and (state == STATE_TURNING or state == STATE_EXTENDING or state == STATE_HOLDING) then
        ang = extendStartAngle[i] or 0
      elseif i < BODY_COUNT then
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
    '状态: %s | 总长: %.2fm (目标 %.2fm) | 速度: %.2fm/s | X: %.2fm | 接地: %s (土狼 %.2fs)\n参数: 生长 %.1f m/s | 收缩 %.1f m/s | 收缩加速 %.1f m/s² | 回弹 %.2f | 转向 %.2fs | 归位 %.2fs',
    state,
    totalLen,
    targetSegLen * (BODY_COUNT - 1),
    lastSpeed,
    camX,
    isGroundedAny and '是' or '否',
    coyoteTimer,
    CONFIG.extendSpeed,
    CONFIG.shrinkSpeed,
    CONFIG.shrinkAccel,
    CONFIG.reboundStrength,
    CONFIG.turnDuration,
    CONFIG.shrinkAlignDuration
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
