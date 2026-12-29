-- Cat.lua：只负责猫猫独有逻辑（画线、伸长、曲线填充、收缩、回弹、皮肤表现）。
-- 物理可调参数统一读 WorldConfig.lua；皮肤配置统一读 UIConfig.lua。
-- 碰墙 / 碰实体事件由 GameRoot 统一对称分发（OnCollideTerrain / OnCollideEntity）。
local C = require('Constant')
local UIConfig = require('UIConfig')
local WC = require('WorldConfig')
local PhysicsLib = require('UIFramework/PhysicsLib')

local CAT_CFG = WC.Cat
local IN_CFG = WC.Input
local BODY_COUNT = CAT_CFG.bodyCount
local LOWER_BODY_COUNT = CAT_CFG.lowerBodyCount
local SEGMENT_LENGTH = CAT_CFG.segLen
local BODY_RADIUS = CAT_CFG.radius
local BODY_MASS = CAT_CFG.mass
local BODY_FILL_MAX = IN_CFG.bodyFillMax
local BODY_FILL_STEP_U = IN_CFG.bodyFillStepU
local MIN_DRAW_DIST_PX = IN_CFG.minDrawDistPx
local MAX_DRAW_POINTS = IN_CFG.maxDrawPoints
local MAX_EXTEND_FACTOR = CAT_CFG.maxExtendFactor
local HOLD_AFTER_EXTEND = CAT_CFG.holdAfterExtend
local SQUASH_AMOUNT_X = CAT_CFG.squashAmountX
local SQUASH_AMOUNT_Y = CAT_CFG.squashAmountY
local SQUASH_DURATION = CAT_CFG.squashDuration
local SQUASH_FREQUENCY = CAT_CFG.squashFrequency
local EXTEND_SPEED = CAT_CFG.extendSpeed
local SHRINK_SPEED = CAT_CFG.shrinkSpeed
local SHRINK_ACCEL = CAT_CFG.shrinkAccel
local TURN_DURATION = CAT_CFG.turnDuration
local ALIGN_DURATION = CAT_CFG.alignDuration

local STATE_IDLE = 'IDLE'
local STATE_DRAWING = 'DRAWING'
local STATE_TURNING = 'TURNING'
local STATE_EXTENDING = 'EXTENDING'
local STATE_HOLDING = 'HOLDING'
local STATE_ALIGNING = 'ALIGNING'
local STATE_SHORTENING = 'SHORTENING'

local ppu = WC.World.ppu
local groundY = WC.World.groundY
local state = STATE_IDLE
local currentSkinId = 'orange'
local built = false
local collidersRef = {}

local bodies = {}
local rigid = {
  cx = -5.5, cy = 0.5, vx = 0, vy = 0, angle = 0, omega = 0,
  bodyCount = BODY_COUNT, segLen = SEGMENT_LENGTH, r = BODY_RADIUS,
  mass = BODY_MASS, gravityScale = CAT_CFG.gravityScale,
  grounded = false, hardLanding = false,
}

local baseUpperLen = SEGMENT_LENGTH * (BODY_COUNT - LOWER_BODY_COUNT)
local baseTotalLen = SEGMENT_LENGTH * (BODY_COUNT - 1)
local drawPtsPx = {}
local drawCount = 0
local drawPtsKeep = {}
local drawCountKeep = 0
local keepDrawLine = false

local extendCurveX, extendCurveY, extendCurveCum = {}, {}, {}
local extendCurveCount = 0
local extendStartTanX, extendStartTanY = 1, 0
local extendUpperStart = baseUpperLen
local extendUpperTarget = baseUpperLen
local extendAnchorX, extendAnchorY = 0, 0
local extendOffsetX, extendOffsetY = 0, 0
local extendStartX, extendStartY, extendStartAngle = {}, {}, {}
local extendTurnFromAngle, extendTurnToAngle = 0, 0
local turnTimer, extendTimer, extendDur, holdTimer, alignTimer = 0, 0, 0.3, 0, 0
local alignStartX, alignStartY, alignStartAngle, alignTargetX, alignTargetY = {}, {}, {}, {}, {}
local shrinkForwardAngle, shrinkSpeedCur = 0, SHRINK_SPEED
local shortenAnchorX, shortenAnchorY, shortenHeadAngle = 0, 0, 0
local shortenTailCursor, shortenMaxTailCursor, shortenS3Start = 0, 0, 0
local curBodySBack, curBodySFront = -SEGMENT_LENGTH, baseUpperLen
local squashTimer = 0
local pendingRebound = false

local bodyViews = {}
local fillViews = {}
local drawSegViews = {}

local function clamp(v, lo, hi) return PhysicsLib.clamp(v, lo, hi) end
local function lerp(a, b, t) return PhysicsLib.lerp(a, b, t) end

local function isKinematicState()
  return state == STATE_TURNING
    or state == STATE_EXTENDING
    or state == STATE_HOLDING
    or state == STATE_ALIGNING
    or state == STATE_SHORTENING
end

local function worldToScreen(wx, wy)
  return wx * ppu, groundY + wy * ppu
end

local function uiPosToCentered(ux, uy)
  local w, h = 1600, 900
  local ok, cw, ch = pcall(function() return game.GetUICanvasSize() end)
  if ok and cw and ch and cw > 0 and ch > 0 then w, h = cw, ch end
  return ux - w * 0.5, uy - h * 0.5
end

local function syncBodiesFromRigid()
  local halfLen = SEGMENT_LENGTH * (BODY_COUNT - 1) * 0.5
  local ca = math.cos(rigid.angle)
  local sa = math.sin(rigid.angle)
  for i = 1, BODY_COUNT do
    local off = (i - 1) * SEGMENT_LENGTH - halfLen
    local b = bodies[i]
    b.x = rigid.cx + ca * off
    b.y = rigid.cy + sa * off
    b.vx = rigid.vx - rigid.omega * sa * off
    b.vy = rigid.vy + rigid.omega * ca * off
    b.r = BODY_RADIUS
    b.mass = BODY_MASS
  end
end

local function setImageColor(ctl, color)
  if ctl == nil then return end
  pcall(function() ctl.imageColor = color end)
end

local function applySkinColors()
  local sk = UIConfig.GetSkin(currentSkinId)
  if sk == nil then return end
  for i = 1, #fillViews do
    setImageColor(fillViews[i], sk.fillColor)
  end
  if bodyViews[1] ~= nil then setImageColor(bodyViews[1], sk.tailColor) end
  for i = 2, BODY_COUNT - 1 do
    if bodyViews[i] ~= nil then setImageColor(bodyViews[i], sk.bodyColor) end
  end
  local head = bodyViews[BODY_COUNT]
  if head ~= nil then
    local face = head:GetChild('Face') or head
    local earL = head:GetChild('EarL')
    local earR = head:GetChild('EarR')
    setImageColor(face, sk.headColor)
    setImageColor(earL, sk.earColor)
    setImageColor(earR, sk.earColor)
  end
end

local function buildViews()
  if built then return end
  local host = script.object
  for i = 1, BODY_FILL_MAX do
    local fv = game.InstantiateClientUIControl(C.Templates.CatFill, host)
    if fv ~= nil then
      fv:SetActive(true)
      fv:SetVisible(false)
      fillViews[i] = fv
    end
  end
  for i = 1, MAX_DRAW_POINTS do
    local dv = game.InstantiateClientUIControl(C.Templates.DrawSeg, host)
    if dv ~= nil then
      dv:SetActive(true)
      dv:SetVisible(false)
      drawSegViews[i] = dv
    end
  end
  for i = 1, BODY_COUNT do
    local tpl = (i == BODY_COUNT) and C.Templates.CatHead or ((i == 1) and C.Templates.CatTail or C.Templates.CatSeg)
    local bv = game.InstantiateClientUIControl(tpl, host)
    if bv ~= nil then
      bv:SetActive(true)
      bv:SetVisible(true)
      bodyViews[i] = bv
    end
  end
  built = true
  applySkinColors()
end

local function sampleExtendCurve(dist)
  if extendCurveCount < 2 then return 0, 0 end
  local total = extendCurveCum[extendCurveCount]
  if dist <= 0 then return extendCurveX[1], extendCurveY[1] end
  if dist >= total then return extendCurveX[extendCurveCount], extendCurveY[extendCurveCount] end
  for i = 2, extendCurveCount do
    if extendCurveCum[i] >= dist then
      local segLen = math.max(0.0001, extendCurveCum[i] - extendCurveCum[i - 1])
      local t = (dist - extendCurveCum[i - 1]) / segLen
      return lerp(extendCurveX[i - 1], extendCurveX[i], t), lerp(extendCurveY[i - 1], extendCurveY[i], t)
    end
  end
  return extendCurveX[extendCurveCount], extendCurveY[extendCurveCount]
end

local function sampleExtendCurveWithLead(dist)
  if dist < 0 then
    return extendCurveX[1] + extendStartTanX * dist, extendCurveY[1] + extendStartTanY * dist
  end
  return sampleExtendCurve(dist)
end

local function sampleCurveTangentDeg(dist)
  local eps = 0.04
  local x1, y1 = sampleExtendCurveWithLead(dist - eps)
  local x2, y2 = sampleExtendCurveWithLead(dist + eps)
  local dx, dy = x2 - x1, y2 - y1
  if dx * dx + dy * dy < 0.000001 then
    return math.atan(extendStartTanY, extendStartTanX) * 180 / math.pi
  end
  return math.atan(dy, dx) * 180 / math.pi
end

local function headHitsTerrain(hx, hy)
  for i = 1, #collidersRef do
    local box = collidersRef[i]
    local hit = PhysicsLib.circleVsAABB(hx, hy, BODY_RADIUS, box)
    if hit then return true, box end
  end
  return false, nil
end

-- 从当前实际伸长到的弧长直接进入收缩阶段（撞墙/台阶时不再继续伸长）
local function enterShrinkNow(reachedUpperLen)
  local head = bodies[BODY_COUNT]
  if reachedUpperLen ~= nil then
    extendUpperTarget = math.max(baseUpperLen, reachedUpperLen)
    curBodySFront = extendUpperTarget
  end
  state = STATE_ALIGNING
  alignTimer = 0
  shortenAnchorX, shortenAnchorY = head.x, head.y
  shrinkForwardAngle = math.atan(extendStartTanY, extendStartTanX) * 180 / math.pi
  local prev = bodies[BODY_COUNT - 1]
  shortenHeadAngle = math.atan(head.y - prev.y, head.x - prev.x) * 180 / math.pi
  alignStartX, alignStartY, alignStartAngle, alignTargetX, alignTargetY = {}, {}, {}, {}, {}
  for i = 1, BODY_COUNT do alignStartX[i], alignStartY[i] = bodies[i].x, bodies[i].y end
  for i = 1, LOWER_BODY_COUNT do
    alignStartAngle[i] = extendStartAngle[i] or shrinkForwardAngle
    alignTargetX[i], alignTargetY[i] = alignStartX[i], alignStartY[i]
  end
  alignTargetX[LOWER_BODY_COUNT] = extendAnchorX
  alignTargetY[LOWER_BODY_COUNT] = extendAnchorY
  alignTargetX[1] = extendAnchorX - extendStartTanX * SEGMENT_LENGTH
  alignTargetY[1] = extendAnchorY - extendStartTanY * SEGMENT_LENGTH
end

local function startExtendFromDraw()
  if drawCount < 2 then return false end
  local cum = { 0 }
  local totalPx = 0
  for i = 2, drawCount do
    local dx = drawPtsPx[i].x - drawPtsPx[i - 1].x
    local dy = drawPtsPx[i].y - drawPtsPx[i - 1].y
    totalPx = totalPx + math.sqrt(dx * dx + dy * dy)
    cum[i] = totalPx
  end
  if totalPx < 16 then return false end

  local maxLenU = baseTotalLen * MAX_EXTEND_FACTOR
  local desiredUpperU = clamp(totalPx / ppu + baseUpperLen, baseUpperLen + 0.25, maxLenU - SEGMENT_LENGTH)
  local scale = (desiredUpperU * ppu) / totalPx
  local ox, oy = drawPtsPx[1].x, drawPtsPx[1].y

  extendCurveX, extendCurveY, extendCurveCum = {}, {}, {}
  extendCurveCount = drawCount
  for i = 1, drawCount do
    extendCurveX[i] = (drawPtsPx[i].x - ox) / ppu * scale
    extendCurveY[i] = (drawPtsPx[i].y - oy) / ppu * scale
    extendCurveCum[i] = cum[i] / ppu * scale
  end

  extendStartTanX, extendStartTanY = 1, 0
  for i = 2, extendCurveCount do
    local dx = extendCurveX[i] - extendCurveX[1]
    local dy = extendCurveY[i] - extendCurveY[1]
    local d = math.sqrt(dx * dx + dy * dy)
    if d > 0.001 then
      extendStartTanX, extendStartTanY = dx / d, dy / d
      break
    end
  end

  extendUpperStart = baseUpperLen
  extendUpperTarget = desiredUpperU
  extendDur = clamp((desiredUpperU - baseUpperLen) / EXTEND_SPEED, 0.12, 0.85)
  extendTimer = 0
  extendAnchorX = bodies[LOWER_BODY_COUNT].x
  extendAnchorY = bodies[LOWER_BODY_COUNT].y
  extendOffsetX, extendOffsetY = 0, 0
  extendStartX, extendStartY, extendStartAngle = {}, {}, {}
  for i = 1, BODY_COUNT do
    extendStartX[i] = bodies[i].x
    extendStartY[i] = bodies[i].y
  end
  for i = 1, LOWER_BODY_COUNT do
    local a, b = bodies[i], bodies[i + 1]
    extendStartAngle[i] = math.atan(b.y - a.y, b.x - a.x) * 180 / math.pi
  end

  local root = bodies[LOWER_BODY_COUNT]
  local upper = bodies[LOWER_BODY_COUNT + 1]
  extendTurnFromAngle = math.atan(upper.y - root.y, upper.x - root.x) * 180 / math.pi
  extendTurnToAngle = math.atan(extendStartTanY, extendStartTanX) * 180 / math.pi
  turnTimer = 0

  keepDrawLine = true
  drawPtsKeep = {}
  drawCountKeep = drawCount
  for i = 1, drawCount do drawPtsKeep[i] = { x = drawPtsPx[i].x, y = drawPtsPx[i].y } end

  state = STATE_TURNING
  return true
end

local function renderCat()
  if not built then return end
  local sxScale, syScale = 1, 1
  if squashTimer > 0 then
    local t = 1 - squashTimer / SQUASH_DURATION
    local decay = 1 - t
    local wave = math.sin(t * SQUASH_FREQUENCY)
    sxScale = 1 + SQUASH_AMOUNT_X * wave * decay
    syScale = 1 - SQUASH_AMOUNT_Y * wave * decay
  end

  -- 1) 预览画线
  local pts, count = nil, 0
  if state == STATE_DRAWING then
    pts, count = drawPtsPx, drawCount
  elseif keepDrawLine and drawCountKeep >= 2 then
    pts, count = drawPtsKeep, drawCountKeep
  end
  for i = 1, MAX_DRAW_POINTS do
    local dv = drawSegViews[i]
    if dv ~= nil then
      if pts ~= nil and i < count then
        local p1, p2 = pts[i], pts[i + 1]
        local dx, dy = p2.x - p1.x, p2.y - p1.y
        local len = math.sqrt(dx * dx + dy * dy)
        dv:SetVisible(true)
        dv:SetAnchoredPosition((p1.x + p2.x) * 0.5, (p1.y + p2.y) * 0.5)
        dv:SetSizeDelta(math.max(8, len + 4), 10)
        dv:SetLocalRotation(0, 0, math.atan(dy, dx) * 180 / math.pi)
      else
        dv:SetVisible(false)
      end
    end
  end

  -- 2) 身体弧长填充池
  local useCurveFill = extendCurveCount >= 2 and (
    state == STATE_EXTENDING or state == STATE_HOLDING or state == STATE_ALIGNING or state == STATE_SHORTENING
  )
  local used = 0
  if useCurveFill then
    local kBase = 0
    -- 伸长/停留期间，s < 0 的后半段必须贴合真实 tail(bodies[1]) -> anchor(bodies[2])，
    -- 不能沿 -extendStartTan 往地下延伸（否则往上画线时会有一截插进地面）。
    if (state == STATE_EXTENDING or state == STATE_HOLDING) and curBodySBack < 0 then
      local fv = fillViews[1]
      if fv ~= nil then
        local ax, ay = worldToScreen(bodies[1].x, bodies[1].y)
        local bx, by = worldToScreen(bodies[2].x, bodies[2].y)
        local dx, dy = bx - ax, by - ay
        fv:SetVisible(true)
        fv:SetAnchoredPosition((ax + bx) * 0.5, (ay + by) * 0.5)
        fv:SetSizeDelta(math.max(12, math.sqrt(dx * dx + dy * dy) + 8), 32 * syScale)
        fv:SetLocalRotation(0, 0, math.atan(dy, dx) * 180 / math.pi)
        kBase = 1
      end
    end

    local sStart = (kBase > 0) and 0 or curBodySBack
    local sEnd = curBodySFront
    local span = math.max(0.05, sEnd - sStart)
    local maxSlots = BODY_FILL_MAX - kBase
    local segCount = math.max(1, math.min(maxSlots, math.ceil(span / BODY_FILL_STEP_U)))
    local step = span / segCount
    for k = 1, segCount do
      local fv = fillViews[kBase + k]
      if fv ~= nil then
        local cx0, cy0 = sampleExtendCurveWithLead(sStart + (k - 1) * step)
        local cx1, cy1 = sampleExtendCurveWithLead(sStart + k * step)
        local wx0, wy0 = extendAnchorX + cx0, extendAnchorY + cy0
        local wx1, wy1 = extendAnchorX + cx1, extendAnchorY + cy1
        -- 防止负向 lead 段插进地面支撑面以下
        if sStart + (k - 1) * step < 0 then
          local sy0 = PhysicsLib.surfaceYAt(wx0, wy0 + 0.5, collidersRef)
          if sy0 > -1e8 then wy0 = math.max(wy0, sy0 + BODY_RADIUS) end
        end
        if sStart + k * step < 0 then
          local sy1 = PhysicsLib.surfaceYAt(wx1, wy1 + 0.5, collidersRef)
          if sy1 > -1e8 then wy1 = math.max(wy1, sy1 + BODY_RADIUS) end
        end
        local ax, ay = worldToScreen(wx0, wy0)
        local bx, by = worldToScreen(wx1, wy1)
        local dx, dy = bx - ax, by - ay
        fv:SetVisible(true)
        fv:SetAnchoredPosition((ax + bx) * 0.5, (ay + by) * 0.5)
        fv:SetSizeDelta(math.max(14, math.sqrt(dx * dx + dy * dy) + 12), 32 * syScale)
        fv:SetLocalRotation(0, 0, math.atan(dy, dx) * 180 / math.pi)
      end
    end
    used = kBase + segCount
  else
    for i = 1, BODY_COUNT - 1 do
      local fv = fillViews[i]
      if fv ~= nil then
        local ax, ay = worldToScreen(bodies[i].x, bodies[i].y)
        local bx, by = worldToScreen(bodies[i + 1].x, bodies[i + 1].y)
        local dx, dy = bx - ax, by - ay
        fv:SetVisible(true)
        fv:SetAnchoredPosition((ax + bx) * 0.5, (ay + by) * 0.5)
        fv:SetSizeDelta(math.max(12, math.sqrt(dx * dx + dy * dy) + 6), 32 * syScale)
        fv:SetLocalRotation(0, 0, math.atan(dy, dx) * 180 / math.pi)
      end
    end
    used = BODY_COUNT - 1
  end
  for k = used + 1, BODY_FILL_MAX do
    if fillViews[k] ~= nil then fillViews[k]:SetVisible(false) end
  end

  -- 3) 4 个猫节点
  for i = 1, BODY_COUNT do
    local bv = bodyViews[i]
    if bv ~= nil then
      local b = bodies[i]
      local sx, sy = worldToScreen(b.x, b.y)
      local ang = 0
      if useCurveFill and i == BODY_COUNT then
        ang = sampleCurveTangentDeg(curBodySFront)
      elseif useCurveFill and i == 1 and state ~= STATE_EXTENDING and state ~= STATE_HOLDING then
        ang = sampleCurveTangentDeg(curBodySBack)
      elseif i < BODY_COUNT then
        ang = math.atan(bodies[i + 1].y - b.y, bodies[i + 1].x - b.x) * 180 / math.pi
      else
        ang = math.atan(b.y - bodies[i - 1].y, b.x - bodies[i - 1].x) * 180 / math.pi
      end
      bv:SetAnchoredPosition(sx, sy)
      bv:SetLocalScale(sxScale, syScale, 1)
      bv:SetLocalRotation(0, 0, ang)
    end
  end
end

-- ===== 对外裸全局接口（供 GameRoot 调用） =====
function InitCat(levelDef, colliders, skinId)
  ppu = WC.World.ppu
  groundY = WC.World.groundY
  collidersRef = colliders or {}
  currentSkinId = skinId or 'orange'

  rigid.cx = levelDef and levelDef.catStartX or -5.5
  rigid.cy = levelDef and levelDef.catStartY or 0.5
  rigid.vx, rigid.vy, rigid.angle, rigid.omega = 0, 0, 0, 0
  rigid.grounded = false
  state = STATE_IDLE
  keepDrawLine = false
  drawPtsPx, drawCount = {}, 0
  squashTimer = 0
  pendingRebound = false

  for i = 1, BODY_COUNT do
    bodies[i] = { x = 0, y = 0, vx = 0, vy = 0, r = BODY_RADIUS, mass = BODY_MASS }
  end
  syncBodiesFromRigid()
  buildViews()
  applySkinColors()
  renderCat()
end

function ApplySkin(skinId)
  currentSkinId = skinId or currentSkinId
  applySkinColors()
end

function OnDrawDown(ux, uy)
  if not built or state ~= STATE_IDLE then return false end
  local cx, cy = uiPosToCentered(ux, uy)
  state = STATE_DRAWING
  keepDrawLine = false
  drawPtsPx = { { x = cx, y = cy } }
  drawCount = 1
  return not rigid.grounded
end

function CancelDraw()
  if state ~= STATE_DRAWING then return end
  state = STATE_IDLE
  drawPtsPx, drawCount = {}, 0
  renderCat()
end

function OnDrawDrag(ux, uy)
  if state ~= STATE_DRAWING or drawCount >= MAX_DRAW_POINTS then return end
  local cx, cy = uiPosToCentered(ux, uy)
  local prev = drawPtsPx[drawCount]
  local dx, dy = cx - prev.x, cy - prev.y
  if dx * dx + dy * dy >= MIN_DRAW_DIST_PX * MIN_DRAW_DIST_PX then
    drawCount = drawCount + 1
    drawPtsPx[drawCount] = { x = cx, y = cy }
  end
end

function OnDrawUp(ux, uy)
  if state ~= STATE_DRAWING then return end
  if ux ~= nil and uy ~= nil and drawCount < MAX_DRAW_POINTS then
    local cx, cy = uiPosToCentered(ux, uy)
    local prev = drawPtsPx[drawCount]
    if (cx - prev.x) ^ 2 + (cy - prev.y) ^ 2 >= 4 then
      drawCount = drawCount + 1
      drawPtsPx[drawCount] = { x = cx, y = cy }
    end
  end
  if not startExtendFromDraw() then
    rigid.vx = rigid.vx + CAT_CFG.tapJumpVx
    rigid.vy = rigid.vy + CAT_CFG.tapJumpVy
    state = STATE_IDLE
  end
  drawPtsPx, drawCount = {}, 0
end

function OnTick(dt, colliders)
  if not built then return end
  collidersRef = colliders or collidersRef
  local head = bodies[BODY_COUNT]

  if state == STATE_TURNING then
    turnTimer = turnTimer + dt
    local t = clamp(turnTimer / TURN_DURATION, 0, 1)
    local diff = extendTurnToAngle - extendTurnFromAngle
    while diff > 180 do diff = diff - 360 end
    while diff < -180 do diff = diff + 360 end
    local rad = (extendTurnFromAngle + diff * t) * math.pi / 180
    local ux, uy = math.cos(rad), math.sin(rad)
    local upperCount = BODY_COUNT - LOWER_BODY_COUNT
    for i = 1, BODY_COUNT do
      if i <= LOWER_BODY_COUNT then
        bodies[i].x, bodies[i].y = extendStartX[i], extendStartY[i]
      else
        local dist = extendUpperStart * (i - LOWER_BODY_COUNT) / upperCount
        bodies[i].x = extendAnchorX + ux * dist
        bodies[i].y = extendAnchorY + uy * dist
      end
      bodies[i].vx, bodies[i].vy = 0, 0
    end
    if t >= 1 then state = STATE_EXTENDING; extendTimer = 0 end

  elseif state == STATE_EXTENDING then
    extendTimer = extendTimer + dt
    local p = clamp(extendTimer / extendDur, 0, 1)
    local prevHx, prevHy = head.x, head.y
    local upperLen = lerp(extendUpperStart, extendUpperTarget, p)
    curBodySBack = -SEGMENT_LENGTH
    curBodySFront = upperLen
    local upperCount = BODY_COUNT - LOWER_BODY_COUNT
    for i = 1, BODY_COUNT do
      if i <= LOWER_BODY_COUNT then
        bodies[i].x = extendStartX[i] + extendOffsetX
        bodies[i].y = extendStartY[i] + extendOffsetY
      else
        local cx, cy = sampleExtendCurve(upperLen * (i - LOWER_BODY_COUNT) / upperCount)
        bodies[i].x = extendAnchorX + cx
        bodies[i].y = extendAnchorY + cy
      end
      bodies[i].vx, bodies[i].vy = 0, 0
    end
    local hitTerrain, hitBox = headHitsTerrain(head.x, head.y)
    if hitTerrain then
      local lo, hi = 0, 1
      if not headHitsTerrain(prevHx, prevHy) then
        for _ = 1, 10 do
          local mid = (lo + hi) * 0.5
          if headHitsTerrain(lerp(prevHx, head.x, mid), lerp(prevHy, head.y, mid)) then hi = mid else lo = mid end
        end
      else
        hi = 0
      end
      local dx = lerp(prevHx, head.x, lo) - head.x
      local dy = lerp(prevHy, head.y, lo) - head.y
      for i = 1, BODY_COUNT do bodies[i].x = bodies[i].x + dx; bodies[i].y = bodies[i].y + dy end
      extendAnchorX = extendAnchorX + dx
      extendAnchorY = extendAnchorY + dy
      extendOffsetX = extendOffsetX + dx
      extendOffsetY = extendOffsetY + dy
      local hitTags = (hitBox and hitBox.tags) or WC.GetTags('Terrain')
      OnCollideTerrain({ source = 'head_extend', tags = hitTags, reachedUpperLen = upperLen })
      if not WC.HasTag(hitTags, WC.Tags.STOP_CAT_EXTEND) and p >= 1 then
        state = STATE_HOLDING; holdTimer = 0; curBodySFront = extendUpperTarget
      end
    elseif p >= 1 then
      state = STATE_HOLDING; holdTimer = 0; curBodySFront = extendUpperTarget
    end

  elseif state == STATE_HOLDING then
    holdTimer = holdTimer + dt
    if holdTimer >= HOLD_AFTER_EXTEND then
      enterShrinkNow(extendUpperTarget)
    end

  elseif state == STATE_ALIGNING then
    alignTimer = alignTimer + dt
    local t = clamp(alignTimer / ALIGN_DURATION, 0, 1)
    for i = 1, LOWER_BODY_COUNT do
      bodies[i].x = lerp(alignStartX[i], alignTargetX[i], t)
      bodies[i].y = lerp(alignStartY[i], alignTargetY[i], t)
    end
    head.x, head.y = shortenAnchorX, shortenAnchorY
    if t >= 1 then
      state = STATE_SHORTENING
      shrinkSpeedCur = SHRINK_SPEED
      shortenTailCursor = 0
      shortenMaxTailCursor = math.max(0, extendUpperTarget - baseUpperLen)
      shortenS3Start = extendUpperTarget * 0.5
    end

  elseif state == STATE_SHORTENING then
    shrinkSpeedCur = shrinkSpeedCur + SHRINK_ACCEL * dt
    shortenTailCursor = shortenTailCursor + shrinkSpeedCur * dt
    local done = shortenTailCursor >= shortenMaxTailCursor
    if done then shortenTailCursor = shortenMaxTailCursor end
    curBodySBack = shortenTailCursor - SEGMENT_LENGTH
    curBodySFront = extendUpperTarget
    local sList = {
      shortenTailCursor - SEGMENT_LENGTH,
      shortenTailCursor,
      math.max(shortenS3Start, shortenTailCursor + SEGMENT_LENGTH),
    }
    for i = 1, BODY_COUNT - 1 do
      local cx, cy = sampleExtendCurveWithLead(sList[i])
      bodies[i].x = extendAnchorX + cx
      bodies[i].y = extendAnchorY + cy
    end
    head.x, head.y = shortenAnchorX, shortenAnchorY
    if done then
      state = STATE_IDLE
      keepDrawLine = false
      pendingRebound = true
      local sx, sy = 0, 0
      for i = 1, BODY_COUNT do sx = sx + bodies[i].x; sy = sy + bodies[i].y end
      rigid.cx, rigid.cy = sx / BODY_COUNT, sy / BODY_COUNT
      rigid.angle = math.atan(head.y - bodies[1].y, head.x - bodies[1].x)
      rigid.vx, rigid.vy, rigid.omega = 0, 0, 0
      rigid.grounded = PhysicsLib.hasGroundSupport(bodies, collidersRef)
      rigid.struggleDone = false
      rigid.struggleDir = nil
      rigid.struggleArmed = false
      rigid.strugglePeakDelta = 0
      rigid.struggleStartAngle = nil
    end
  else
    -- IDLE / DRAWING：统一调用 PhysicsLib 刚体步进
    local hits = PhysicsLib.stepCatRigidBody(rigid, dt, collidersRef)
    if hits ~= nil then OnCollideTerrain(hits[1]) end
    if rigid.hardLanding or (rigid.grounded and pendingRebound) then
      squashTimer = SQUASH_DURATION
      pendingRebound = false
    end
    syncBodiesFromRigid()
  end

  if squashTimer > 0 then squashTimer = math.max(0, squashTimer - dt) end
  renderCat()
  return rigid.grounded
end

function OnCollideTerrain(hitInfo)
  if state == STATE_EXTENDING and hitInfo ~= nil and WC.HasTag(hitInfo.tags, WC.Tags.STOP_CAT_EXTEND) then
    enterShrinkNow(hitInfo.reachedUpperLen)
  end
end

function OnCollideEntity(otherKind, info)
  if info == nil then return end
  -- 统一标签驱动：任何带 STOP_CAT_EXTEND 的实体都会立即打断伸长进入收缩（铁球无此标签，不打断）
  if state == STATE_EXTENDING and WC.HasTag(info.tags, WC.Tags.STOP_CAT_EXTEND) then
    enterShrinkNow(curBodySFront)
  end
  if otherKind == 'IronBall' then
    local maxPush = CAT_CFG.maxImpulsePushPerTick or 0.25
    local dx = clamp(info.dx or 0, -maxPush, maxPush)
    local dy = clamp(info.dy or 0, -maxPush, maxPush)
    if isKinematicState() then
      -- 运动学阶段不能改写旧的 rigid 坐标再 sync（否则会瞬间瞬移/甩飞回旧位置）
      extendAnchorX = extendAnchorX + dx
      extendAnchorY = extendAnchorY + dy
      extendOffsetX = extendOffsetX + dx
      extendOffsetY = extendOffsetY + dy
      shortenAnchorX = shortenAnchorX + dx
      shortenAnchorY = shortenAnchorY + dy
      for i = 1, BODY_COUNT do
        bodies[i].x = bodies[i].x + dx
        bodies[i].y = bodies[i].y + dy
      end
    else
      rigid.cx = rigid.cx + dx
      rigid.cy = rigid.cy + dy
      rigid.vx = rigid.vx + clamp(info.dvx or 0, -4.0, 4.0)
      rigid.vy = rigid.vy + clamp(info.dvy or 0, -4.0, 4.0)
      syncBodiesFromRigid()
    end
  end
end

function GetBodyNodes()
  return bodies
end
