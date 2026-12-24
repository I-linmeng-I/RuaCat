-- ScreenHUD：覆盖在 GameRoot 之上的 HUD 层（不挡画线输入）。
-- 显示当前关卡名、暂停按钮、更换皮肤按钮。稳态仅在数值变化时写文本。
local Router = require('UIFramework/UIButtonRouter')
local UIConfig = require('UIConfig')

local rt = { id = 'ScreenHUD', rootHandle = nil, content = nil }
local state = {
  { button = 'PauseButton', enabled = true },
  { button = 'SkinButton', enabled = true },
}
local lastLevel = -1
local pollAccum = 0

rt.dispatchClick = function(index)
  if rt.rootHandle ~= nil then
    rt.rootHandle:Invoke('OnScreenIntent', rt.id, index)
  end
end

local function refreshText()
  if rt.content == nil or rt.rootHandle == nil then return end
  local curLevel = rt.rootHandle:Invoke('BBGet', 'currentLevel') or 1
  if curLevel ~= lastLevel then
    lastLevel = curLevel
    local lvl = UIConfig.GetLevel(curLevel)
    local lt = rt.content:GetChild('LevelText')
    if lt ~= nil then
      pcall(function() lt.text = lvl and lvl.name or ('第 ' .. tostring(curLevel) .. ' 关') end)
    end
  end
end

function OnInit()
  script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', rt.id, script)
end

function OnOpen(params)
  rt.rootHandle = params.rootHandle
  rt.content = params.content
  lastLevel = -1
  pollAccum = 0
  Router.apply(rt, rt.content, state)
  refreshText()
end

function OnUpdateTick(dt)
  pollAccum = pollAccum + (dt or 0)
  if pollAccum >= 0.1 then
    pollAccum = 0
    refreshText()
  end
end

function OnClose()
  Router.clear(rt)
  rt.content = nil
end
