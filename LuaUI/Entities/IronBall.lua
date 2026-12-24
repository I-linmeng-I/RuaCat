-- IronBall.lua：可滚动、可被猫推动的圆形实体。
-- 通用重力/碰撞/质心滚动调用 PhysicsLib.lua；质量/摩擦/弹性参数统一读 WorldConfig.lua。
local WC = require('WorldConfig')
local PhysicsLib = require('UIFramework/PhysicsLib')

local BALL_CFG = WC.IronBall
local ppu = WC.World.ppu
local groundY = WC.World.groundY
local body = {
  x = 0, y = 1, vx = 0, vy = 0, angle = 0, omega = 0,
  r = 0.45,
  mass = BALL_CFG.mass,
  gravityScale = BALL_CFG.gravityScale,
  friction = BALL_CFG.friction,
  bounce = BALL_CFG.bounce,
}

local function syncView()
  local ctl = script.object
  ctl:SetAnchoredPosition(body.x * ppu, groundY + body.y * ppu)
  ctl:SetLocalRotation(0, 0, body.angle * 180 / math.pi)
end

function OnEntityReady(_root, _gameRoot, _levelDef, ctl)
  ppu = WC.World.ppu
  groundY = WC.World.groundY
  local sx = ctl.anchoredPositionX or 0
  local sy = ctl.anchoredPositionY or 0
  local w = ctl.sizeDeltaX or 72
  body.x = sx / ppu
  body.y = (sy - groundY) / ppu
  body.r = (w * 0.5) / ppu
  body.mass = BALL_CFG.mass
  body.gravityScale = BALL_CFG.gravityScale
  body.friction = BALL_CFG.friction
  body.bounce = BALL_CFG.bounce
  body.vx, body.vy, body.angle, body.omega = 0, 0, 0, 0
  syncView()
end

function OnTick(dt, colliders)
  local hits = PhysicsLib.stepCircleBody(body, dt, colliders or {})
  if hits ~= nil then
    OnCollideTerrain(hits[1])
  end
  syncView()
end

function OnCollideTerrain(_hitInfo)
  -- 预留滚动/撞地音效与特效
end

function OnCollideEntity(otherKind, info)
  if otherKind == 'Cat' and info ~= nil then
    local maxPush = WC.Cat.maxImpulsePushPerTick or 0.25
    body.x = body.x + PhysicsLib.clamp(info.dx or 0, -maxPush, maxPush)
    body.y = body.y + PhysicsLib.clamp(info.dy or 0, -maxPush, maxPush)
    body.vx = body.vx + PhysicsLib.clamp(info.dvx or 0, -5.0, 5.0)
    body.vy = body.vy + PhysicsLib.clamp(info.dvy or 0, -5.0, 5.0)
    body.omega = -body.vx / math.max(0.05, body.r)
    syncView()
  end
end

function GetCircleState()
  return body.x, body.y, body.r, body.vx, body.vy, body.mass
end
