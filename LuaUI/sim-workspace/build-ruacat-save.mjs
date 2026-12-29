// 生成 RuaCat 完整可玩模拟器存档：LuaUI/sim-workspace/ruacat-game.save.json
// 用法：node LuaUI/sim-workspace/build-ruacat-save.mjs
// 每次修改 LuaUI/ 下脚本后重跑即可同步内嵌快照。

import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const LUA_ROOT = join(HERE, '..')
const SAVE_OUT_PATH = join(HERE, 'ruacat-game.save.json')

const PLATFORMS = ['KEYBOARD', 'TOUCHSCREEN', 'CONTROLLER_CONSOLE', 'CONTROLLER_MOBILE']

function transform({
  anchorMin = [0.5, 0.5],
  anchorMax = [0.5, 0.5],
  size = [0, 0],
  offset = [0, 0],
  pivot = [0.5, 0.5],
  rotationZ = 0
} = {}) {
  const one = () => ({
    scale: { x: 1, y: 1, z: 1 },
    rotation: { x: 0, y: 0, z: rotationZ },
    anchorMin: { x: anchorMin[0], y: anchorMin[1] },
    anchorMax: { x: anchorMax[0], y: anchorMax[1] },
    offset: { x: offset[0], y: offset[1] },
    size: { x: size[0], y: size[1] },
    pivot: { x: pivot[0], y: pivot[1] }
  })
  return Object.fromEntries(PLATFORMS.map((p) => [p, one()]))
}

const STRETCH = { anchorMin: [0, 0], anchorMax: [1, 1] }
const center = (w, h, x = 0, y = 0) => ({
  anchorMin: [0.5, 0.5],
  anchorMax: [0.5, 0.5],
  size: [w, h],
  offset: [x, y]
})

const GIA_RAW = {
  'server-container': { genericField501: 0, footerField505: 0 },
  container: { genericField501: 0, footerField505: 0 },
  cursor: { genericField501: 0, footerField505: 0, cursorField501: 1 },
  textbox: {
    genericField501: 0,
    footerField505: 0,
    textField501: 20,
    textField503: 12,
    textAlign: 1
  },
  image: {
    genericField501: 0,
    footerField505: 0,
    imageSlotType: 0,
    imageField502: 1,
    imageField503: 0,
    imageField504: 1,
    imageField505: 1,
    imageField506: 0,
    imageField507: 2,
    imageFillType: 1
  }
}

let nextGuid = 1073745000
const allocGuid = () => nextGuid++
let nextIdx = 50
const allocIdx = () => nextIdx++

function makeNode({
  id,
  kind,
  name,
  guid = allocGuid(),
  giaInfoIndex,
  layout = center(1600, 900),
  children = [],
  scriptMappingIds = [],
  active = true,
  visible = true,
  fields = {}
}) {
  return {
    id,
    kind,
    name,
    guid,
    giaRelatedGuids: [],
    ...(giaInfoIndex ? { giaInfoIndex, giaInfoIndexSource: 'authoring' } : {}),
    active,
    visible,
    canControllerFocus: false,
    syncAllDevices: true,
    giaRaw: { ...GIA_RAW[kind] },
    transformByPlatform: transform(layout),
    children,
    scriptMappingIds,
    ...fields
  }
}

function containerNode(id, name, opts = {}) {
  return makeNode({
    id,
    kind: 'container',
    name,
    ...opts,
    fields: {
      isolateNavigation: false,
      disableKeyEventPassthrough: false,
      disableCursorEventPassthrough: false,
      showCursor: true,
      ...(opts.fields || {})
    }
  })
}

function imageNode(id, name, { w, h, x = 0, y = 0, color, guid = allocGuid(), giaInfoIndex = allocIdx(), scriptPath }) {
  return makeNode({
    id,
    kind: 'image',
    name,
    guid,
    giaInfoIndex,
    layout: center(w, h, x, y),
    scriptMappingIds: scriptPath ? bindScript(scriptPath, id, 'client-control-template') : [],
    fields: {
      imageSource: 'StaticReference',
      imageType: null,
      imageId: 100001,
      imageColor: color,
      enableMask: false,
      enableSoftEdge: false,
      softEdgeMode: 'Percentage',
      softEdgeWidthX: 8,
      softEdgeWidthY: 8,
      horizontalSoftRange: 85,
      verticalSoftRange: 85,
      enableFill: false,
      fillType: 'Horizontal',
      fillHorizontalType: 'Left',
      fillVerticalType: 'Bottom',
      fillRadial90Type: 'BottomLeft',
      fillRadialType: 'Bottom',
      fillAmount: 1,
      reverseMaskArea: false
    }
  })
}

function textNode(id, name, { w, h, x = 0, y = 0, text, fontSize = 26, color = 0xffffffff, bgColor = 0x00000000 }) {
  return makeNode({
    id,
    kind: 'textbox',
    name,
    layout: center(w, h, x, y),
    fields: {
      fontSize,
      adaptiveFontSize: false,
      minimumFontSize: 12,
      fontColor: color,
      bgColor,
      enableOutline: true,
      outlineColor: 0xff000000,
      horizontalAlignment: 'Middle',
      verticalAlignment: 'Middle',
      text
    }
  })
}

function buttonNode(id, name, { w, h, x = 0, y = 0, label, bgColor = 0xff3b82f6, fontSize = 24 }) {
  return makeNode({
    id,
    kind: 'cursor',
    name,
    layout: center(w, h, x, y),
    fields: { raycastTarget: true },
    children: [
      textNode(`${id}_txt`, `${name}Text`, { w, h, text: label, fontSize }),
      imageNode(`${id}_bg`, `${name}Bg`, { w, h, color: bgColor })
    ]
  })
}

// ===== 1. 读取并注册全部 Lua 脚本 =====
const scriptPaths = [
  'Constant.lua',
  'WorldConfig.lua',
  'UIConfig.lua',
  'UIFramework/GlobalBlackboard.lua',
  'UIFramework/UIState.lua',
  'UIFramework/UIButtonRouter.lua',
  'UIFramework/UINavigation.lua',
  'UIFramework/PhysicsLib.lua',
  'UIRoot.lua',
  'GameRoot.lua',
  'Entities/Cat.lua',
  'Entities/Goal.lua',
  'Entities/IronBall.lua',
  'UIScreens/ScreenHome.lua',
  'UIScreens/ScreenLevelSelect.lua',
  'UIScreens/ScreenHUD.lua',
  'UIScreens/ScreenPause.lua',
  'UIScreens/ScreenResult.lua',
  'UIScreens/ScreenSkin.lua'
]

const FIRST_SCRIPT_GUID = 1073744001
const scriptEntries = scriptPaths.map((p, idx) => {
  const guid = FIRST_SCRIPT_GUID + idx
  return {
    id: String(guid),
    guid,
    path: p,
    source: readFileSync(join(LUA_ROOT, p), 'utf8').replaceAll('\r\n', '\n'),
    controlId: null,
    controlAsset: 'server-control-template'
  }
})

function bindScript(path, controlId, controlAsset = 'server-control-template') {
  let entry = scriptEntries.find((e) => e.path === path)
  if (!entry) throw new Error(`未知脚本: ${path}`)
  // 模拟器每条映射只挂载一个控件，同一脚本再次挂载时分配独立 GUID。
  if (entry.controlId !== null) {
    const guid = FIRST_SCRIPT_GUID + scriptEntries.length
    entry = { ...entry, id: String(guid), guid }
    scriptEntries.push(entry)
  }
  entry.controlId = controlId
  entry.controlAsset = controlAsset
  return [entry.guid]
}

// ===== 2. 模板 GUID（与 LuaUI/Constant.lua 一一对齐）=====
const TPL = {
  ScreenHome: 1073743101,
  ScreenLevelSelect: 1073743102,
  GameRoot: 1073743103,
  ScreenHUD: 1073743104,
  ScreenPause: 1073743105,
  ScreenResult: 1073743106,
  ScreenSkin: 1073743107,
  Level1: 1073743201,
  Level2: 1073743202,
  CatHead: 1073743301,
  CatSeg: 1073743302,
  CatTail: 1073743303,
  CatFill: 1073743304,
  DrawSeg: 1073743305
}

// ===== 3. 客户端模板 =====
const clientTemplates = [
  // --- 猫体与画线预览 ---
  containerNode('tpl_cat_head', 'CatHead', {
    guid: TPL.CatHead,
    giaInfoIndex: 1,
    layout: center(46, 46),
    children: [
      imageNode('tpl_cat_ear_l', 'EarL', { w: 12, h: 14, x: -12, y: 22, color: 0xffe8853a }),
      imageNode('tpl_cat_ear_r', 'EarR', { w: 12, h: 14, x: 12, y: 22, color: 0xffe8853a }),
      imageNode('tpl_cat_eye_l', 'EyeL', { w: 6, h: 6, x: 6, y: 6, color: 0xff1e2430 }),
      imageNode('tpl_cat_eye_r', 'EyeR', { w: 6, h: 6, x: 16, y: 6, color: 0xff1e2430 }),
      imageNode('tpl_cat_face', 'Face', { w: 46, h: 46, color: 0xffff9f4a })
    ]
  }),
  imageNode('tpl_cat_seg', 'CatSeg', { w: 42, h: 42, color: 0xffffb86b, guid: TPL.CatSeg, giaInfoIndex: 2 }),
  imageNode('tpl_cat_tail', 'CatTail', { w: 38, h: 38, color: 0xffe67e22, guid: TPL.CatTail, giaInfoIndex: 3 }),
  imageNode('tpl_cat_fill', 'CatFill', { w: 40, h: 32, color: 0xffffc784, guid: TPL.CatFill, giaInfoIndex: 4 }),
  imageNode('tpl_draw_seg', 'DrawSeg', { w: 20, h: 10, color: 0xff38bdf8, guid: TPL.DrawSeg, giaInfoIndex: 5 }),

  // --- ScreenHome ---
  containerNode('tpl_home', 'ScreenHomeContainer', {
    guid: TPL.ScreenHome,
    giaInfoIndex: 6,
    children: [
      textNode('home_title', 'Title', { w: 600, h: 90, y: 180, text: '《画猫》RuaCat', fontSize: 54, color: 0xfffff7ed }),
      buttonNode('home_play', 'PlayButton', { w: 280, h: 74, y: 20, label: '闯关模式', bgColor: 0xff22c55e, fontSize: 30 }),
      buttonNode('home_skin', 'SkinButton', { w: 240, h: 62, y: -80, label: '更换皮肤', bgColor: 0xffa855f7, fontSize: 26 }),
      imageNode('home_bg', 'Bg', { w: 1600, h: 900, color: 0xff16202e })
    ]
  }),

  // --- ScreenLevelSelect ---
  containerNode('tpl_level_select', 'ScreenLevelSelectContainer', {
    guid: TPL.ScreenLevelSelect,
    giaInfoIndex: 7,
    children: [
      textNode('ls_title', 'Title', { w: 400, h: 70, y: 220, text: '选择关卡', fontSize: 44 }),
      buttonNode('ls_l1', 'Level1Button', { w: 280, h: 80, x: -170, y: 40, label: '第 1 关\n初试伸长', bgColor: 0xff3b82f6, fontSize: 26 }),
      buttonNode('ls_l2', 'Level2Button', { w: 280, h: 80, x: 170, y: 40, label: '第 2 关\n滚球跃台', bgColor: 0xff0ea5e9, fontSize: 26 }),
      buttonNode('ls_back', 'BackButton', { w: 200, h: 60, y: -160, label: '返回主界面', bgColor: 0xff64748b, fontSize: 24 }),
      imageNode('ls_bg', 'Bg', { w: 1600, h: 900, color: 0xff16202e })
    ]
  }),

  // --- GameRoot（运行时内容根：Cat + DrawBoard + LevelHost）---
  containerNode('tpl_game_root', 'GameRootContainer', {
    guid: TPL.GameRoot,
    giaInfoIndex: 8,
    children: [
      makeNode({
        id: 'gr_drawboard',
        kind: 'cursor',
        name: 'DrawBoard',
        layout: STRETCH,
        fields: { raycastTarget: true }
      }),
      containerNode('gr_cat', 'Cat', {
        layout: center(1600, 900),
        scriptMappingIds: bindScript('Entities/Cat.lua', 'gr_cat', 'client-control-template')
      }),
      containerNode('gr_level_host', 'LevelHost', {
        layout: center(1600, 900)
      }),
      imageNode('gr_bg', 'Background', { w: 1600, h: 900, color: 0xff16202e })
    ]
  }),

  // --- Level1 模板（Ground + Step + IronBall + Goal）---
  containerNode('tpl_level1', 'Level1', {
    guid: TPL.Level1,
    giaInfoIndex: 9,
    children: [
      // 地形块统一命名 Terrain*，不挂脚本
      imageNode('l1_t1', 'TerrainGround', { w: 1500, h: 120, x: 0, y: -280, color: 0xff3b4d3e }),
      imageNode('l1_tplank', 'TerrainPlank', { w: 200, h: 18, x: -150, y: -211, color: 0xffa16207 }),
      imageNode('l1_t2', 'TerrainStep1', { w: 260, h: 80, x: 260, y: -180, color: 0xff64748b }),
      imageNode('l1_t3', 'TerrainWallL', { w: 60, h: 900, x: -770, y: 0, color: 0xff334155 }),
      imageNode('l1_t4', 'TerrainWallR', { w: 60, h: 900, x: 770, y: 0, color: 0xff334155 }),
      // 实体：挂独立脚本
      imageNode('l1_goal', 'Goal', { w: 96, h: 110, x: 560, y: -165, color: 0xff22c55e, scriptPath: 'Entities/Goal.lua' }),
      imageNode('l1_ball', 'IronBall1', { w: 64, h: 64, x: 80, y: -160, color: 0xff94a3b8, scriptPath: 'Entities/IronBall.lua' })
    ]
  }),

  // --- Level2 模板（更高台阶 + IronBall + Goal）---
  containerNode('tpl_level2', 'Level2', {
    guid: TPL.Level2,
    giaInfoIndex: 10,
    children: [
      imageNode('l2_t1', 'TerrainGround', { w: 1500, h: 120, x: 0, y: -280, color: 0xff3b4d3e }),
      imageNode('l2_t2', 'TerrainMid', { w: 220, h: 130, x: -80, y: -155, color: 0xff475569 }),
      imageNode('l2_t3', 'TerrainHigh', { w: 320, h: 190, x: 420, y: -125, color: 0xff64748b }),
      imageNode('l2_t4', 'TerrainWallL', { w: 60, h: 900, x: -770, y: 0, color: 0xff334155 }),
      imageNode('l2_t5', 'TerrainWallR', { w: 60, h: 900, x: 770, y: 0, color: 0xff334155 }),
      imageNode('l2_goal', 'Goal', { w: 96, h: 110, x: 520, y: 25, color: 0xff22c55e, scriptPath: 'Entities/Goal.lua' }),
      imageNode('l2_ball', 'IronBall1', { w: 68, h: 68, x: 350, y: 10, color: 0xff94a3b8, scriptPath: 'Entities/IronBall.lua' })
    ]
  }),

  // --- ScreenHUD 覆盖层 ---
  containerNode('tpl_hud', 'ScreenHUDContainer', {
    guid: TPL.ScreenHUD,
    giaInfoIndex: 11,
    children: [
      textNode('hud_lvl', 'LevelText', { w: 420, h: 52, x: -560, y: 395, text: '第 1 关', fontSize: 28 }),
      buttonNode('hud_skin', 'SkinButton', { w: 150, h: 54, x: 500, y: 395, label: '换肤', bgColor: 0xffa855f7, fontSize: 24 }),
      buttonNode('hud_pause', 'PauseButton', { w: 130, h: 54, x: 670, y: 395, label: '暂停', bgColor: 0xffe11d48, fontSize: 24 })
    ]
  }),

  // --- ScreenPause 弹窗（半透明底保留底层可见）---
  containerNode('tpl_pause', 'ScreenPauseContainer', {
    guid: TPL.ScreenPause,
    giaInfoIndex: 12,
    children: [
      textNode('p_title', 'Title', { w: 300, h: 64, y: 150, text: '游戏暂停', fontSize: 40 }),
      buttonNode('p_resume', 'ResumeButton', { w: 240, h: 64, y: 40, label: '继续', bgColor: 0xff22c55e }),
      buttonNode('p_restart', 'RestartButton', { w: 240, h: 64, y: -44, label: '重新开始', bgColor: 0xff3b82f6 }),
      buttonNode('p_back', 'BackButton', { w: 240, h: 64, y: -128, label: '返回选关页', bgColor: 0xff64748b }),
      imageNode('p_dim', 'DimBg', { w: 1600, h: 900, color: 0x990f172a })
    ]
  }),

  // --- ScreenResult 结算 ---
  containerNode('tpl_result', 'ScreenResultContainer', {
    guid: TPL.ScreenResult,
    giaInfoIndex: 13,
    children: [
      textNode('res_title', 'TitleText', { w: 460, h: 80, y: 150, text: '过关成功！', fontSize: 48 }),
      buttonNode('res_next', 'NextButton', { w: 240, h: 64, y: 10, label: '下一关', bgColor: 0xff22c55e }),
      buttonNode('res_retry', 'RetryButton', { w: 240, h: 64, y: 10, label: '重试', bgColor: 0xfff97316 }),
      buttonNode('res_back', 'BackButton', { w: 240, h: 64, y: -80, label: '返回选关页', bgColor: 0xff64748b }),
      imageNode('res_bg', 'Bg', { w: 1600, h: 900, color: 0xcc0f172a })
    ]
  }),

  // --- ScreenSkin 共用换肤弹窗 ---
  containerNode('tpl_skin', 'ScreenSkinContainer', {
    guid: TPL.ScreenSkin,
    giaInfoIndex: 14,
    children: [
      textNode('sk_title', 'Title', { w: 340, h: 60, y: 180, text: '更换皮肤', fontSize: 38 }),
      textNode('sk_cur', 'CurrentText', { w: 360, h: 48, y: 115, text: '当前皮肤: 橘猫', fontSize: 26, color: 0xfffde047 }),
      buttonNode('sk_1', 'Skin1Button', { w: 180, h: 74, x: -210, y: 0, label: '橘猫', bgColor: 0xfff97316 }),
      buttonNode('sk_2', 'Skin2Button', { w: 180, h: 74, x: 0, y: 0, label: '奶牛', bgColor: 0xff475569 }),
      buttonNode('sk_3', 'Skin3Button', { w: 180, h: 74, x: 210, y: 0, label: '粉猫', bgColor: 0xffec4899 }),
      buttonNode('sk_close', 'CloseButton', { w: 200, h: 60, y: -130, label: '关闭', bgColor: 0xff64748b }),
      imageNode('sk_dim', 'DimBg', { w: 1600, h: 900, color: 0x990f172a })
    ]
  })
]

// ===== 4. 服务端 UIRoot 层级（同级越靠前越在上）=====
const screenHosts = [
  containerNode('scr_skin', 'ScreenSkin', { scriptMappingIds: bindScript('UIScreens/ScreenSkin.lua', 'scr_skin') }),
  containerNode('scr_pause', 'ScreenPause', { scriptMappingIds: bindScript('UIScreens/ScreenPause.lua', 'scr_pause') }),
  containerNode('scr_result', 'ScreenResult', { scriptMappingIds: bindScript('UIScreens/ScreenResult.lua', 'scr_result') }),
  containerNode('scr_hud', 'ScreenHUD', { scriptMappingIds: bindScript('UIScreens/ScreenHUD.lua', 'scr_hud') }),
  containerNode('scr_ls', 'ScreenLevelSelect', { scriptMappingIds: bindScript('UIScreens/ScreenLevelSelect.lua', 'scr_ls') }),
  containerNode('scr_home', 'ScreenHome', { scriptMappingIds: bindScript('UIScreens/ScreenHome.lua', 'scr_home') }),
  containerNode('scr_game', 'GameRoot', { scriptMappingIds: bindScript('GameRoot.lua', 'scr_game') }),
  makeNode({
    id: 'ui_mask',
    kind: 'cursor',
    name: 'UIMask',
    layout: STRETCH,
    active: false,
    fields: { raycastTarget: false }
  })
]

const uiRoot = containerNode('ui_root', 'UIRoot', {
  scriptMappingIds: bindScript('UIRoot.lua', 'ui_root'),
  children: screenHosts
})

const save = {
  format: 'qxqy-simulator-save',
  version: 4,
  meta: { name: 'ruacat-game' },
  activeAssetType: 'server-control-template',
  serverLogic: { version: 1, rules: [] },
  controlGuidChanges: [],
  scriptSync: null,
  assets: {
    server: {
      layoutSchemaVersion: 2,
      version: 1,
      meta: { name: 'RuaCat主UI', assetType: 'server-control-template', sourceFormat: 'authoring', sourceFile: '' },
      canvasId: 'pc-16-9',
      keyHintDevice: 'auto',
      selectedId: 'ui_root',
      root: makeNode({
        id: 'sc1',
        kind: 'server-container',
        name: '客户端控件容器',
        guid: 1073741847,
        layout: STRETCH,
        children: [uiRoot]
      })
    },
    client: {
      layoutSchemaVersion: 2,
      version: 1,
      meta: {
        name: 'RuaCat模板',
        assetType: 'client-control-template',
        sourceFormat: 'authoring',
        sourceFile: '',
        giaNextAssetIndex: 200
      },
      canvasId: 'pc-16-9',
      keyHintDevice: 'auto',
      selectedId: 'tpl_home',
      root: containerNode('cl_root', '客户端模板根', {
        guid: 1073741848,
        layout: STRETCH,
        children: clientTemplates
      })
    },
    scripts: scriptEntries
  }
}

// ===== 5. 自检：确保 GUID / ID / giaInfoIndex 唯一 =====
const guids = new Map()
const giaIndices = new Map()
for (const tree of ['server', 'client']) {
  const ids = new Set()
  const walk = (node) => {
    if (ids.has(node.id)) throw new Error(`${tree} 节点 id 重复：${node.id}`)
    ids.add(node.id)
    if (guids.has(node.guid)) throw new Error(`guid 重复：${node.guid} (${guids.get(node.guid)} / ${node.id})`)
    guids.set(node.guid, node.id)
    if (tree === 'client' && node.giaInfoIndex != null) {
      if (giaIndices.has(node.giaInfoIndex)) {
        throw new Error(`giaInfoIndex 重复：${node.giaInfoIndex} (${giaIndices.get(node.giaInfoIndex)} / ${node.name})`)
      }
      giaIndices.set(node.giaInfoIndex, node.name)
    }
    for (const c of node.children) walk(c)
  }
  walk(save.assets[tree].root)
}

writeFileSync(SAVE_OUT_PATH, JSON.stringify(save, null, 2) + '\n', 'utf8')
console.log(`已写入 ${SAVE_OUT_PATH}`)
console.log(`  客户端模板 ${clientTemplates.length} 个 / 脚本 ${scriptEntries.length} 条`)
