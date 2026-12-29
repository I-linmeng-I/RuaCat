-- UI 单一配置表：模板索引、界面层级、遮罩策略、关卡列表、皮肤列表全部集中在这里。
-- 物理/运行时参数见 WorldConfig.lua。
local C = require('Constant')

local M = {}

M.Templates = {
  ScreenHome = C.Templates.ScreenHome,
  ScreenLevelSelect = C.Templates.ScreenLevelSelect,
  GameRoot = C.Templates.GameRoot,
  ScreenHUD = C.Templates.ScreenHUD,
  ScreenPause = C.Templates.ScreenPause,
  ScreenResult = C.Templates.ScreenResult,
  ScreenSkin = C.Templates.ScreenSkin,
}

-- 关卡定义（UI 层选关 + GameRoot 读取模板 ID）
-- 策划填写 coinReward（首通金币数，非负整数）。首通记录按 id 保存，关卡调序时保留原 id。
M.Levels = {
  { id = 1, name = '第 1 关 · 初试伸长', coinReward = 10, template = C.Templates.Level1, catStartX = -5.5, catStartY = 0.5, isLast = false },
  { id = 2, name = '第 2 关 · 滚球跃台', coinReward = 20, template = C.Templates.Level2, catStartX = -6.0, catStartY = 0.5, isLast = true },
}

-- 皮肤定义（颜色为 ARGB 0xAARRGGBB；后期可扩为贴图 ID）
M.Skins = {
  { id = 'orange', name = '橘猫', headColor = 0xffff9f4a, bodyColor = 0xffffb86b, tailColor = 0xffe67e22, fillColor = 0xffffc784, earColor = 0xffe8853a },
  { id = 'tuxedo', name = '奶牛', headColor = 0xff2d3748, bodyColor = 0xfff1f5f9, tailColor = 0xff1e293b, fillColor = 0xffe2e8f0, earColor = 0xff1e293b },
  { id = 'sakura', name = '粉猫', headColor = 0xfff9a8d4, bodyColor = 0xfffbcfe8, tailColor = 0xfff472b6, fillColor = 0xfffce7f3, earColor = 0xffec4899 },
}

function M.GetLevel(levelId)
  for i = 1, #M.Levels do
    if M.Levels[i].id == levelId then return M.Levels[i] end
  end
  return M.Levels[1]
end

function M.GetNextLevelId(levelId)
  for i = 1, #M.Levels do
    if M.Levels[i].id == levelId and i < #M.Levels then
      return M.Levels[i + 1].id
    end
  end
  return nil
end

function M.GetSkin(skinId)
  for i = 1, #M.Skins do
    if M.Skins[i].id == skinId then return M.Skins[i] end
  end
  return M.Skins[1]
end

-- kind:
--   primary : 整屏主界面（切换销毁旧内容根）
--   overlay : 覆盖在 GameRoot 之上的 HUD 层（不挡输入）
--   modal   : 弹窗（hideUnderlying = false，底层保留可见）
M.Screens = {
  ScreenHome = {
    script = 'UIScreens/ScreenHome',
    kind = 'primary',
    blocksGameInput = true,
    hideUnderlying = true,
    Buttons = {
      { name = 'PlayButton' },
      { name = 'SkinButton' },
    },
  },
  ScreenLevelSelect = {
    script = 'UIScreens/ScreenLevelSelect',
    kind = 'primary',
    blocksGameInput = true,
    hideUnderlying = true,
    Buttons = {
      { name = 'Level1Button' },
      { name = 'Level2Button' },
      { name = 'BackButton' },
    },
  },
  GameRoot = {
    script = 'GameRoot',
    kind = 'primary',
    blocksGameInput = false,
    hideUnderlying = true,
    overlay = 'ScreenHUD',
    Buttons = {},
  },
  ScreenHUD = {
    script = 'UIScreens/ScreenHUD',
    kind = 'overlay',
    blocksGameInput = false,
    hideUnderlying = false,
    Buttons = {
      { name = 'PauseButton' },
      { name = 'SkinButton' },
    },
    Controls = {
      levelText = 'LevelText',
    },
  },
  ScreenPause = {
    script = 'UIScreens/ScreenPause',
    kind = 'modal',
    blocksGameInput = true,
    hideUnderlying = false,
    Buttons = {
      { name = 'ResumeButton' },
      { name = 'RestartButton' },
      { name = 'BackButton' },
    },
  },
  ScreenResult = {
    script = 'UIScreens/ScreenResult',
    kind = 'primary',
    blocksGameInput = true,
    hideUnderlying = true,
    Buttons = {
      { name = 'NextButton' },
      { name = 'RetryButton' },
      { name = 'BackButton' },
    },
    Controls = {
      titleText = 'TitleText',
    },
  },
  ScreenSkin = {
    script = 'UIScreens/ScreenSkin',
    kind = 'modal',
    blocksGameInput = true,
    hideUnderlying = false,
    Buttons = {
      { name = 'Skin1Button' },
      { name = 'Skin2Button' },
      { name = 'Skin3Button' },
      { name = 'CloseButton' },
    },
    Controls = {
      currentText = 'CurrentText',
    },
  },
}

return M
