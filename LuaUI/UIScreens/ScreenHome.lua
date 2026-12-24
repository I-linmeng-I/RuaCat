-- 主界面：进入选关、打开共用换肤弹窗。
local Router = require('UIFramework/UIButtonRouter')

local rt = { id = 'ScreenHome', rootHandle = nil, content = nil }
local state = {
  { button = 'PlayButton', enabled = true },
  { button = 'SkinButton', enabled = true },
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
