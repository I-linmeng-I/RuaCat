-- 暂停弹窗（modal）：保留底层 GameRoot 可见。
-- 继续 / 重新开始 / 返回选关页。
local Router = require('UIFramework/UIButtonRouter')

local rt = { id = 'ScreenPause', rootHandle = nil, content = nil }
local state = {
  { button = 'ResumeButton', enabled = true },
  { button = 'RestartButton', enabled = true },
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

function OnClose()
  Router.clear(rt)
  rt.content = nil
end
