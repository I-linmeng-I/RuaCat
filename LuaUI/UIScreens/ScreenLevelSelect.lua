-- 选关页：选择第 1 / 2 关，或返回主界面。
local Router = require('UIFramework/UIButtonRouter')

local rt = { id = 'ScreenLevelSelect', rootHandle = nil, content = nil }
local state = {
  { button = 'Level1Button', enabled = true },
  { button = 'Level2Button', enabled = true },
  { button = 'BackButton', enabled = true },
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
end

function OnSuspend()
  Router.clear(rt)
end

function OnResume(content)
  rt.content = content or rt.content
  if rt.content ~= nil then Router.apply(rt, rt.content, state) end
end

function OnClose()
  Router.clear(rt)
  rt.content = nil
end
