-- 共用换肤弹窗（modal）：主界面与游玩中共用同一宿主。
-- 点任意已拥有皮肤立即换上并关闭回原界面；直接点关闭保留当前皮肤。
local Router = require('UIFramework/UIButtonRouter')
local UIConfig = require('UIConfig')

local rt = { id = 'ScreenSkin', rootHandle = nil, content = nil }
local state = {
  { button = 'Skin1Button', enabled = true },
  { button = 'Skin2Button', enabled = true },
  { button = 'Skin3Button', enabled = true },
  { button = 'CloseButton', enabled = true },
}

rt.dispatchClick = function(index)
  if rt.rootHandle ~= nil then
    rt.rootHandle:Invoke('OnScreenIntent', rt.id, index)
  end
end

function OnInit()
  script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', rt.id, script)
end

function OnOpen(params)
  rt.rootHandle = params.rootHandle
  rt.content = params.content
  Router.apply(rt, rt.content, state)
  local curSkin = rt.rootHandle and rt.rootHandle:Invoke('BBGet', 'currentSkin') or 'orange'
  local sk = UIConfig.GetSkin(curSkin)
  local txt = rt.content:GetChild('CurrentText')
  if txt ~= nil then
    pcall(function() txt.text = '当前皮肤: ' .. (sk and sk.name or curSkin) end)
  end
end

function OnClose()
  Router.clear(rt)
  rt.content = nil
end
