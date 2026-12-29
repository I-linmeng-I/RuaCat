-- 统一物理库（纯函数、无状态、全实体共用）。
-- 提供：重力积分、AABB/圆碰撞检测、4 质点刚体局部支撑力矩、圆-AABB 滚球碰撞、圆-圆对称冲量交换。
local WC = require('WorldConfig')
local M = {}

M.GRAVITY = WC.World.gravity
M.CAT_GRAVITY_SCALE = WC.Cat.gravityScale
M.CONTACT_SLOP = WC.Cat.contactSlop
M.BALANCE_DEADZONE = WC.Cat.balanceDeadzone
M.RIGID_MAX_OMEGA = WC.Cat.rigidMaxOmega

function M.clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

function M.lerp(a, b, t)
  return a + (b - a) * t
end

-- 圆 vs 轴对齐矩形（box = { cx, cy, hw, hh }）
-- 返回：hit, nx, ny, pen（法线由矩形指向圆）
function M.circleVsAABB(cx, cy, r, box)
  local closestX = M.clamp(cx, box.cx - box.hw, box.cx + box.hw)
  local closestY = M.clamp(cy, box.cy - box.hh, box.cy + box.hh)
  local dx = cx - closestX
  local dy = cy - closestY
  local d2 = dx * dx + dy * dy
  if d2 >= r * r then return false, 0, 0, 0 end

  local d = math.sqrt(d2)
  if d > 0.00001 then
    return true, dx / d, dy / d, r - d
  end

  -- 圆心落在矩形内部：沿最近边推出
  local leftPen = (cx - (box.cx - box.hw))
  local rightPen = ((box.cx + box.hw) - cx)
  local botPen = (cy - (box.cy - box.hh))
  local topPen = ((box.cy + box.hh) - cy)
  local minP = topPen
  local nx, ny = 0, 1
  if botPen < minP then minP, nx, ny = botPen, 0, -1 end
  if leftPen < minP then minP, nx, ny = leftPen, -1, 0 end
  if rightPen < minP then minP, nx, ny = rightPen, 1, 0 end
  return true, nx, ny, minP + r
end

-- 收缩结束时只检查支撑，不额外推进刚体。容差覆盖刚好相切的接触点。
function M.hasGroundSupport(nodes, colliders)
  for i = 1, #nodes do
    local node = nodes[i]
    for j = 1, #colliders do
      local hit, _, ny = M.circleVsAABB(node.x, node.y, node.r + M.CONTACT_SLOP, colliders[j])
      if hit and ny > 0.2 then return true end
    end
  end
  return false
end

-- 圆 vs 圆
-- 返回：hit, nx, ny, pen（法线由 B 指向 A）
function M.circleVsCircle(ax, ay, ar, bx, by, br)
  local dx = ax - bx
  local dy = ay - by
  local minDist = ar + br
  local d2 = dx * dx + dy * dy
  if d2 >= minDist * minDist then return false, 0, 0, 0 end
  local d = math.sqrt(d2)
  if d > 0.00001 then
    return true, dx / d, dy / d, minDist - d
  end
  return true, 0, 1, minDist
end

-- 计算某 x 位置下的最高支撑面 Y（供猫刚体局部支撑与站立判断）
function M.surfaceYAt(x, yRef, colliders)
  local best = -1e9
  for i = 1, #colliders do
    local b = colliders[i]
    if x >= b.cx - b.hw and x <= b.cx + b.hw then
      local top = b.cy + b.hh
      if top <= yRef + 0.6 and top > best then
        best = top
      end
    end
  end
  return best
end

-- 单点圆形刚体（如铁球）步进：重力 + 地形碰撞 + 滚动角速度
-- body = { x, y, vx, vy, angle, omega, r, mass, gravityScale, friction, bounce }
-- 返回 hits 数组（供 GameRoot 派发 OnCollideTerrain）
function M.stepCircleBody(body, dt, colliders)
  local g = M.GRAVITY * (body.gravityScale or 1.4)
  body.vy = body.vy - g * dt
  body.x = body.x + body.vx * dt
  body.y = body.y + body.vy * dt
  body.angle = (body.angle or 0) + (body.omega or 0) * dt

  local grounded = false
  local hits = nil
  for i = 1, #colliders do
    local box = colliders[i]
    local hit, nx, ny, pen = M.circleVsAABB(body.x, body.y, body.r, box)
    if hit then
      body.x = body.x + nx * pen
      body.y = body.y + ny * pen
      local vn = body.vx * nx + body.vy * ny
      if vn < 0 then
        local e = body.bounce or 0.15
        body.vx = body.vx - (1 + e) * vn * nx
        body.vy = body.vy - (1 + e) * vn * ny
      end
      if ny > 0.5 then
        grounded = true
        local fric = body.friction or 1.6
        body.vx = body.vx * M.clamp(1 - fric * dt, 0, 1)
        -- 滚动耦合：v = -omega * r
        body.omega = -body.vx / math.max(0.05, body.r)
      end
      if hits == nil then hits = {} end
      hits[#hits + 1] = { nx = nx, ny = ny, pen = pen, box = box }
    end
  end

  if not grounded then
    body.vx = body.vx * M.clamp(1 - 0.15 * dt, 0, 1)
    body.omega = (body.omega or 0) * M.clamp(1 - 0.2 * dt, 0, 1)
  end
  body.grounded = grounded
  return hits
end

-- 4 质点猫刚体步进：重力 + 真实 2D 边角法线 + 库仑切向摩擦 + 腹部朝下自动行走 + 单侧悬空倾覆
-- state = { cx, cy, vx, vy, angle, omega, bodyCount, segLen, r, mass, gravityScale }
function M.stepCatRigidBody(st, dt, colliders)
  local count = st.bodyCount
  local segLen = st.segLen
  local halfLen = segLen * (count - 1) * 0.5
  local g = M.GRAVITY * (st.gravityScale or M.CAT_GRAVITY_SCALE)
  local totalMass = count * st.mass
  local invMass = 1 / totalMass
  local inertia = 0
  for i = 1, count do
    local off = (i - 1) * segLen - halfLen
    inertia = inertia + st.mass * off * off
  end
  local invInertia = 1 / inertia

  local mu = WC.Cat.frictionMu or 0.65
  local driveSpeed = WC.Cat.defaultMoveSpeed or 0
  local driveAccel = WC.Cat.walkDriveAccel or 14.0
  local walkMinCos = WC.Cat.walkMinCos or 0.35

  st.vy = st.vy - g * dt
  st.cx = st.cx + st.vx * dt
  st.cy = st.cy + st.vy * dt
  st.angle = st.angle + st.omega * dt
  while st.angle > math.pi do st.angle = st.angle - 2 * math.pi end
  while st.angle <= -math.pi do st.angle = st.angle + 2 * math.pi end

  local ca = math.cos(st.angle)
  local sa = math.sin(st.angle)
  local bellyDown = (ca > walkMinCos)

  local contactCount = 0
  local supportCount = 0
  local minRx = math.huge
  local maxRx = -math.huge
  local preVy = st.vy

  local sumDvx = 0
  local sumDvy = 0
  local sumDomega = 0
  local sumJnUp = 0
  local maxPushPosX, minPushNegX = 0, 0
  local maxPushPosY, minPushNegY = 0, 0
  local hits = nil

  for i = 1, count do
    local off = (i - 1) * segLen - halfLen
    local rx = ca * off
    local ry = sa * off
    local bx = st.cx + rx
    local by = st.cy + ry

    -- 支撑容差检测（用于平躺吸附与悬空力臂区间）
    local sy = M.surfaceYAt(bx, by, colliders)
    if sy > -1e8 then
      local penSupport = (sy + st.r) - by
      if penSupport >= -M.CONTACT_SLOP then
        supportCount = supportCount + 1
        if rx < minRx then minRx = rx end
        if rx > maxRx then maxRx = rx end
      end
    end

    -- 真实 2D 圆-矩形碰撞（保留边角斜向法线 nx, ny）
    for ci = 1, #colliders do
      local box = colliders[ci]
      local hit, nx, ny, pen = M.circleVsAABB(bx, by, st.r, box)
      if hit then
        contactCount = contactCount + 1
        if ny > 0.2 then
          supportCount = supportCount + 1
          if rx < minRx then minRx = rx end
          if rx > maxRx then maxRx = rx end
        end

        -- 汇总位置分离（同方向取最大穿透，避免 4 点叠加顶飞）
        local px, py = nx * pen, ny * pen
        if px > maxPushPosX then maxPushPosX = px end
        if px < minPushNegX then minPushNegX = px end
        if py > maxPushPosY then maxPushPosY = py end
        if py < minPushNegY then minPushNegY = py end

        -- 接触点线速度
        local pvx = st.vx - st.omega * ry
        local pvy = st.vy + st.omega * rx

        -- 1) 法向冲量 jn
        local vn = pvx * nx + pvy * ny
        local rCrossN = rx * ny - ry * nx
        local kN = invMass + rCrossN * rCrossN * invInertia
        local jn = 0
        if vn < 0 then
          jn = -vn / kN
        end
        if ny > 0 then
          sumJnUp = sumJnUp + jn * ny
        end

        -- 2) 切向库仑摩擦 + 腹部朝下脚部驱动（切线 t = (ny, -nx)，平地时指向 +X）
        local tx, ty = ny, -nx
        local vt = pvx * tx + pvy * ty
        local rCrossT = rx * ty - ry * tx
        local kT = invMass + rCrossT * rCrossT * invInertia
        -- 正压力载荷基线：兼顾离散帧位置支撑，保证斜边正压力小则打滑、平地压实则抓地
        local normalLoad = math.max(jn, math.max(0, ny) * (totalMass * g * dt / count))
        local maxFriction = mu * normalLoad
        local jt = 0
        if bellyDown and driveSpeed > 0 and ny > 0.25 and vt < driveSpeed then
          local want = math.min((driveSpeed - vt) / kT, (driveAccel * dt) / kT)
          jt = M.clamp(want, -maxFriction, maxFriction)
        else
          jt = M.clamp(-vt / kT, -maxFriction, maxFriction)
        end

        local impX = jn * nx + jt * tx
        local impY = jn * ny + jt * ty
        sumDvx = sumDvx + impX * invMass
        sumDvy = sumDvy + impY * invMass
        sumDomega = sumDomega + (rx * impY - ry * impX) * invInertia

        if hits == nil then hits = {} end
        hits[#hits + 1] = { nx = nx, ny = ny, pen = pen, box = box, bodyIdx = i }
      end
    end
  end

  if contactCount > 0 then
    st.vx = st.vx + sumDvx / contactCount
    st.vy = st.vy + sumDvy / contactCount
    st.omega = st.omega + sumDomega / contactCount
    st.cx = st.cx + maxPushPosX + minPushNegX
    st.cy = st.cy + maxPushPosY + minPushNegY
  end

  local grounded = (contactCount > 0 and maxPushPosY > 0)
  if grounded then
    local supportRx = 0
    if supportCount > 0 then
      if minRx > M.BALANCE_DEADZONE then
        supportRx = minRx
      elseif maxRx < -M.BALANCE_DEADZONE then
        supportRx = maxRx
      end
    end
    if supportRx ~= 0 then
      -- 仅补齐未被法向速度冲量覆盖的悬空重力力矩（避免双倍计入）
      local avgJnUp = sumJnUp / math.max(1, contactCount)
      local remImpulse = math.max(0, totalMass * g * dt - avgJnUp)
      st.omega = st.omega + supportRx * remImpulse * invInertia
      st.omega = st.omega * M.clamp(1 - 2.4 * dt, 0, 1)
    else
      local isUpsideDown = (ca < -0.25)
      if not isUpsideDown then
        -- 侧倒/微歪：柔和 PD 翻回正面（angle = 0）
        if ca > 0.6 then
          -- 真正翻回接近正面时才复位挣扎状态
          st.struggleDone = false
          st.struggleDir = nil
          st.struggleArmed = false
          st.strugglePeakDelta = 0
          st.struggleStartAngle = nil
        end
        local err = -st.angle
        local gKp = WC.Cat.groundRightingKp or 12.0
        local gKd = WC.Cat.groundRightingKd or 3.2
        local gMax = WC.Cat.groundRightingMax or 18.0
        local accel = M.clamp(err * gKp - st.omega * gKd, -gMax, gMax)
        st.omega = st.omega + accel * dt
        if math.abs(st.angle) < 0.06 and math.abs(st.omega) < 0.35 and math.abs(st.vy) < 0.6 then
          st.angle = 0
          st.omega = 0
          if st.vy < 0 then st.vy = 0 end
        end
      else
        -- 背朝下：无固定计时器、无硬次数；单次摆幅小于阈值（只剩小小蠕动）就自然放弃挣扎
        local sAccel = WC.Cat.groundStruggleAccel or 30.0
        local sDamp = WC.Cat.groundStruggleDamp or 1.6
        local minSwing = WC.Cat.groundStruggleMinSwing or 0.22
        if st.struggleDir == nil then
          st.struggleDir = (st.angle >= 0) and -1 or 1
          st.struggleArmed = false
          st.struggleStartAngle = st.angle
          st.strugglePeakDelta = 0
        end

        if not st.struggleDone then
          -- 追踪本次挣扎相对于起始角度的最大摆幅（处理 ±π 环绕）
          local d = st.angle - (st.struggleStartAngle or st.angle)
          while d > math.pi do d = d - 2 * math.pi end
          while d <= -math.pi do d = d + 2 * math.pi end
          local absD = math.abs(d)
          if absD > (st.strugglePeakDelta or 0) then
            st.strugglePeakDelta = absD
          end

          local dirSpeed = st.omega * st.struggleDir
          if dirSpeed > 1.0 then
            st.struggleArmed = true
          elseif st.struggleArmed and dirSpeed <= 0.15 then
            if (st.strugglePeakDelta or 0) < minSwing then
              -- 这次挣扎没怎么起来（小小蠕动）→ 放弃挣扎
              st.struggleDone = true
            else
              st.struggleDir = -st.struggleDir
              st.struggleStartAngle = st.angle
              st.strugglePeakDelta = 0
              st.struggleArmed = false
            end
          end
          st.omega = st.omega + (st.struggleDir * sAccel - st.omega * sDamp) * dt
        else
          -- 已放弃挣扎：强阻尼平稳躺平
          st.omega = st.omega * M.clamp(1 - 14.0 * dt, 0, 1)
          if math.abs(math.sin(st.angle)) < 0.09 and math.abs(st.omega) < 0.5 and math.abs(st.vy) < 0.8 then
            st.angle = (st.angle >= 0) and math.pi or -math.pi
            st.omega = 0
            if st.vy < 0 then st.vy = 0 end
          end
        end
      end
    end
    st.omega = M.clamp(st.omega, -M.RIGID_MAX_OMEGA, M.RIGID_MAX_OMEGA)
  else
    -- 空中：不因短暂弹离地面 1~2 帧就清零 struggleCount（由玩家下次画线/落正时清零）
    local err = -st.angle
    local aKp = WC.Cat.airRightingKp or 14.0
    local aKd = WC.Cat.airRightingKd or 4.2
    st.omega = st.omega + (err * aKp - st.omega * aKd) * dt
    st.omega = M.clamp(st.omega, -M.RIGID_MAX_OMEGA, M.RIGID_MAX_OMEGA)
    st.vx = st.vx * M.clamp(1 - WC.Cat.airDragVx * dt, 0, 1)
  end

  st.grounded = grounded
  st.hardLanding = (grounded and preVy < -1.8)
  return hits
end

-- 圆-圆对称冲量响应（供猫节点 ↔ 铁球等动态实体碰撞共用）
function M.resolveCircleImpulse(ax, ay, avx, avy, amass, bx, by, bvx, bvy, bmass, nx, ny, pen, restitution)
  local invA = 1 / math.max(0.01, amass)
  local invB = 1 / math.max(0.01, bmass)
  local invSum = invA + invB

  -- 位置分离
  local corr = pen / invSum
  local daX = nx * corr * invA
  local daY = ny * corr * invA
  local dbX = -nx * corr * invB
  local dbY = -ny * corr * invB

  -- 相对速度法向冲量
  local rvx = avx - bvx
  local rvy = avy - bvy
  local vn = rvx * nx + rvy * ny
  local j = 0
  if vn < 0 then
    local e = restitution or 0.35
    j = -(1 + e) * vn / invSum
  end
  return daX, daY, dbX, dbY, j * nx * invA, j * ny * invA, -j * nx * invB, -j * ny * invB
end

return M
