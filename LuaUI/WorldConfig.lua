-- 运行时 / 物理参数单一配置表（与 SkiAdventure 的 WorldConfig 习惯一致）。
-- 所有可调物理参数（重力、猫质量/速度/回弹、铁球质量/摩擦/弹性、画线采样等）统一放在这里。
local M = {}

M.World = {
  gravity = 9.81,
  fixedDt = 1 / 60,
  maxFrameDt = 0.05,
  ppu = 80,           -- 1 世界单位 = 80px
  groundY = -220,     -- 世界 y = 0 对应的屏幕中心偏移 px
  fallLimitY = -6.5,  -- 掉出该高度判失败
}

-- 缓动和通关展示均按真实秒计时。
M.SlowMotion = {
  drawScale = 0.35,
  drawDuration = 0.12,
  recoverDuration = 0.16,
  winScale = 0.1,
  winDuration = 0.2,
  winShowDuration = 1.5, -- 从碰到终点到进入结算的总秒数，含减速缓动
}

M.Cat = {
  bodyCount = 4,
  lowerBodyCount = 2,
  segLen = 0.5,
  radius = 0.28,
  mass = 0.25,            -- 单段猫身质量（总质量 = bodyCount * mass）
  gravityScale = 1.7,
  extendSpeed = 6.5,      -- 伸长速度（世界单位/s）
  shrinkSpeed = 5.5,      -- 收缩初速度（世界单位/s）
  shrinkAccel = 18.0,     -- 收缩加速度（世界单位/s²）
  turnDuration = 0.06,    -- 伸长前转向时长（s）
  alignDuration = 0.05,   -- 收缩前归位时长（s）
  holdAfterExtend = 0.14, -- 伸长到位停留时长（s）
  maxExtendFactor = 4.5,  -- 最大延长倍率
  squashAmountX = 0.15,
  squashAmountY = 0.20,
  squashDuration = 0.35,
  squashFrequency = 18.0,
  contactSlop = 0.025,
  balanceDeadzone = 0.04,
  rigidMaxOmega = 12.0,
  airRightingKp = 14.0,      -- 空中翻正弹性（肚子朝下、脸朝右，对齐 angleReturnMagnification 手感）
  airRightingKd = 4.2,       -- 空中翻正阻尼（防止转过头狂甩）
  groundRightingKp = 12.0,   -- 侧倒/微歪时的柔和翻正弹性
  groundRightingKd = 3.2,    -- 落地翻正阻尼
  groundRightingMax = 18.0,  -- 落地翻正最大角加速度上限
  groundStruggleAccel = 30.0,    -- 背朝下挣扎角加速度（力度决定摆幅）
  groundStruggleDamp = 1.6,      -- 背朝下挣扎阻尼（越小越 Q 弹，越大衰竭越快）
  groundStruggleMinSwing = 0.22, -- 单次挣扎最小摆幅（弧度，≈12.6°；小于此值说明只剩微弱蠕动，直接放弃）
  frictionMu = 0.65,         -- 库仑摩擦系数（决定边角打滑与脚部最大牵引）
  defaultMoveSpeed = 3.0,    -- 正面朝下接地时的自动前进速度（世界单位/s，0 = 关闭自动走）
  walkDriveAccel = 14.0,     -- 自动前进驱动加速度（受摩擦上限约束）
  walkMinCos = 0.35,         -- 判定腹部朝下可自动走的最小 cos(angle)（翻面背部着地不走）
  airDragVx = 0.2,
  airDragOmega = 0.5,
  tapJumpVx = 2.0,
  tapJumpVy = 3.2,
  maxImpulsePushPerTick = 0.25, -- 单帧实体推开最大位移（防穿模/飞出）
}

M.IronBall = {
  mass = 0.65,            -- 铁球质量
  gravityScale = 1.4,
  friction = 1.4,
  bounce = 0.2,
  catRestitution = 0.35,  -- 与猫碰撞时的恢复系数
}

M.Input = {
  minDrawDistPx = 10,
  maxDrawPoints = 48,
  bodyFillMax = 36,
  bodyFillStepU = 0.14,
}

-- 实体标签位掩码（Lua 5.3 无位运算符，用 2 的幂 + 算术判断）
M.Tags = {
  STOP_CAT_EXTEND = 1, -- 猫伸长时碰到该类实体 → 立即停止伸长并直接进入收缩阶段（墙/地面/台阶）
  SOLID           = 2, -- 刚体阻挡
  DYNAMIC         = 4, -- 动态物理实体（铁球等）
  GOAL            = 8, -- 通关区
}

-- 按实体种类默认分配标签（石头/铁球没有 STOP_CAT_EXTEND，天然不会打断猫伸长）
M.TagByKind = {
  Terrain  = M.Tags.STOP_CAT_EXTEND + M.Tags.SOLID,
  IronBall = M.Tags.SOLID + M.Tags.DYNAMIC,
  Goal     = M.Tags.GOAL,
}

function M.HasTag(mask, tag)
  if mask == nil or tag == nil or tag == 0 then return false end
  return (mask % (tag * 2)) >= tag
end

function M.GetTags(kind)
  return M.TagByKind[kind] or 0
end

return M
