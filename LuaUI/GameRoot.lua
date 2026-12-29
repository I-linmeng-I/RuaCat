-- GameRoot：运行时本身就是一层 primary UI。
-- 职责：
--   1. 打开时从 GlobalBlackboard 读 currentLevel → 查 LevelConfig → 实例化关卡模板控件
--   2. 遍历子节点：Terrain* 汇总为独立碰撞箱数组 colliders[]；事件实体按名登记到 entityLists[kind]
--   3. 抓 DrawBoard 画线输入，转发给 Cat.lua
--   4. 每帧固定步长驱动 OnTick(dt)，并执行对称碰撞分发（OnCollideTerrain / 双方 OnCollideEntity）
local C = require('Constant')
local UIConfig = require('UIConfig')
local WC = require('WorldConfig')
local PhysicsLib = require('UIFramework/PhysicsLib')

local FIXED_DT = WC.World.fixedDt
local MAX_FRAME_DT = WC.World.maxFrameDt
local SLOW = WC.SlowMotion

local rootHandle = nil
local content = nil
local drawBoard = nil
local catObj = nil
local catHandle = nil
local levelContainer = nil
local levelDef = nil

local colliders = {}
local entityLists = {} -- kind -> { { ctl, handle, kind, box/body }, ... }
local scanned = false
local simAccum = 0
local won = false
local airDrawing = false
local scaleTween = nil

local function easeTimeScale(target, duration)
  scaleTween = {
    start = rootHandle:Invoke('BBGet', 'timeScale'),
    target = target, elapsed = 0, duration = duration,
  }
end

local function advanceTimeScale(dt)
  local tween = scaleTween
  if not tween then return rootHandle:Invoke('BBGet', 'timeScale') end
  tween.elapsed = tween.elapsed + dt
  local t = math.min(tween.elapsed / tween.duration, 1)
  local scale = PhysicsLib.lerp(tween.start, tween.target, t * t * (3 - 2 * t))
  if t == 1 then
    scale = tween.target
    scaleTween = nil
  end
  rootHandle:Invoke('BBSet', 'timeScale', scale)
  return scale
end

local function endAirDrawing()
  if not airDrawing then return end
  airDrawing = false
  easeTimeScale(1, SLOW.recoverDuration)
end

-- 判断控件名所属的事件实体种类
local function detectEntityKind(name)
  if name == nil then return nil end
  if name == 'Goal' or name:sub(1, 4) == 'Goal' then return 'Goal' end
  if name == 'IronBall' or name:sub(1, 8) == 'IronBall' then return 'IronBall' end
  return nil
end

local function isTerrainName(name)
  if name == nil then return false end
  return name == 'Terrain' or name:sub(1, 7) == 'Terrain'
end

local function screenToWorld(sx, sy)
  local ppu = WC.World.ppu
  local groundY = WC.World.groundY
  return sx / ppu, (sy - groundY) / ppu
end

local function readControlBox(ctl)
  local sx = ctl.anchoredPositionX or 0
  local sy = ctl.anchoredPositionY or 0
  local w = ctl.sizeDeltaX or 0
  local h = ctl.sizeDeltaY or 0
  local wx, wy = screenToWorld(sx, sy)
  local ppu = WC.World.ppu
  return { cx = wx, cy = wy, hw = (w * 0.5) / ppu, hh = (h * 0.5) / ppu, ctl = ctl, kind = 'Terrain', tags = WC.GetTags('Terrain') }
end

local function clearLevel()
  if levelContainer ~= nil then
    if levelContainer.alive ~= false then
      game.DestroyClientUIControl(levelContainer)
    end
    levelContainer = nil
  end
  colliders = {}
  entityLists = {}
  scanned = false
  won = false
  airDrawing = false
  scaleTween = nil
  rootHandle:Invoke('BBSet', 'timeScale', 1)
end

local function scanLevelChildren()
  if levelContainer == nil then return end
  colliders = {}
  entityLists = {}

  local children = levelContainer:GetChildren() or {}
  for i = 1, #children do
    local ch = children[i]
    local name = ch.name or ''
    if isTerrainName(name) then
      colliders[#colliders + 1] = readControlBox(ch)
    else
      local kind = detectEntityKind(name)
      if kind ~= nil then
        local handle = C.GetScript(ch, 'Entities/' .. kind)
        if entityLists[kind] == nil then entityLists[kind] = {} end
        local entry = {
          ctl = ch,
          handle = handle,
          kind = kind,
          name = name,
          box = readControlBox(ch),
          active = true,
        }
        entityLists[kind][#entityLists[kind] + 1] = entry
        if handle ~= nil and handle.Invoke ~= nil then
          handle:Invoke('OnEntityReady', rootHandle, script, levelDef, ch)
        end
      end
    end
  end
  scanned = true
end

local function loadLevel(levelId)
  clearLevel()
  levelDef = UIConfig.GetLevel(levelId)
  if content == nil or levelDef == nil then return end

  local tpl = levelDef.template
  if tpl == nil or tpl == 0 then
    error('关卡模板未配置: level=' .. tostring(levelId))
  end

  local host = content:GetChild('LevelHost') or content
  levelContainer = game.InstantiateClientUIControl(tpl, host)
  if levelContainer ~= nil then
    levelContainer:SetActive(true)
    -- 让关卡层保持在 Cat 和 DrawBoard 下面（siblingIndex 越大越靠上）
    pcall(function() levelContainer:SetAsFirstSibling() end)
  end

  -- 立即扫描一次纯几何地形；脚本句柄在首帧 OnUpdate 再补扫（防子脚本 OnInit 未就绪）
  scanned = false
end

local function bindDrawBoard()
  if drawBoard == nil then return end
  local function canDraw()
    return scanned and not won and catHandle ~= nil and not rootHandle:Invoke('BBGet', 'paused')
  end
  local function down(ev)
    if not canDraw() then return end
    local ux, uy = ev:GetUIPos()
    if catHandle:Invoke('OnDrawDown', ux, uy) then
      airDrawing = true
      easeTimeScale(SLOW.drawScale, SLOW.drawDuration)
    end
  end
  local function drag(ev)
    if not canDraw() then return end
    local ux, uy = ev:GetUIPos()
    catHandle:Invoke('OnDrawDrag', ux, uy)
  end
  local function up(ev)
    if not canDraw() then return end
    local ux, uy = ev:GetUIPos()
    catHandle:Invoke('OnDrawUp', ux, uy)
    endAirDrawing()
  end
  local events = Enum.CursorEventType
  drawBoard:AddCursorEventListener(events.CursorDown, down)
  drawBoard:AddCursorEventListener(events.CursorBeginDrag, drag)
  drawBoard:AddCursorEventListener(events.CursorDrag, drag)
  drawBoard:AddCursorEventListener(events.CursorEndDrag, up)
  drawBoard:AddCursorEventListener(events.CursorUp, up)
end

local function getCatNodes()
  if catHandle == nil or catHandle.Invoke == nil then return nil end
  return catHandle:Invoke('GetBodyNodes')
end

-- 对称分发：实体 ↔ 猫 碰撞检测
local function dispatchCollisions()
  local nodes = getCatNodes()
  if type(nodes) ~= 'table' or #nodes == 0 then return end

  -- 1) Goal ↔ Cat
  local goals = entityLists['Goal']
  if goals ~= nil and not won then
    for i = 1, #goals do
      local g = goals[i]
      if g.active and g.box ~= nil then
        for bi = 1, #nodes do
          local n = nodes[bi]
          local hit, nx, ny, pen = PhysicsLib.circleVsAABB(n.x, n.y, n.r, g.box)
          if hit then
            won = true
            airDrawing = false
            catHandle:Invoke('CancelDraw')
            easeTimeScale(SLOW.winScale, SLOW.winDuration)
            local infoForCat = { kind = 'Goal', nx = nx, ny = ny, pen = pen }
            local infoForGoal = { kind = 'Cat', nx = -nx, ny = -ny, pen = pen }
            if catHandle ~= nil then catHandle:Invoke('OnCollideEntity', 'Goal', infoForCat) end
            if g.handle ~= nil then g.handle:Invoke('OnCollideEntity', 'Cat', infoForGoal) end
            return
          end
        end
      end
    end
  end

  -- 2) IronBall ↔ Cat（对称冲量分发给双方！）
  local balls = entityLists['IronBall']
  if balls ~= nil then
    for i = 1, #balls do
      local ball = balls[i]
      if ball.active and ball.handle ~= nil then
        local bx, by, br, bvx, bvy, bmass = ball.handle:Invoke('GetCircleState')
        if bx ~= nil then
          for bi = 1, #nodes do
            local n = nodes[bi]
            local hit, nx, ny, pen = PhysicsLib.circleVsCircle(n.x, n.y, n.r, bx, by, br)
            if hit then
              local daX, daY, dbX, dbY, dvax, dvay, dvbx, dvby = PhysicsLib.resolveCircleImpulse(
                n.x, n.y, n.vx, n.vy, n.mass or WC.Cat.mass,
                bx, by, bvx, bvy, bmass or WC.IronBall.mass,
                nx, ny, pen, WC.IronBall.catRestitution
              )
              local ballTags = WC.GetTags('IronBall')
              if catHandle ~= nil then
                catHandle:Invoke('OnCollideEntity', 'IronBall', {
                  tags = ballTags,
                  nx = nx, ny = ny, pen = pen,
                  dx = daX, dy = daY, dvx = dvax, dvy = dvay,
                })
              end
              ball.handle:Invoke('OnCollideEntity', 'Cat', {
                tags = WC.Tags.DYNAMIC + WC.Tags.SOLID,
                nx = -nx, ny = -ny, pen = pen,
                dx = dbX, dy = dbY, dvx = dvbx, dvy = dvby,
              })
              break
            end
          end
        end
      end
    end
  end
end

local function stepWorld(dt)
  if not scanned then
    scanLevelChildren()
    -- 扫完后把碰撞箱下发给 Cat，并通知初始皮肤
    if catHandle ~= nil then
      local skinId = rootHandle and rootHandle:Invoke('BBGet', 'currentSkin') or 'orange'
      catHandle:Invoke('InitCat', levelDef, colliders, skinId)
    end
  end

  -- 1) 派发 OnTick(dt) 给 Cat 与所有动态实体
  if catHandle ~= nil then
    local grounded = catHandle:Invoke('OnTick', dt, colliders)
    if grounded then endAirDrawing() end
  end
  local balls = entityLists['IronBall']
  if balls ~= nil then
    for i = 1, #balls do
      local b = balls[i]
      if b.active and b.handle ~= nil then
        b.handle:Invoke('OnTick', dt, colliders)
      end
    end
  end

  -- 2) 对称实体碰撞分发
  dispatchCollisions()
  if won then return end

  -- 3) 掉出屏幕底部 → 失败结算
  local nodes = getCatNodes()
  if type(nodes) == 'table' and nodes[1] ~= nil and nodes[1].y < WC.World.fallLimitY then
    rootHandle:Invoke('BBPublish', 'level_failed', { reason = 'fall' })
  end
end

-- ===== UI 生命周期（裸全局） =====
function OnInit()
  script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', 'GameRoot', script)
end

function OnOpen(params)
  rootHandle = params.rootHandle
  content = params.content
  drawBoard = content:GetChild('DrawBoard')
  catObj = content:GetChild('Cat')
  catHandle = catObj and C.GetScript(catObj, 'Entities/Cat') or nil
  simAccum = 0

  bindDrawBoard()
  local lvlId = (params.levelId) or (rootHandle and rootHandle:Invoke('BBGet', 'currentLevel')) or 1
  loadLevel(lvlId)
end

function OnSuspend()
  -- 弹窗可能截走抬手事件，取消未完成的笔画。
  if catHandle ~= nil then catHandle:Invoke('CancelDraw') end
  endAirDrawing()
end

function OnResume()
end

function OnClose()
  clearLevel()
  content = nil
  drawBoard = nil
  catObj = nil
  catHandle = nil
  simAccum = 0
end

function OnUpdateTick(dt)
  -- 保留每秒 60 次的画线和实体刷新节奏，只缩放每步推进的物理时间。
  local scale = advanceTimeScale(dt)
  simAccum = simAccum + PhysicsLib.clamp(dt, 0, MAX_FRAME_DT)
  while simAccum >= FIXED_DT do
    simAccum = simAccum - FIXED_DT
    stepWorld(FIXED_DT * scale)
  end
end

function ApplySkin(skinId)
  if catHandle ~= nil and catHandle.Invoke ~= nil then
    catHandle:Invoke('ApplySkin', skinId)
  end
end

function GetLevelName()
  return levelDef and levelDef.name or ''
end
