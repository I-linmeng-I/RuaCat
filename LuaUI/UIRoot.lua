-- UI 根：唯一全局黑板宿主、唯一导航入口、唯一反向事件订阅者。
local UIConfig = require('UIConfig')
local SLOW = require('WorldConfig').SlowMotion
local Blackboard = require('UIFramework/GlobalBlackboard')
local Nav = require('UIFramework/UINavigation')

local screenDefs = {}
for name, def in pairs(UIConfig.Screens) do
  screenDefs[name] = {
    script = def.script,
    template = UIConfig.Templates[name] or 0,
    kind = def.kind,
    blocksGameInput = def.blocksGameInput,
    hideUnderlying = def.hideUnderlying,
    overlay = def.overlay,
    Buttons = def.Buttons,
  }
end

local bb = Blackboard.new()
local nav = nil
local screens = {}
local blocker = nil
local bootPending = false
local pendingOpen = false
local winElapsed = nil
local finishBoot

local function getScreen(id)
  return screens[id]
end

local function ensureBlocker()
  if blocker ~= nil then return blocker end
  local ctl = script.object:GetChild('UIMask')
  if ctl == nil then error('UI 遮罩容器缺失: UIMask') end
  blocker = ctl
  return blocker
end

-- 子界面脚本在自家 OnInit 里反向登记（父 OnInit 一定早于子 OnInit）。
function RegisterScreen(name, handle)
  local def = screenDefs[name]
  if def == nil then error('UI 界面未登记: ' .. tostring(name)) end
  local ctl = script.object:GetChild(name)
  if ctl == nil then error('UI 界面容器缺失: ' .. name) end
  screens[name] = { id = name, object = ctl, handle = handle, open = false, content = nil }
  if finishBoot then finishBoot() end
end

finishBoot = function()
  if not bootPending then return end
  for id in pairs(screenDefs) do
    if screens[id] == nil then return end
  end
  bootPending = false
  bb.subscribe(script, 'OnGameEvent')
  pendingOpen = true
end

function OnInit()
  script:EnableUpdate(true)
  local mask = ensureBlocker()
  nav = Nav.new(bb, getScreen, screenDefs)
  nav.blocker = mask
  nav.rootHandle = script
  bootPending = true
end

function OnUpdate(dt)
  if nav == nil then return end
  if pendingOpen then
    pendingOpen = false
    nav.request({ action = 'home' })
  end
  -- 胜利已锁定，继续驱动关卡，按未缩放的时间切到结算页。
  if winElapsed then winElapsed = winElapsed + dt end
  nav.updateTop(dt)
  if winElapsed and winElapsed >= SLOW.winShowDuration then
    winElapsed = nil
    local lvl = UIConfig.GetLevel(bb.get('currentLevel'))
    nav.request({ action = 'result', mode = 'win', isLast = lvl.isLast })
  end
end

-- ===== 全局黑板对外 Invoke 接口（跨沙箱唯一真值读写入口） =====
function BBGet(key)
  return bb.get(key)
end

function BBSet(key, value)
  bb.set(key, value)
end

function BBPublish(event, payload)
  bb.publish(event, payload)
end

-- ===== 反向事件（GameRoot / Goal 等通过黑板回调进来） =====
function OnGameEvent(event, payload)
  if nav == nil then return end
  -- 胜利慢动作期间尚未冻结，仍需忽略后续胜负通知。
  if (event == 'level_won' or event == 'level_failed') and (winElapsed ~= nil or bb.get('frozen')) then return end
  if event == 'level_won' then
    local cur = bb.get('currentLevel')
    local lvl = UIConfig.GetLevel(cur)
    local cleared = bb.get('clearedLevels')
    -- GetLevel 找不到关卡会返回第一关，只有 ID 匹配时才能按该配置发奖。
    if lvl.id == cur and not cleared[cur] then
      bb.set('coins', bb.get('coins') + lvl.coinReward)
      cleared[cur] = true
    end
    winElapsed = 0
  elseif event == 'level_failed' then
    nav.request({ action = 'result', mode = 'fail', isLast = false })
  elseif event == 'skin_changed' then
    local gr = screens['GameRoot']
    if gr ~= nil and gr.open and gr.handle ~= nil and gr.handle.Invoke ~= nil then
      gr.handle:Invoke('ApplySkin', payload and payload.skinId or bb.get('currentSkin'))
    end
  end
end

-- ===== 导航与按钮意图 =====
function Navigate(request)
  if nav == nil or request == nil or winElapsed then return end
  nav.request(request)
end

function OnScreenIntent(screenId, index)
  if nav == nil or winElapsed then return end
  if screenId == 'ScreenHome' then
    if index == 1 then
      nav.request({ action = 'level_select' })
    elseif index == 2 then
      nav.request({ action = 'open_skin' })
    end
  elseif screenId == 'ScreenLevelSelect' then
    if index == 1 then
      nav.request({ action = 'start_level', levelId = 1 })
    elseif index == 2 then
      nav.request({ action = 'start_level', levelId = 2 })
    elseif index == 3 then
      nav.request({ action = 'home' })
    end
  elseif screenId == 'ScreenHUD' then
    if index == 1 then
      nav.request({ action = 'pause' })
    elseif index == 2 then
      nav.request({ action = 'open_skin' })
    end
  elseif screenId == 'ScreenPause' then
    if index == 1 then
      nav.request({ action = 'resume' })
    elseif index == 2 then
      nav.request({ action = 'restart_level' })
    elseif index == 3 then
      nav.request({ action = 'level_select' })
    end
  elseif screenId == 'ScreenResult' then
    local mode = bb.get('resultMode')
    if index == 1 then
      local cur = bb.get('currentLevel') or 1
      local nextId = UIConfig.GetNextLevelId(cur)
      if mode == 'win' and nextId ~= nil then
        nav.request({ action = 'start_level', levelId = nextId })
      end
    elseif index == 2 then
      nav.request({ action = 'restart_level' })
    elseif index == 3 then
      nav.request({ action = 'level_select' })
    end
  elseif screenId == 'ScreenSkin' then
    if index == 1 then
      bb.set('currentSkin', 'orange')
      nav.request({ action = 'close_skin' })
    elseif index == 2 then
      bb.set('currentSkin', 'tuxedo')
      nav.request({ action = 'close_skin' })
    elseif index == 3 then
      bb.set('currentSkin', 'sakura')
      nav.request({ action = 'close_skin' })
    elseif index == 4 then
      nav.request({ action = 'close_skin' })
    end
  end
end
