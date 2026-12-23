// 生成 LuaUI/sim-workspace/drawcat-physics.save.json
// 用法：node LuaUI/sim-workspace/build-drawcat-save.mjs
// 每次改完 LuaUI/sim-workspace/physics.lua 后重跑即可同步存档快照。

import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const PHYSICS_LUA_PATH = join(HERE, 'physics.lua')
const SAVE_OUT_PATH = join(HERE, 'drawcat-physics.save.json')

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

function makeNode({
  id,
  kind,
  name,
  guid,
  giaInfoIndex,
  layout,
  children = [],
  scriptMappingIds = [],
  fields = {}
}) {
  return {
    id,
    kind,
    name,
    guid,
    giaRelatedGuids: [],
    ...(giaInfoIndex ? { giaInfoIndex, giaInfoIndexSource: 'authoring' } : {}),
    active: true,
    visible: true,
    canControllerFocus: false,
    syncAllDevices: true,
    giaRaw: { ...GIA_RAW[kind] },
    transformByPlatform: transform(layout),
    children,
    scriptMappingIds,
    ...fields
  }
}

function imageNode(id, name, guid, giaInfoIndex, { w, h, x = 0, y = 0, color }) {
  return makeNode({
    id,
    kind: 'image',
    name,
    guid,
    giaInfoIndex,
    layout: center(w, h, x, y),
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

function textNode(id, name, guid, { w, h, x = 0, y = 0, text, fontSize = 22, color = 0xffffffff, hAlign = 'Middle', vAlign = 'Middle' }) {
  return makeNode({
    id,
    kind: 'textbox',
    name,
    guid,
    layout: center(w, h, x, y),
    fields: {
      fontSize,
      adaptiveFontSize: false,
      minimumFontSize: 12,
      fontColor: color,
      bgColor: 0x66101824,
      enableOutline: true,
      outlineColor: 0xff000000,
      horizontalAlignment: hAlign,
      verticalAlignment: vAlign,
      text
    }
  })
}

// ===== 脚本与挂载 =====
const SCRIPT_GUID = 1073742001
const physicsSource = readFileSync(PHYSICS_LUA_PATH, 'utf8')

// ===== 客户端模板（GUID 与 physics.lua 一一对应）=====
const TPL_BODY_HEAD  = 1073742101
const TPL_BODY_SEG   = 1073742102
const TPL_BODY_TAIL  = 1073742103
const TPL_LINK       = 1073742104
const TPL_GROUND_BAR = 1073742105
const TPL_TICK       = 1073742106
const TPL_DRAW_SEG   = 1073742107
const TPL_WHEEL      = 1073742108
const TPL_STAIR      = 1073742109

const clientTemplates = [
  // 猫头段（暖橙色 + 两只深色眼睛 + 小耳朵）
  makeNode({
    id: 'tpl_head',
    kind: 'container',
    name: '猫头模板',
    guid: TPL_BODY_HEAD,
    giaInfoIndex: 1,
    layout: center(46, 46),
    fields: {
      isolateNavigation: false,
      disableKeyEventPassthrough: false,
      disableCursorEventPassthrough: false,
      showCursor: false
    },
    children: [
      imageNode('tpl_head_ear_l', '左耳', 1073742111, 11, { w: 12, h: 14, x: -12, y: 22, color: 0xffe8853a }),
      imageNode('tpl_head_ear_r', '右耳', 1073742112, 12, { w: 12, h: 14, x: 12, y: 22, color: 0xffe8853a }),
      imageNode('tpl_head_eye_l', '左眼', 1073742113, 13, { w: 6, h: 6, x: 6, y: 6, color: 0xff1e2430 }),
      imageNode('tpl_head_eye_r', '右眼', 1073742114, 14, { w: 6, h: 6, x: 16, y: 6, color: 0xff1e2430 }),
      imageNode('tpl_head_face', '猫头主体', 1073742115, 15, { w: 46, h: 46, x: 0, y: 0, color: 0xffff9f4a })
    ]
  }),
  // 猫身段（浅橙色方块圆角替代）
  imageNode('tpl_seg', '猫身段', TPL_BODY_SEG, 2, { w: 42, h: 42, color: 0xffffb86b }),
  // 猫尾段（偏棕橙色）
  imageNode('tpl_tail', '猫尾段', TPL_BODY_TAIL, 3, { w: 38, h: 38, color: 0xffe67e22 }),
  // 段间连接条
  imageNode('tpl_link', '猫身连接', TPL_LINK, 4, { w: 40, h: 28, color: 0xffffc784 }),
  // 地面长条
  imageNode('tpl_ground', '地面', TPL_GROUND_BAR, 5, { w: 3200, h: 220, color: 0xff3b4d3e }),
  // 地面刻度桩
  imageNode('tpl_tick', '刻度桩', TPL_TICK, 6, { w: 6, h: 30, color: 0xff8ab88f }),
  // 绘制预览线段
  imageNode('tpl_draw_seg', '绘制线', TPL_DRAW_SEG, 7, { w: 20, h: 10, color: 0xff38bdf8 }),
  // 轮子指示（半透明深灰）
  imageNode('tpl_wheel', '轮子', TPL_WHEEL, 8, { w: 22, h: 22, color: 0xff1f2937 }),
  // 场景阶梯块
  imageNode('tpl_stair', '阶梯块', TPL_STAIR, 9, { w: 64, h: 28, color: 0xff64748b })
]

// ===== 服务端控件树 =====
const statusText = textNode('statusText', 'StatusText', 1073741905, {
  w: 1120,
  h: 84,
  x: -60,
  y: 380,
  text: '状态: 初始化中...',
  fontSize: 22,
  color: 0xfff8fafc,
  hAlign: 'Left',
  vAlign: 'Middle'
})

const resetBtn = makeNode({
  id: 'resetBtn',
  kind: 'cursor',
  name: 'ResetBtn',
  guid: 1073741906,
  layout: center(150, 56, 660, 380),
  fields: { raycastTarget: true },
  children: [
    textNode('resetBtnTxt', 'ResetText', 1073741907, {
      w: 150,
      h: 56,
      text: '重置',
      fontSize: 24,
      color: 0xffffffff
    }),
    imageNode('resetBtnBg', 'ResetBg', 1073741908, 21, {
      w: 150,
      h: 56,
      color: 0xffe11d48
    })
  ]
})

const inputLayer = makeNode({
  id: 'inputLayer',
  kind: 'cursor',
  name: 'InputLayer',
  guid: 1073741904,
  layout: STRETCH,
  fields: { raycastTarget: true }
})

const worldLayer = makeNode({
  id: 'worldLayer',
  kind: 'container',
  name: 'WorldLayer',
  guid: 1073741903,
  layout: center(1600, 900),
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: true
  }
})

// 背景层（暗蓝灰，画在最底）
const bgImage = imageNode('bgImage', 'Background', 1073741909, 22, {
  w: 1600,
  h: 900,
  color: 0xff16202e
})

// 主宿主容器（同级索引越小画在越上面：ResetBtn > StatusText > InputLayer > WorldLayer > Background）
const rootPanel = makeNode({
  id: 'n1',
  kind: 'container',
  name: 'DrawCatRoot',
  guid: 1073741901,
  layout: center(1600, 900),
  scriptMappingIds: [SCRIPT_GUID],
  fields: {
    isolateNavigation: false,
    disableKeyEventPassthrough: false,
    disableCursorEventPassthrough: false,
    showCursor: true
  },
  children: [resetBtn, statusText, inputLayer, worldLayer, bgImage]
})

const save = {
  format: 'qxqy-simulator-save',
  version: 4,
  meta: {
    name: 'drawcat-physics'
  },
  activeAssetType: 'server-control-template',
  serverLogic: {
    version: 1,
    rules: []
  },
  controlGuidChanges: [],
  scriptSync: null,
  assets: {
    server: {
      layoutSchemaVersion: 2,
      version: 1,
      meta: {
        name: 'DrawCat物理验证',
        assetType: 'server-control-template',
        sourceFormat: 'authoring',
        sourceFile: ''
      },
      canvasId: 'pc-16-9',
      keyHintDevice: 'auto',
      selectedId: 'n1',
      root: makeNode({
        id: 'sc1',
        kind: 'server-container',
        name: '客户端控件容器',
        guid: 1073741847,
        layout: STRETCH,
        children: [rootPanel]
      })
    },
    client: {
      layoutSchemaVersion: 2,
      version: 1,
      meta: {
        name: 'DrawCat物理模板',
        assetType: 'client-control-template',
        sourceFormat: 'authoring',
        sourceFile: '',
        giaNextAssetIndex: 100
      },
      canvasId: 'pc-16-9',
      keyHintDevice: 'auto',
      selectedId: 'tpl_head',
      root: makeNode({
        id: 'sc1',
        kind: 'container',
        name: '客户端模板根',
        guid: 1073741848,
        layout: STRETCH,
        fields: {
          isolateNavigation: false,
          disableKeyEventPassthrough: false,
          disableCursorEventPassthrough: false,
          showCursor: false
        },
        children: clientTemplates
      })
    },
    scripts: [
      {
        id: String(SCRIPT_GUID),
        guid: SCRIPT_GUID,
        path: 'physics.lua',
        source: physicsSource,
        controlId: 'n1',
        controlAsset: 'server-control-template'
      }
    ]
  }
}

// ===== 自检：确保 guid / id 唯一 =====
const guids = new Map()
for (const tree of ['server', 'client']) {
  const ids = new Set()
  const walk = (node) => {
    if (ids.has(node.id)) throw new Error(`${tree} 节点 id 重复：${node.id}`)
    ids.add(node.id)
    if (guids.has(node.guid)) {
      throw new Error(`guid 重复：${node.guid} (${guids.get(node.guid)} / ${node.id})`)
    }
    guids.set(node.guid, node.id)
    for (const c of node.children) walk(c)
  }
  walk(save.assets[tree].root)
}
if (guids.has(SCRIPT_GUID)) {
  throw new Error(`脚本 guid 与节点 guid 冲突：${SCRIPT_GUID}`)
}

writeFileSync(SAVE_OUT_PATH, JSON.stringify(save, null, 2) + '\n', 'utf8')
console.log(`已写入 ${SAVE_OUT_PATH}`)
console.log(`  客户端模板 ${clientTemplates.length} 个 / 脚本 ${save.assets.scripts.length} 条`)
