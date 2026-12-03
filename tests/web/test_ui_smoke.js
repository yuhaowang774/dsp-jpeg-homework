'use strict';

const fs = require('fs');
const path = require('path');
const vm = require('vm');
const assert = require('assert');

const root = path.resolve(__dirname, '..', '..');
const store = {};
const timers = [];
const frames = [];
let timerId = 1;

function createContext2D() {
  return new Proxy({}, {
    get: function (target, property) {
      if (property === 'createImageData') {
        return function (width, height) { return { data: new Uint8ClampedArray(width * height * 4) }; };
      }
      if (property === 'getImageData') {
        return function (x, y, width, height) { return { data: new Uint8ClampedArray(width * height * 4) }; };
      }
      if (property === 'measureText') return function () { return { width: 10 }; };
      if (property === 'createLinearGradient') return function () { return { addColorStop: function () {} }; };
      return function () {};
    },
    set: function () { return true; }
  });
}
const context2D = createContext2D();

function element(id, tag) {
  /* style 需要支持 setProperty：07.3 之后的页面用 CSS 变量控制画布列宽 */
  const style = {};
  style.setProperty = function (name, value) { style[name] = value; };
  style.getPropertyValue = function (name) { return style[name] || ''; };
  style.removeProperty = function (name) { delete style[name]; };
  const node = {
    id: id,
    tagName: (tag || 'div').toUpperCase(),
    style: style,
    dataset: {},
    width: 0,
    height: 0,
    offsetWidth: 1,
    offsetHeight: 0,
    clientWidth: 0,
    clientHeight: 0,
    value: '0',
    textContent: '',
    _html: '',
    children: [],
    listeners: {},
    attrs: {},
    classList: {
      add: function () {},
      remove: function () {},
      toggle: function () {}
    },
    appendChild: function (child) { node.children.push(child); return child; },
    addEventListener: function (type, callback) {
      (node.listeners[type] = node.listeners[type] || []).push(callback);
    },
    fire: function (type, event) {
      (node.listeners[type] || []).forEach(function (callback) {
        callback(Object.assign({ target: node, preventDefault: function () {} }, event || {}));
      });
    },
    getAttribute: function (key) { return node.attrs[key] !== undefined ? node.attrs[key] : null; },
    setAttribute: function (key, value) { node.attrs[key] = value; },
    removeAttribute: function (key) { delete node.attrs[key]; },
    closest: function (selector) {
      return /data-index/.test(selector) && node.attrs['data-index'] !== undefined ? node : null;
    },
    getContext: function () { return context2D; },
    querySelectorAll: function () { return node.children; },
    querySelector: function (selector) { return node.children.find(function (child) { return child.attrs && child.attrs[selector] !== undefined; }) || node.children[0] || null; },
    scrollIntoView: function () {},
    getBoundingClientRect: function () { return { left: 0, top: 0, width: 400, height: 400 }; }
  };
  Object.defineProperty(node, 'innerHTML', {
    get: function () { return node._html; },
    set: function (html) {
      node._html = String(html);
      node.children = node.children.filter(function (child) { return !child._parsed; });
      const buttonPattern = /<button([^>]*)>/g;
      let match;
      while ((match = buttonPattern.exec(node._html)) !== null) {
        const attrs = match[1];
        const button = element('', 'button');
        button._parsed = true;
        const attrPattern = /([\w-]+)="([^"]*)"/g;
        let attrMatch;
        while ((attrMatch = attrPattern.exec(attrs)) !== null) {
          button.attrs[attrMatch[1]] = attrMatch[2];
        }
        const idMatch = /id="([^"]+)"/.exec(attrs);
        const actionMatch = /data-action="([^"]+)"/.exec(attrs);
        const indexMatch = /data-index="([^"]+)"/.exec(attrs);
        const coeffMatch = /data-coeff="([^"]+)"/.exec(attrs);
        if (idMatch) { button.id = idMatch[1]; store[button.id] = button; }
        if (actionMatch) button.attrs['data-action'] = actionMatch[1];
        if (indexMatch) button.attrs['data-index'] = indexMatch[1];
        if (coeffMatch) button.attrs['data-coeff'] = coeffMatch[1];
        node.children.push(button);
      }
    }
  });
  return node;
}

const document = {
  documentElement: { clientWidth: 1400, clientHeight: 900 },
  getElementById: function (id) {
    if (!store[id]) store[id] = element(id, id.toLowerCase().indexOf('canvas') >= 0 ? 'canvas' : 'div');
    return store[id];
  },
  createElement: function (tag) { return element('', tag); },
  querySelector: function (selector) {
    const id = /^#([\w-]+)$/.exec(String(selector));
    return id ? document.getElementById(id[1]) : null;
  },
  querySelectorAll: function (selector) {
    const id = /^#([\w-]+)\s+/.exec(String(selector));
    const root = id ? document.getElementById(id[1]) : null;
    return root ? root.children : [];
  }
};

['compButtons', 'subButtons'].forEach(function (id) {
  const box = document.getElementById(id);
  const values = id === 'compButtons' ? ['Y', 'Cb', 'Cr'] : ['444', '422', '420'];
  const attribute = id === 'compButtons' ? 'data-comp' : 'data-sub';
  values.forEach(function (value) {
    const button = element('', 'button');
    button.setAttribute(attribute, value);
    box.appendChild(button);
  });
});

const window = { devicePixelRatio: 1, addEventListener: function () {}, location: { search: '' } };
const sandbox = {
  window: window,
  document: document,
  console: console,
  /* 布局读数要给真实数值：亮度对比页按 padding / gap / 图注高度算画布尺寸，
     返回 undefined 会让它算出 NaN，画布位图宽高也跟着变成 NaN */
  getComputedStyle: function () {
    return {
      paddingTop: '0px', paddingRight: '0px', paddingBottom: '0px', paddingLeft: '0px',
      borderTopWidth: '0px', borderBottomWidth: '0px',
      marginTop: '0px', marginBottom: '0px',
      rowGap: '10px', columnGap: '14px', minHeight: '0px',
      getPropertyValue: function () { return '#94a3b8'; }
    };
  },
  atob: function (text) { return Buffer.from(text, 'base64').toString('binary'); },
  performance: { now: function () { return 0; } },
  requestAnimationFrame: function (callback) { frames.push(callback); return frames.length; },
  cancelAnimationFrame: function () {},
  setTimeout: function (callback) { callback(); return 1; },
  clearTimeout: function () {},
  setInterval: function (callback) {
    const id = timerId++;
    timers.push({ id: id, callback: callback, active: true });
    return id;
  },
  clearInterval: function (id) {
    timers.forEach(function (timer) { if (timer.id === id) timer.active = false; });
  }
};
vm.createContext(sandbox);

['web/photos.js', 'web/demo_data.js', 'web/color_reference.js', 'web/matlab_results.js', 'web/jpeg_codec.js'].forEach(function (file) {
  vm.runInContext(fs.readFileSync(path.join(root, file), 'utf8'), sandbox, { filename: file });
});

/* 页面脚本已拆到 web/app.js，测试改为直接读取该文件 */
const inline = fs.readFileSync(path.join(root, 'web', 'app.js'), 'utf8');

const rendererBlock = /const RENDERERS = \[([\s\S]*?)\];/.exec(inline);
if (rendererBlock) {
  (rendererBlock[1].match(/[A-Za-z_$][\w$]*/g) || []).forEach(function (name) {
    if (/^render/.test(name) && !new RegExp('function\\s+' + name + '\\s*\\(').test(inline)) {
      sandbox[name] = function () {};
    }
  });
}

const iifeEnd = '})();';
const iifePos = inline.lastIndexOf(iifeEnd);
assert.ok(iifePos >= 0, '未找到页面脚本的 IIFE 结尾');
const instrumented = inline.slice(0, iifePos) +
  '\n;globalThis.__TEST_PAGE__ = {' +
  ' FLOW_ENTRIES: FLOW_ENTRIES,' +
  ' FLOW_CHAPTERS: FLOW_CHAPTERS,' +
  ' STEPS: STEPS,' +
  ' DCT_VIEWS: DCT_VIEWS,' +
  ' chapterLabel: chapterLabel,' +
  ' flowStep: flowStep };\n' +
  inline.slice(iifePos);
vm.runInContext(instrumented, sandbox, { filename: 'web/index.html:inline' });
const page = sandbox.__TEST_PAGE__;
const flowEntries = page.FLOW_ENTRIES;

function pump(times) {
  for (let i = 0; i < times; i++) {
    timers.filter(function (timer) { return timer.active; }).forEach(function (timer) { timer.callback(); });
  }
}

function pumpFrames() {
  frames.splice(0).forEach(function (callback) { callback(0); });
}

function goTo(index) {
  /* 步骤条改为事件委托：在容器上触发，target 指向对应按钮 */
  store.stepper.fire('click', { target: store.stepper.children[index] });
}

function findFlowIndex(predicate) {
  const index = flowEntries.findIndex(predicate);
  assert.ok(index >= 0, '找不到符合条件的教学节点');
  return index;
}

const expectedByStepId = {
  opening: ['openingRules'],
  yccPlanes: ['yccSource', 'yccY', 'yccCb', 'yccCr'],
  source: ['sourceCanvas', 'blockPreview'],
  color: ['colorRGB', 'colorY', 'colorCb', 'colorCr'],
  subsample: ['subCbOriginal', 'subCrOriginal', 'subCbSmall', 'subCrSmall', 'subCropBefore', 'subCropAfter'],
  block: ['blockY', 'blockCb', 'blockCr'],
  quant: ['quantTable', 'quantCoeff', 'quantError'],
  zigzag: ['zigMain', 'zigSeq'],
  rle: ['rleStrip', 'rleAnatomy'],
  huffTable: ['t81DcTable', 't81AcTable', 't81AcTable2'],
  huffman: ['huffBits', 't81DcTable', 't81AcTable', 't81AcTable2'],
  bitstream: ['bitBars', 'bitHist', 'bitAssembly'],
  decEntropy: ['decodeBitStrip'],
  dequant: ['dqOriginal', 'dqQuantized', 'dqTable', 'dqRestored'],
  idct: ['idctOriginal', 'idctRestored', 'idctError'],
  visualLuma: ['hvsLumaOrig', 'hvsLumaY', 'hvsLumaColor'],
  visualLumaCompare: ['hvsOriginal', 'hvsLowChroma', 'hvsLowLuma'],
  visualFreq: ['hvsRegionMap', 'hvsZoomCanvas', 'hvsZoomPlay', 'hvsZoomInfo'],
  freqSolid: ['hvsCropLow', 'hvsCropHigh', 'hvsSolidPhotoLow', 'hvsSolidPhotoHigh'],
  qfDistortion: ['qfSplit'],
  bandLimit: ['bandFull', 'bandLow4', 'bandHigh4', 'bandNone', 'bandLow1', 'bandHigh1'],
  qfValue: ['qvSsim'],
  samplingQuality: ['sqPsnr', 'cfCb'],
  matlabColor: ['matlabColorChart', 'matlab-takeaway']
};

const expectedByDctView = {
  shift: ['shiftOriginal', 'shiftCentered', 'shiftReadout'],
  rowPlot: ['dctSrcThumb', 'dctSrcRow', 'dctRowPlot'],
  sumBasis: ['dctSumPage'],
  oneD: ['dctRowBasis', 'dctRowCoeff'],
  twopass: ['passOriginal', 'passTemp', 'passFinal', 'passRow'],
  coeff: ['dctBlockOriginal', 'dctMain', 'dctBasis', 'dctTermBasis', 'dctTermContribution'],
  rebuild: ['rebuildTarget', 'rebuildSum', 'rebuildTerm', 'rebuildBasisIndex', 'rebuildBars', 'rebuildInfo']
};

function expectedIdsFor(entry) {
  if (entry.chapter === 'dct') {
    const view = page.DCT_VIEWS[entry.subIndex];
    const ids = expectedByDctView[view];
    assert.ok(ids, '未定义的 DCT 视图：' + view);
    return ids;
  }
  const stepId = page.STEPS[entry.step].id;
  const ids = expectedByStepId[stepId];
  assert.ok(ids, '未定义的步骤：' + stepId);
  return ids;
}

const sourceIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'source'; });
const subsampleIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'subsample'; });
const blockIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'block'; });
const zigzagIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'zigzag'; });
/* DCT 子页按视图名定位：视图顺序调整（插页）不会让用例点到别的页 */
function findDctView(view) {
  return findFlowIndex(function (entry) {
    return entry.chapter === 'dct' && page.DCT_VIEWS[entry.subIndex] === view;
  });
}
const sumIndex = findDctView('sumBasis');
const oneDIndex = findDctView('oneD');
const twoPassIndex = findDctView('twopass');
const dctCoeffIndex = findDctView('coeff');
const dctRebuildIndex = findDctView('rebuild');
const rleIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'rle'; });

let passed = 0;
let failed = 0;
function test(name, body) {
  try {
    body();
    passed += 1;
    console.log('PASS  ' + name);
  } catch (error) {
    failed += 1;
    console.error('FAIL  ' + name);
    console.error('      ' + error.message);
  }
}

test('初始化：示例数据与教学流节点均由页面配置驱动', function () {
  assert.strictEqual(window.DEMO_PHOTOS.length, 2);
  assert.strictEqual(window.DEMO_PHOTOS[0].width, 1024);
  assert.strictEqual(window.DEMO_PHOTOS[1].width, 640);
  assert.strictEqual(store.stepper.children.length, flowEntries.length);
  store.stepper.children.forEach(function (button, index) {
    assert.strictEqual(button.getAttribute('data-index'), String(index));
  });
  assert.strictEqual(store.stepTitle.textContent, page.flowStep(0).title);
  /* 首节点是纯文字的“00 开篇”，因此这里只校验演示台已渲染出内容 */
  assert.ok(String(store.stage.innerHTML).length > 0, '首个节点未渲染出内容');
});

/* 量化页的算式区与标尺挂在左侧说明面板里（首屏只留四宫格），所以渲染结果要连面板一起看 */
function renderedHTML() {
  const panel = store.stepPanel;
  const panelHTML = panel && panel.children
    ? panel.children.map(function (child) { return child.innerHTML || ''; }).join('')
    : '';
  return store.stage.innerHTML + panelHTML;
}

test('开篇节点单独成页，只用文字点明两条心理视觉原理', function () {
  const entry = flowEntries[0];
  assert.strictEqual(page.STEPS[entry.step].id, 'opening', '教学流第一节应是开篇节点');
  goTo(0);
  const html = store.stage.innerHTML;
  assert.ok(html.indexOf('opening-rule') >= 0, '开篇页缺少两条原理的条目');
  assert.ok(html.indexOf('心理视觉原理') >= 0, '开篇页未点明这是心理视觉原理');
  assert.ok(html.indexOf('亮度 / 颜色感知') >= 0, '缺少 01 亮度/颜色感知');
  assert.ok(html.indexOf('低 / 高频信号感知') >= 0, '缺少 02 低/高频信号感知');
  assert.ok(html.indexOf('<canvas') < 0, '开篇页不应放任何图片/画布');
  assert.ok(page.chapterLabel(entry) === '00', '开篇章节应编号 00，后续 01–09 不顺延');
  assert.strictEqual(page.chapterLabel(flowEntries[1]), '01', '开篇之后的第一节仍应编号 01');
});

test('章节编号稳定：DCT 7 个子页与视图一一对应，独立基函数页已并入 05.3', function () {
  const dctEntries = flowEntries.filter(function (entry) { return entry.chapter === 'dct'; });
  assert.strictEqual(dctEntries.length, 7, 'DCT 应为 7 页');
  assert.strictEqual(dctEntries.length, page.DCT_VIEWS.length, 'DCT 页数与视图数应一致');
  assert.ok(page.DCT_VIEWS.indexOf('basisGrid') === -1, '不应再有独立基函数页');
  assert.deepStrictEqual(dctEntries.map(page.chapterLabel),
    page.DCT_VIEWS.map(function (view, index) { return '05.' + (index + 1); }));
  assert.strictEqual(page.chapterLabel(dctEntries[0]), '05.1');
});

test('全部教学流节点均渲染出预期画布与容器', function () {
  flowEntries.forEach(function (entry, index) {
    try {
      goTo(index);
      assert.strictEqual(store.stepTitle.textContent, page.flowStep(index).title);
      const html = renderedHTML();
      expectedIdsFor(entry).forEach(function (id) {
        assert.ok(html.indexOf(id) >= 0, '第 ' + (index + 1) + ' 节点缺少 ' + id);
      });
    } catch (error) {
      throw new Error('第 ' + (index + 1) + ' 节点（' + page.STEPS[entry.step].id + '）：' + error.message + '\n' + error.stack);
    }
  });
});

test('内置 1024×1024 与 640×640 两个原生样例均提供', function () {
  assert.strictEqual(window.DEMO_PHOTOS.length, 2);
  assert.strictEqual(window.DEMO_PHOTOS[0].width, 1024);
  assert.strictEqual(window.DEMO_PHOTOS[0].height, 1024);
  assert.strictEqual(window.DEMO_PHOTOS[1].width, 640);
  assert.strictEqual(window.DEMO_PHOTOS[1].height, 640);
});

test('鼠标悬浮实时预览但不改确认选区', function () {
  goTo(sourceIndex);
  const selected = /\((\d+), (\d+)\)/.exec(store.blockPreviewHead.innerHTML);
  assert.ok(selected, '缺少当前选中块坐标');
  store.sourceCanvas.fire('mousemove', { clientX: 50, clientY: 50 });
  pumpFrames();
  assert.ok(store.blockPreviewHead.innerHTML.indexOf('悬浮') >= 0);
  assert.ok(store.blockPreviewHead.innerHTML.indexOf('(16, 16)') >= 0);
  goTo(blockIndex);
  assert.ok(store.stepParams.innerHTML.indexOf('(' + selected[1] + ', ' + selected[2] + ')') >= 0);
});

test('点击源图同步 8×8 预览与后续块坐标', function () {
  goTo(sourceIndex);
  store.sourceCanvas.fire('click', { clientX: 100, clientY: 300 });
  assert.ok(store.stage.innerHTML.indexOf('blockPreview') >= 0);
  assert.ok(store.blockPreviewHead.innerHTML.indexOf('(32, 96)') >= 0);
  goTo(blockIndex);
  assert.ok(store.stepParams.innerHTML.indexOf('(32, 96)') >= 0);
});

test('切步不会自动跳步或自动播放', function () {
  goTo(sourceIndex);
  const title = store.stepTitle.textContent;
  pump(200);
  assert.strictEqual(store.stepTitle.textContent, title);
});

test('所有工具按钮触发的动画不抛错并产生读数', function () {
  for (let index = 0; index < flowEntries.length; index++) {
    goTo(index);
    const buttons = store.stepTools.children.slice();
    buttons.forEach(function (button) {
      button.fire('click');
      pump(220);
    });
  }
  assert.ok(store.quantReadout.textContent.length > 0);
  assert.ok(store.huffReadout.textContent.length > 0);
  assert.ok(store.assemblyReadout.textContent.length > 0);
  assert.ok(store.decodeReadout.textContent.length > 0);
  assert.ok(store.idctReadout.textContent.length > 0);
});

test('量化页：QF 拉杆联动四宫格与置零读数', function () {
  const quantIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'quant'; });
  goTo(quantIndex);
  const html = store.stage.innerHTML;
  assert.ok(html.indexOf('quantQfRange') >= 0, '缺少 QF 拉杆');
  assert.ok(html.indexOf('qf-meta') < 0 && html.indexOf('qfScale') < 0,
    'QF 面板只留拉杆：不应再有 scale / 平均步长 / 置零 三个读数卡');
  assert.ok(html.indexOf('拖动即重算') < 0, 'QF 面板只留拉杆：不应再有拖动说明文字');
  assert.ok(html.indexOf('qfMini0') < 0 && html.indexOf('qfCurve') < 0, 'QF 面板应只留拉杆，不再画三档小图与曲线');
  function zerosAt() {
    const matched = /置零系数<\/span><b>(\d+) \/ 64/.exec(store.stepParams.innerHTML);
    assert.ok(matched, '缺少置零系数读数');
    return Number(matched[1]);
  }
  const defaultZeros = zerosAt();
  /* QF 调小 → 步长变大 → 归零的格变多；读数与统计卡都走同一个 quantView() */
  store.quantQfRange.value = '10';
  store.quantQfRange.fire('input');
  store.quantQfRange.fire('change');
  assert.ok(zerosAt() > defaultZeros, 'QF 调小后置零数没有增加：' + zerosAt());
  assert.strictEqual(store.qfFootQuality.textContent, '10', '统计卡没跟上 QF');
  /* 复位，后面的用例仍按默认 QF=50 断言 */
  store.quantQfRange.value = '50';
  store.quantQfRange.fire('input');
  store.quantQfRange.fire('change');
  assert.strictEqual(zerosAt(), defaultZeros, '复位 QF=50 后置零数未回到默认值');
});

test('DCT 行列分解视图：三张矩阵 + 当前行宽图，不含图注/读数/返回按钮', function () {
  goTo(twoPassIndex);
  const tools = store.stepTools.children;
  const twoPass = tools.find(function (button) { return button.getAttribute('data-action') === 'twopass'; });
  assert.ok(twoPass, '缺少行列分解按钮');
  twoPass.fire('click');
  pump(40);
  const html = store.stage.innerHTML;
  assert.ok(html.indexOf('passTemp') >= 0);
  assert.ok(html.indexOf('passFinal') >= 0);
  assert.ok(html.indexOf('passRow') >= 0);
  assert.strictEqual(store.passTemp.width, store.passTemp.height);
  assert.strictEqual(store.passFinal.width, store.passFinal.height);
  assert.ok(html.indexOf('passReadout') < 0, '读数行已删除，不应再渲染');
  assert.ok(html.indexOf('passBack') < 0, '底部按钮已删除，不应再渲染');
  assert.ok(!store.passBack, '返回按钮节点不应存在');
  /* 切页改走底部步骤条 */
  goTo(dctCoeffIndex);
  assert.strictEqual(store.stepTitle.textContent, page.flowStep(dctCoeffIndex).title);
  assert.ok(store.stage.innerHTML.indexOf('dctMain') >= 0);
});

test('DCT 05.3 同页切换 8 个余弦基与加权合成', function () {
  goTo(sumIndex);
  assert.ok(store.stage.innerHTML.indexOf('dctSumPage') >= 0, '默认应显示加权合成图');
  let tabs = store.stage.children.filter(function (node) { return node.getAttribute('data-sumview'); });
  assert.strictEqual(tabs.length, 2, '应有 basis / weighted 两个页内按钮');
  assert.strictEqual(tabs[0].getAttribute('data-sumview'), 'basis');
  tabs[0].fire('click');
  assert.ok(store.stage.innerHTML.indexOf('dctCosineGrid') >= 0, '切到基函数后应显示 8 个余弦波');
  assert.strictEqual(store.stage.innerHTML.indexOf('dctSumPage'), -1, '基函数视图不应同时保留加权画布');
  tabs = store.stage.children.filter(function (node) { return node.getAttribute('data-sumview'); });
  tabs[1].fire('click');
  assert.ok(store.stage.innerHTML.indexOf('dctSumPage') >= 0, '切回加权合成后应恢复画布');
});

test('DCT 一维分解视图：8 个行选择与余弦加权画布', function () {
  goTo(oneDIndex);
  assert.ok(store.stage.innerHTML.indexOf('dctRowBasis') >= 0, '缺少余弦加权画布');
  assert.ok(store.stage.innerHTML.indexOf('dctRowReadout') < 0, '图注与读数已移除，不应再渲染');
  const rows = store.stage.children.filter(function (node) {
    return node.tagName === 'BUTTON' && node.getAttribute('data-index') !== null;
  });
  assert.ok(rows.length >= 8, '至少应有 8 个行选择按钮（可能另含示例行）');
  rows[2].fire('click');
  assert.ok(store.stage.innerHTML.indexOf('第 3 行') >= 0, '切换行后像素条说明未更新');
});

test('DCT 重建视图：64 张基图索引随步进高亮，点选可定位到该项', function () {
  goTo(dctRebuildIndex);
  assert.ok(store.stage.innerHTML.indexOf('rebuildBasisIndex') >= 0, '缺少 64 张基图索引');
  assert.ok(store.rebuildBasisIndex.width > 0, '基图索引画布未绘制');
  function stackedCount() {
    const matched = /已叠加项<\/span><b>(\d+) \/ 64/.exec(store.stepParams.innerHTML);
    assert.ok(matched, '缺少“已叠加项”读数');
    return Number(matched[1]);
  }
  /* 点左上角第一格（u = 0, v = 0）：步进应停在“DC 刚被加入”的那一步 */
  store.rebuildBasisIndex.fire('click', { clientX: 39, clientY: 39 });
  const first = stackedCount();
  assert.ok(first >= 1 && first <= 64, '点选基图后已叠加项数越界：' + first);
  store.rebuildBasisIndex.fire('click', { clientX: 39, clientY: 39 });
  assert.strictEqual(stackedCount(), first, '重复点同一格应停在同一项');
});

test('DCT 二维系数视图：逐项巡览一拍一项，手动步进后暂停', function () {
  goTo(dctCoeffIndex);
  const info = store.coeffTourInfo;
  assert.ok(info, '缺少巡览读数条');
  assert.ok(/第 1 \/ 64 项/.test(info.textContent), '巡览未从第 1 项开始：' + info.textContent);
  /* 进入该页会自动开始巡览：一拍走一项，读数条跟着换 */
  pump(1);
  assert.ok(/第 2 \/ 64 项/.test(info.textContent), '自动巡览没有前进：' + info.textContent);
  const next = store.stage.children.filter(function (button) {
    return button.getAttribute('data-coeff') === 'next';
  })[0];
  assert.ok(next, '缺少“下一项”按钮');
  next.fire('click');
  assert.ok(/第 3 \/ 64 项/.test(info.textContent), '手动步进没有前进：' + info.textContent);
  assert.strictEqual(store.coeffPlay.textContent, '播放', '手动步进后巡览应暂停');
});

test('游程编码页：前 4 个典型符号的解剖卡', function () {
  goTo(rleIndex);
  const html = store.stage.innerHTML;
  assert.ok(html.indexOf('rle-guide') < 0, '三句导语已删除，不应再渲染');
  assert.ok(html.indexOf('rle-anatomy-card') >= 0, '缺少符号解剖卡');
  assert.ok(html.indexOf('run = ') >= 0, '解剖卡未说明 run 的含义');
  assert.ok(html.indexOf('size = ') >= 0, '解剖卡未说明 size 的含义');
  assert.ok(/跳过 [1-9]\d* 个 0/.test(html), '解剖卡缺少“跳过非零个 0”的实例');
  assert.ok(html.indexOf('幅值位') >= 0, '解剖卡未给出幅值位');
  /* 播放一拍：读数应换成「第 N 个符号」的白话解释 */
  const play = store.stepTools.children.find(function (button) {
    return button.getAttribute('data-action') === 'rle';
  });
  assert.ok(play, '缺少播放游程编码按钮');
  play.fire('click');
  pump(3);
  assert.ok(store.rleReadout.textContent.indexOf('个符号') >= 0, '读数未跟随扫描进度');
});

test('Huffman 页合并展示位流与 T.81 标准表，独立的 Huffman 表节点已移除', function () {
  assert.strictEqual(flowEntries.some(function (entry) { return page.STEPS[entry.step].id === 'huffTable'; }), false,
    '教学流不应再有独立的 Huffman 表节点');
  const huffIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'huffman'; });
  goTo(huffIndex);
  const html = store.stage.innerHTML;
  assert.ok(html.indexOf('huffBits') >= 0, '合并页缺少位流');
  assert.ok(html.indexOf('t81DcTable') >= 0, '合并页缺少 DC 标准表');
  assert.ok(html.indexOf('t81AcTable') >= 0, '合并页缺少 AC 标准表上半');
  assert.ok(html.indexOf('t81AcTable2') >= 0, '合并页缺少 AC 标准表下半');
  assert.ok(html.indexOf('码字从哪里查') < 0, '表标题已删除，不应再渲染');
  assert.ok(html.indexOf('本块位流 · 一格') < 0, '位流标题已删除，不应再渲染');
  assert.ok(html.indexOf('huff-saving') < 0, '收益读数已删除，不应再渲染');
});

test('MATLAB 实测节点：彩色实测图表由导出的实测数据驱动', function () {
  const data = sandbox.window.MATLAB_RESULTS;
  assert.ok(data, '缺少 web/matlab_results.js');
  assert.strictEqual(data.rows.length, 70, '实测组数应为 70（60 自编 + 10 imwrite）');
  assert.strictEqual(data.image.key, 'demo_photo_1024_page', '输入应为 1024 风景照片');
  assert.strictEqual(data.subsamplings.length, 3, '应有 3 种采样');
  assert.strictEqual(data.qualities.length, 10, '应有 10 档 QF');
  assert.strictEqual(data.matchedRate.length, 12, '应有 12 个等码率插值点');
  /* 前端按方法下标配线型（0 蓝实线 / 1 橙虚线 / 2 青点线），顺序必须与导出脚本一致。
     sandbox 里的数组原型与宿主不同，deepStrictEqual 会因原型差异失败，改成比对拼接串。 */
  assert.strictEqual(data.methods.map(function (method) { return method.key; }).join(','),
    'custom_jpeg,custom_uniform,matlab_jpeg', '方法顺序与前端线型约定不一致');
  assert.strictEqual(data.subsamplings.map(function (item) { return item.key; }).join(','),
    '444,422,420', '采样顺序与前端线型约定不一致');

  /* 10.1 是风景照片自己的彩色实测：直接用 color_reference.js，屏幕上的每个点都要能对上
     results/color_reference.json（自编频率加权 30 组），所以这里连“30 组 / 3 种采样”一起断言 */
  const color = sandbox.window.COLOR_REFERENCE;
  assert.ok(color, '缺少 web/color_reference.js');
  assert.strictEqual(color.cases.length, 30, '彩色实测应为 30 组');
  assert.strictEqual(color.cases.map(function (item) { return item.subsampling; })
    .filter(function (value, index, list) { return list.indexOf(value) === index; }).sort().join(','),
  '420,422,444', '彩色实测应覆盖三种采样');

  const colorIndex = findFlowIndex(function (entry) { return page.STEPS[entry.step].id === 'matlabColor'; });
  goTo(colorIndex);
  assert.ok(store.stage.innerHTML.indexOf('matlab-legend') >= 0, '彩色页缺少图例');
  assert.ok(store.stage.innerHTML.indexOf('matlab-takeaway') >= 0, '彩色页缺少一句话结论');
  assert.ok(store.matlabColorChart.width > 0, '彩色页画布未绘制');
  assert.strictEqual(page.chapterLabel(flowEntries[colorIndex]), '10');

  /* 实验章顺序：09 一页量化失真 → 10 彩色实测 → 11 频带截断 */
  const experimentChapters = ['quantError', 'matlab', 'bandLimit', 'qfValue'];
  const chapterOrder = flowEntries
    .filter(function (entry) { return experimentChapters.indexOf(entry.chapter) >= 0; })
    .map(function (entry) { return page.STEPS[entry.step].id; })
    .join(',');
  assert.strictEqual(chapterOrder, 'qfDistortion,matlabColor,bandLimit,qfValue',
    '实验章节点顺序不对');
  assert.strictEqual(flowEntries.length, 29, '实验五合并为一页后应为 29 个节点');
});

test('默认 4:2:0 下色度局部对比完整且不出现说明文字行', function () {
  goTo(subsampleIndex);
  assert.ok(store.stepParams.innerHTML.indexOf('4:2:0') >= 0);
  assert.ok(store.stage.innerHTML.indexOf('subCropBefore') >= 0, '缺少局部对比画布');
  assert.strictEqual(store.stage.innerHTML.indexOf('subCropNote'), -1, '不应出现局部对比说明文字');
  assert.strictEqual(store.stage.innerHTML.indexOf('subGroupNote'), -1, '不应出现采样组说明文字');
  assert.strictEqual(store.subCropBefore.style.maxWidth, '330px', '局部对比画布显示宽度应放大到 330px');
  const html = store.stage.innerHTML;
  assert.ok(html.indexOf('subCbOriginal') < html.indexOf('subCrOriginal') &&
    html.indexOf('subCrOriginal') < html.indexOf('subCbSmall'), 'Cb/Cr 原图应分别排在下采样图上方');
});

test('步骤条可手动切换节点', function () {
  goTo(sourceIndex);
  assert.strictEqual(store.stepTitle.textContent, page.flowStep(sourceIndex).title);
  goTo(zigzagIndex);
  assert.strictEqual(store.stepTitle.textContent, page.flowStep(zigzagIndex).title);
});

console.log('\n' + passed + ' passed, ' + failed + ' failed');
if (failed > 0) process.exit(1);
