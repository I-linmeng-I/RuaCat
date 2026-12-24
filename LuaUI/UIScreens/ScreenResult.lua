-- 结算界面（单内容根双状态）：
--   win  : 过关（最后一关隐藏「下一关」）
--   fail : 失败（显示「重试」与「返回选关」）
local Router = require('UIFramework/UIButtonRouter')

local rt = { id = 'ScreenResult', rootHandle = nil, content = nil }

rt.dispatchClick = function(index)
  if rt.rootHandle ~= nil then
    rt.rootHandle:Invoke('OnScreenIntent', rt.id, index)
  end
end

local function applyMode(params)
  local mode = (params and params.mode) or (rt.rootHandle and rt.rootHandle:Invoke('BBGet', 'resultMode')) or 'win'
  local isLast = (params and params.isLast == true) or (rt.rootHandle and rt.rootHandle:Invoke('BBGet', 'isLastLevel') == true)

  local title = rt.content:GetChild('TitleText')
  if title ~= nil then
    pcall(function() title.text = (mode == 'win') and '过关成功！' or '挑战失败' end)
  end

  local showNext = (mode == 'win' and not isLast)
  local showRetry = (mode == 'fail')
  Router.apply(rt, rt.content, {
    { button = 'NextButton', enabled = showNext, visible = showNext },
    { button = 'RetryButton', enabled = showRetry, visible = showRetry },
    { button = 'BackButton', enabled = true, visible = true },
  })
end

function OnInit()
  script.object.parent:GetScripts()[1]:Invoke('RegisterScreen', rt.id, script)
end

function OnOpen(params)
  rt.rootHandle = params.rootHandle
  rt.content = params.content
  applyMode(params)
end

function OnClose()
  Router.clear(rt)
  rt.content = nil
end
