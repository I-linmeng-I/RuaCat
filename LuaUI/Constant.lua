-- 集中管理模板索引 ID（真机编辑器重建模板后只需改这一份）。
-- 默认值是模拟器占位 GUID，真机部署时替换为编辑器导出的 uiPrefabId。
local M = {}

M.Templates = {
  -- 界面内容根模板
  ScreenHome = 1073743101,
  ScreenLevelSelect = 1073743102,
  GameRoot = 1073743103,
  ScreenHUD = 1073743104,
  ScreenPause = 1073743105,
  ScreenResult = 1073743106,
  ScreenSkin = 1073743107,

  -- 关卡模板（按 LevelConfig 引用）
  Level1 = 1073743201,
  Level2 = 1073743202,

  -- 猫体与画线预览模板
  CatHead = 1073743301,
  CatSeg = 1073743302,
  CatTail = 1073743303,
  CatFill = 1073743304,
  DrawSeg = 1073743305,
}

-- 跨脚本查找工具：真机 GetScriptByPath 返回 nil，一律遍历 GetScripts() 按 path 匹配。
function M.GetScript(control, pathSuffix)
  if control == nil or control.GetScripts == nil then return nil end
  local ok, list = pcall(function() return control:GetScripts() end)
  if not ok or type(list) ~= 'table' then return nil end
  for i = 1, #list do
    local h = list[i]
    if h ~= nil then
      local p = tostring(h.path or '')
      if p == pathSuffix or p:sub(-#pathSuffix) == pathSuffix or p:sub(-(#pathSuffix + 4)) == (pathSuffix .. '.lua') then
        return h
      end
    end
  end
  return list[1]
end

return M
