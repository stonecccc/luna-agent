#!/usr/bin/env node
/**
 * 零依赖 ISO/IEC 18004 二维码编码与渲染模块（ESM）
 * - 支持 Byte 模式、纠错级别 L / M / Q / H、Version 1..20（最多容纳 858 字节）
 * - 导出纯内联高清 SVG（用于本机内存态微页弹窗）与终端 Unicode 半块字符渲染（用于纯终端兜底）
 * - 零第三方依赖、零临时文件落盘、零个人数据
 */

// GF(256) 对数/指数表（多项式 x^8 + x^4 + x^3 + x^2 + 1 = 0x11D）
const GF_EXP = new Uint8Array(512);
const GF_LOG = new Uint8Array(256);
(() => {
  let x = 1;
  for (let i = 0; i < 255; i += 1) {
    GF_EXP[i] = x;
    GF_LOG[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i += 1) {
    GF_EXP[i] = GF_EXP[i - 255];
  }
})();

function gfMul(a, b) {
  if (a === 0 || b === 0) return 0;
  return GF_EXP[GF_LOG[a] + GF_LOG[b]];
}

function rsGeneratorPoly(ecCount) {
  let poly = new Uint8Array([1]);
  for (let i = 0; i < ecCount; i += 1) {
    const next = new Uint8Array(poly.length + 1);
    const factor = GF_EXP[i];
    for (let j = 0; j < poly.length; j += 1) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], factor);
    }
    poly = next;
  }
  return poly;
}

function rsComputeRemainder(data, ecCount) {
  const gen = rsGeneratorPoly(ecCount);
  const rem = new Uint8Array(ecCount);
  for (let i = 0; i < data.length; i += 1) {
    const factor = data[i] ^ rem[0];
    rem.copyWithin(0, 1);
    rem[ecCount - 1] = 0;
    if (factor !== 0) {
      for (let j = 0; j < ecCount; j += 1) {
        rem[j] ^= gfMul(gen[j + 1], factor);
      }
    }
  }
  return rem;
}

// 纠错级别映射（格式信息 2-bit 标识：L=01, M=00, Q=11, H=10）
const EC_LEVELS = {
  L: { index: 0, formatBits: 0b01 },
  M: { index: 1, formatBits: 0b00 },
  Q: { index: 2, formatBits: 0b11 },
  H: { index: 3, formatBits: 0b10 },
};

// Version 1..20 的 [ecCodewordsPerBlock, numBlocks]（顺序 L, M, Q, H）
// 数据严格依照 ISO/IEC 18004 Table 9
const EC_TABLE = [
  null,
  [
    [7, 1],
    [10, 1],
    [13, 1],
    [17, 1],
  ], // v1
  [
    [10, 1],
    [16, 1],
    [22, 1],
    [28, 1],
  ], // v2
  [
    [15, 1],
    [26, 1],
    [18, 2],
    [22, 2],
  ], // v3
  [
    [20, 1],
    [18, 2],
    [26, 2],
    [16, 4],
  ], // v4
  [
    [26, 1],
    [24, 2],
    [18, 4],
    [22, 4],
  ], // v5
  [
    [18, 2],
    [16, 4],
    [24, 4],
    [28, 4],
  ], // v6
  [
    [20, 2],
    [18, 4],
    [18, 6],
    [26, 5],
  ], // v7
  [
    [24, 2],
    [22, 4],
    [22, 6],
    [26, 6],
  ], // v8
  [
    [30, 2],
    [22, 5],
    [20, 8],
    [24, 8],
  ], // v9
  [
    [18, 4],
    [26, 5],
    [24, 8],
    [28, 8],
  ], // v10
  [
    [20, 4],
    [30, 5],
    [28, 8],
    [24, 11],
  ], // v11
  [
    [24, 4],
    [22, 8],
    [26, 10],
    [28, 11],
  ], // v12
  [
    [26, 4],
    [22, 9],
    [24, 12],
    [22, 16],
  ], // v13
  [
    [30, 4],
    [24, 9],
    [20, 16],
    [24, 16],
  ], // v14
  [
    [22, 6],
    [24, 10],
    [30, 12],
    [24, 18],
  ], // v15
  [
    [24, 6],
    [28, 10],
    [24, 17],
    [30, 16],
  ], // v16
  [
    [28, 6],
    [28, 11],
    [28, 16],
    [28, 19],
  ], // v17
  [
    [30, 6],
    [26, 13],
    [28, 18],
    [28, 21],
  ], // v18
  [
    [28, 7],
    [26, 14],
    [26, 21],
    [26, 25],
  ], // v19
  [
    [28, 8],
    [26, 16],
    [30, 20],
    [28, 25],
  ], // v20
];

function getAlignmentPositions(version) {
  if (version === 1) return [];
  const count = Math.floor(version / 7) + 2;
  const size = version * 4 + 17;
  const step = version === 32 ? 26 : Math.ceil((size - 13) / (count * 2 - 2)) * 2;
  const res = [6];
  for (let pos = size - 7; res.length < count; pos -= step) {
    res.splice(1, 0, pos);
  }
  return res;
}

function getNumRawDataModules(version) {
  let result = (16 * version + 128) * version + 64;
  if (version >= 2) {
    const numAlign = Math.floor(version / 7) + 2;
    result -= (25 * numAlign - 10) * numAlign - 55;
    if (version >= 7) result -= 36;
  }
  return result;
}

function getNumDataCodewords(version, ecLevel) {
  const [ecPerBlock, numBlocks] = EC_TABLE[version][ecLevel.index];
  return Math.floor(getNumRawDataModules(version) / 8) - ecPerBlock * numBlocks;
}

function selectVersion(byteLength, ecLevel) {
  for (let v = 1; v <= 20; v += 1) {
    const countBits = v <= 9 ? 8 : 16;
    const neededBits = 4 + countBits + byteLength * 8;
    const capacityBits = getNumDataCodewords(v, ecLevel) * 8;
    if (neededBits <= capacityBits) return v;
  }
  throw new Error(`QR 载荷过长（${byteLength} 字节），超出最大容量`);
}

function buildDataCodewords(bytes, version, ecLevel) {
  const capacity = getNumDataCodewords(version, ecLevel);
  const bits = [];
  const pushBits = (val, len) => {
    for (let i = len - 1; i >= 0; i -= 1) {
      bits.push((val >>> i) & 1);
    }
  };
  // Byte mode indicator = 0100
  pushBits(0b0100, 4);
  pushBits(bytes.length, version <= 9 ? 8 : 16);
  for (const b of bytes) pushBits(b, 8);

  // Terminator (up to 4 zero bits)
  const capBits = capacity * 8;
  const termLen = Math.min(4, capBits - bits.length);
  pushBits(0, termLen);
  while (bits.length % 8 !== 0) bits.push(0);

  const codewords = new Uint8Array(capacity);
  let byteIdx = 0;
  for (let i = 0; i < bits.length; i += 8) {
    let val = 0;
    for (let j = 0; j < 8; j += 1) val = (val << 1) | bits[i + j];
    codewords[byteIdx++] = val;
  }
  // Pad bytes 0xEC, 0x11 alternating
  let padToggle = 0;
  while (byteIdx < capacity) {
    codewords[byteIdx++] = padToggle === 0 ? 0xec : 0x11;
    padToggle ^= 1;
  }
  return codewords;
}

function interleaveWithEcc(dataCodewords, version, ecLevel) {
  const [ecPerBlock, numBlocks] = EC_TABLE[version][ecLevel.index];
  const rawCodewords = Math.floor(getNumRawDataModules(version) / 8);
  const numShortBlocks = numBlocks - (rawCodewords % numBlocks);
  const shortBlockLen = Math.floor(rawCodewords / numBlocks);

  const blocks = [];
  let offset = 0;
  for (let i = 0; i < numBlocks; i += 1) {
    const dataLen = shortBlockLen - ecPerBlock + (i < numShortBlocks ? 0 : 1);
    const dataSlice = dataCodewords.subarray(offset, offset + dataLen);
    offset += dataLen;
    const ecc = rsComputeRemainder(dataSlice, ecPerBlock);
    blocks.push({ data: dataSlice, ecc });
  }

  const result = [];
  const maxDataLen = shortBlockLen - ecPerBlock + 1;
  for (let i = 0; i < maxDataLen; i += 1) {
    for (const b of blocks) {
      if (i < b.data.length) result.push(b.data[i]);
    }
  }
  for (let i = 0; i < ecPerBlock; i += 1) {
    for (const b of blocks) result.push(b.ecc[i]);
  }
  return Uint8Array.from(result);
}

function createFunctionMatrix(version) {
  const size = version * 4 + 17;
  const modules = Array.from({ length: size }, () => new Uint8Array(size));
  const isFunc = Array.from({ length: size }, () => new Uint8Array(size));

  const setFunc = (x, y, dark) => {
    if (x < 0 || y < 0 || x >= size || y >= size) return;
    modules[y][x] = dark ? 1 : 0;
    isFunc[y][x] = 1;
  };

  // Timing patterns
  for (let i = 0; i < size; i += 1) {
    setFunc(6, i, i % 2 === 0);
    setFunc(i, 6, i % 2 === 0);
  }

  // Finder patterns + separators
  const drawFinder = (cx, cy) => {
    for (let dy = -4; dy <= 4; dy += 1) {
      for (let dx = -4; dx <= 4; dx += 1) {
        const dist = Math.max(Math.abs(dx), Math.abs(dy));
        setFunc(cx + dx, cy + dy, dist !== 2 && dist !== 4);
      }
    }
  };
  drawFinder(3, 3);
  drawFinder(size - 4, 3);
  drawFinder(3, size - 4);

  // Alignment patterns
  const alignPos = getAlignmentPositions(version);
  for (let i = 0; i < alignPos.length; i += 1) {
    for (let j = 0; j < alignPos.length; j += 1) {
      const isCorner =
        (i === 0 && j === 0) ||
        (i === 0 && j === alignPos.length - 1) ||
        (i === alignPos.length - 1 && j === 0);
      if (isCorner) continue;
      const cx = alignPos[i];
      const cy = alignPos[j];
      for (let dy = -2; dy <= 2; dy += 1) {
        for (let dx = -2; dx <= 2; dx += 1) {
          setFunc(cx + dx, cy + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
        }
      }
    }
  }

  // Reserve format info areas (actual bits written after mask selection)
  for (let i = 0; i <= 8; i += 1) {
    setFunc(8, i, false);
    setFunc(i, 8, false);
  }
  for (let i = size - 8; i < size; i += 1) {
    setFunc(8, i, false);
    setFunc(i, 8, false);
  }
  // Dark module
  setFunc(8, size - 8, true);

  // Version info for version >= 7
  if (version >= 7) {
    let rem = version;
    for (let i = 0; i < 12; i += 1) {
      rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
    }
    const bits = (version << 12) | rem;
    for (let i = 0; i < 18; i += 1) {
      const bit = ((bits >>> i) & 1) !== 0;
      const a = size - 11 + (i % 3);
      const b = Math.floor(i / 3);
      setFunc(a, b, bit);
      setFunc(b, a, bit);
    }
  }

  return { size, modules, isFunc };
}

function drawFormatBits(modules, size, ecLevel, mask) {
  const data = (ecLevel.formatBits << 3) | mask;
  let rem = data;
  for (let i = 0; i < 10; i += 1) {
    rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
  }
  const bits = ((data << 10) | rem) ^ 0x5412;

  for (let i = 0; i <= 5; i += 1) modules[i][8] = (bits >>> i) & 1;
  modules[7][8] = (bits >>> 6) & 1;
  modules[8][8] = (bits >>> 7) & 1;
  modules[8][7] = (bits >>> 8) & 1;
  for (let i = 9; i < 15; i += 1) modules[8][14 - i] = (bits >>> i) & 1;

  for (let i = 0; i < 8; i += 1) modules[8][size - 1 - i] = (bits >>> i) & 1;
  for (let i = 8; i < 15; i += 1) modules[size - 15 + i][8] = (bits >>> i) & 1;
  modules[size - 8][8] = 1;
}

function placeDataCodewords(modules, isFunc, size, codewords) {
  let bitIdx = 0;
  const totalBits = codewords.length * 8;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let vert = 0; vert < size; vert += 1) {
      for (let j = 0; j < 2; j += 1) {
        const x = right - j;
        const upward = ((right + 1) & 2) === 0;
        const y = upward ? size - 1 - vert : vert;
        if (!isFunc[y][x] && bitIdx < totalBits) {
          const bit = (codewords[bitIdx >>> 3] >>> (7 - (bitIdx & 7))) & 1;
          modules[y][x] = bit;
          bitIdx += 1;
        }
      }
    }
  }
}

function maskBit(mask, x, y) {
  switch (mask) {
    case 0:
      return (x + y) % 2 === 0;
    case 1:
      return y % 2 === 0;
    case 2:
      return x % 3 === 0;
    case 3:
      return (x + y) % 3 === 0;
    case 4:
      return (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0;
    case 5:
      return ((x * y) % 2) + ((x * y) % 3) === 0;
    case 6:
      return (((x * y) % 2) + ((x * y) % 3)) % 2 === 0;
    case 7:
      return (((x + y) % 2) + ((x * y) % 3)) % 2 === 0;
    default:
      return false;
  }
}

function applyMask(modules, isFunc, size, mask) {
  for (let y = 0; y < size; y += 1) {
    for (let x = 0; x < size; x += 1) {
      if (!isFunc[y][x] && maskBit(mask, x, y)) {
        modules[y][x] ^= 1;
      }
    }
  }
}

function computePenalty(modules, size) {
  let penalty = 0;
  // Rule 1: adjacent modules in row/column
  for (let y = 0; y < size; y += 1) {
    let runColor = modules[y][0];
    let runLen = 1;
    for (let x = 1; x < size; x += 1) {
      if (modules[y][x] === runColor) {
        runLen += 1;
        if (runLen === 5) penalty += 3;
        else if (runLen > 5) penalty += 1;
      } else {
        runColor = modules[y][x];
        runLen = 1;
      }
    }
  }
  for (let x = 0; x < size; x += 1) {
    let runColor = modules[0][x];
    let runLen = 1;
    for (let y = 1; y < size; y += 1) {
      if (modules[y][x] === runColor) {
        runLen += 1;
        if (runLen === 5) penalty += 3;
        else if (runLen > 5) penalty += 1;
      } else {
        runColor = modules[y][x];
        runLen = 1;
      }
    }
  }
  // Rule 2: 2x2 blocks
  for (let y = 0; y < size - 1; y += 1) {
    for (let x = 0; x < size - 1; x += 1) {
      const c = modules[y][x];
      if (c === modules[y][x + 1] && c === modules[y + 1][x] && c === modules[y + 1][x + 1]) {
        penalty += 3;
      }
    }
  }
  // Rule 4: dark ratio balance
  let dark = 0;
  for (let y = 0; y < size; y += 1) {
    for (let x = 0; x < size; x += 1) dark += modules[y][x];
  }
  const total = size * size;
  const k = Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1;
  penalty += Math.max(0, k) * 10;
  return penalty;
}

/**
 * 编码字符串为标准 QR Code 布尔矩阵
 * @param {string} text
 * @param {'L'|'M'|'Q'|'H'} [ecLevelName='M']
 * @returns {{ version: number, size: number, modules: boolean[][] }}
 */
export function encodeQRMatrix(text, ecLevelName = 'M') {
  const ecLevel = EC_LEVELS[ecLevelName] || EC_LEVELS.M;
  const bytes = Buffer.from(String(text), 'utf8');
  const version = selectVersion(bytes.length, ecLevel);
  const dataCodewords = buildDataCodewords(bytes, version, ecLevel);
  const finalCodewords = interleaveWithEcc(dataCodewords, version, ecLevel);

  const { size, modules, isFunc } = createFunctionMatrix(version);
  placeDataCodewords(modules, isFunc, size, finalCodewords);

  let bestMask = 0;
  let bestPenalty = Number.POSITIVE_INFINITY;
  for (let mask = 0; mask < 8; mask += 1) {
    applyMask(modules, isFunc, size, mask);
    drawFormatBits(modules, size, ecLevel, mask);
    const p = computePenalty(modules, size);
    if (p < bestPenalty) {
      bestPenalty = p;
      bestMask = mask;
    }
    applyMask(modules, isFunc, size, mask);
  }

  applyMask(modules, isFunc, size, bestMask);
  drawFormatBits(modules, size, ecLevel, bestMask);

  return {
    version,
    size,
    modules: modules.map((row) => Array.from(row, (v) => v === 1)),
  };
}

/**
 * 生成纯内联高清 SVG 二维码（无外部依赖，纯白 Quiet Zone）
 */
export function renderQRSvg(text, options = {}) {
  const {
    ecLevel = 'M',
    margin = 4,
    darkColor = '#0B0B0C',
    lightColor = '#FFFFFF',
    sizePx = 260,
  } = options;
  const qr = encodeQRMatrix(text, ecLevel);
  const dim = qr.size + margin * 2;
  const paths = [];
  for (let y = 0; y < qr.size; y += 1) {
    for (let x = 0; x < qr.size; x += 1) {
      if (qr.modules[y][x]) {
        paths.push(`M${x + margin},${y + margin}h1v1h-1z`);
      }
    }
  }
  return [
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${dim} ${dim}" width="${sizePx}" height="${sizePx}" shape-rendering="crispEdges" role="img" aria-label="Luna Agent 配对二维码">`,
    `<rect width="${dim}" height="${dim}" fill="${lightColor}"/>`,
    `<path d="${paths.join('')}" fill="${darkColor}"/>`,
    '</svg>',
  ].join('');
}

/**
 * 生成终端 UTF-8 紧凑二维码（使用上下半块字符，白底黑码高对比度，隔桌面 1 米可直扫）
 */
export function renderQRTerminal(text, options = {}) {
  const { ecLevel = 'L', margin = 2, indent = '  ' } = options;
  const qr = encodeQRMatrix(text, ecLevel);
  const dim = qr.size + margin * 2;

  const isDark = (x, y) => {
    const mx = x - margin;
    const my = y - margin;
    if (mx < 0 || my < 0 || mx >= qr.size || my >= qr.size) return false;
    return qr.modules[my][mx];
  };

  // 在暗色终端上使用反色白底黑模块（ANSI 黑字白底 \x1b[30;47m）提升扫码识别率；支持 noAnsi 纯文本
  const useAnsi = options.ansi !== false;
  const prefix = useAnsi ? '\x1b[30;47m' : '';
  const suffix = useAnsi ? '\x1b[0m' : '';

  const lines = [];
  for (let y = 0; y < dim; y += 2) {
    let line = '';
    for (let x = 0; x < dim; x += 1) {
      const top = isDark(x, y);
      const bottom = y + 1 < dim ? isDark(x, y + 1) : false;
      if (top && bottom) line += '█';
      else if (top && !bottom) line += '▀';
      else if (!top && bottom) line += '▄';
      else line += ' ';
    }
    lines.push(`${indent}${prefix}${line}${suffix}`);
  }
  return lines.join('\n');
}
