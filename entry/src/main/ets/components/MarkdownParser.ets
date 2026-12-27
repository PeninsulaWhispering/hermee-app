/**
 * Markdown 纯 ArkTS 解析器（M18 对齐 dsh-go 渲染能力）：
 * 块：标题(h1-h4) / 段落 / 无序列表(按缩进分级) / 有序列表 / 任务列表 / 引用 / 分隔线 / 代码块(带语言) / 表格 / 图片
 * 行内：加粗 / 斜体 / 行内代码 / 链接 / 图片降级 alt / 搜索高亮
 */

export interface MdSpan {
  text: string;
  bold: boolean;
  italic: boolean;
  code: boolean;
  link: boolean;
  hl: boolean; // 搜索命中高亮
  url: string; // 链接目标（仅 link span 非空）
}

export interface MdBlock {
  type: string;      // 'h' | 'p' | 'li' | 'oli' | 'task' | 'quote' | 'hr' | 'code' | 'tbl' | 'img'
  level: number;     // 标题层级 1-4；oli 序号
  indent: number;    // 列表/引用缩进层级（1 起）
  text: string;
  imgPath: string;   // 图片 src
  imgAlt: string;
  spans: Array<MdSpan>;
  lines: Array<Array<MdSpan>>; // 代码块逐行 span
  cells: Array<Array<string>>; // 表格逐行单元格
  lang: string;      // 代码块语言
  checked: boolean;  // 任务列表是否勾选
}

/** 搜索高亮分段 */
export interface HlSeg {
  t: string;
  hl: boolean;
}

function mk(type: string): MdBlock {
  return {
    type: type, level: 0, indent: 1, text: '', imgPath: '', imgAlt: '',
    spans: [], lines: [], cells: [], lang: '', checked: false
  } as MdBlock;
}

/** 纯文本行 → 单 span（代码行/表格不需要行内解析） */
function plainSpans(text: string): Array<MdSpan> {
  return [{ text: text, bold: false, italic: false, code: false, link: false, hl: false, url: '' } as MdSpan];
}

/** 大小写不敏感高亮拆分 */
export function splitHighlight(spans: Array<MdSpan>, text: string, bold: boolean, italic: boolean,
  code: boolean, link: boolean, hlQuery: string, url: string): void {
  const pushSeg = (seg: string, hl: boolean): void => {
    if (seg.length > 0) {
      spans.push({ text: seg, bold: bold, italic: italic, code: code, link: link, hl: hl, url: url } as MdSpan);
    }
  };
  if (hlQuery.length === 0) {
    pushSeg(text, false);
    return;
  }
  const lower = text.toLowerCase();
  const q = hlQuery.toLowerCase();
  if (q.length === 0) {
    pushSeg(text, false);
    return;
  }
  let from = 0;
  while (from <= text.length) {
    const at = lower.indexOf(q, from);
    if (at < 0) {
      pushSeg(text.substring(from), false);
      break;
    }
    if (at > from) {
      pushSeg(text.substring(from, at), false);
    }
    pushSeg(text.substring(at, at + q.length), true);
    from = at + q.length;
  }
}

/** inline 语法 → spans（加粗/斜体/行内代码/链接；图片行内只留 alt） */
export function parseInline(src: string, hlQuery: string): Array<MdSpan> {
  const spans: Array<MdSpan> = [];
  let i = 0;
  let plain = '';
  const flush = (): void => {
    splitHighlight(spans, plain, false, false, false, false, hlQuery, '');
    plain = '';
  };
  while (i < src.length) {
    if (src.startsWith('![', i)) {
      const closeAlt = src.indexOf('](', i + 2);
      if (closeAlt > 0) {
        const close = src.indexOf(')', closeAlt + 2);
        if (close > 0) {
          flush();
          plain = plain + '🖼 ' + src.substring(i + 2, closeAlt);
          i = close + 1;
          continue;
        }
      }
    }
    if (src.startsWith('[', i)) {
      const closeAlt = src.indexOf('](', i + 1);
      if (closeAlt > 0) {
        const close = src.indexOf(')', closeAlt + 2);
        if (close > 0) {
          flush();
          splitHighlight(spans, src.substring(i + 1, closeAlt), false, false, false, true, hlQuery,
            src.substring(closeAlt + 2, close));
          i = close + 1;
          continue;
        }
      }
    }
    if (src.startsWith('`', i)) {
      const close = src.indexOf('`', i + 1);
      if (close > 0) {
        flush();
        splitHighlight(spans, src.substring(i + 1, close), false, false, true, false, '', '');
        i = close + 1;
        continue;
      }
    }
    if (src.startsWith('**', i) || src.startsWith('__', i)) {
      const mark = src.substring(i, i + 2);
      const close = src.indexOf(mark, i + 2);
      if (close > 0) {
        flush();
        // 粗体内继续解析行内语法（如 **含 `code` 或 [链接](url)**）
        const sub = parseInline(src.substring(i + 2, close), hlQuery);
        for (let q = 0; q < sub.length; q++) {
          const sq = sub[q];
          spans.push({
            text: sq.text, bold: true, italic: sq.italic, code: sq.code, link: sq.link, hl: sq.hl, url: sq.url
          } as MdSpan);
        }
        i = close + 2;
        continue;
      }
    }
    if (src.startsWith('*', i) && !src.startsWith('**', i)) {
      const close = src.indexOf('*', i + 1);
      if (close > 0) {
        flush();
        const sub = parseInline(src.substring(i + 1, close), hlQuery);
        for (let q = 0; q < sub.length; q++) {
          const sq = sub[q];
          spans.push({
            text: sq.text, bold: sq.bold, italic: true, code: sq.code, link: sq.link, hl: sq.hl, url: sq.url
          } as MdSpan);
        }
        i = close + 1;
        continue;
      }
    }
    if (src.startsWith('_', i) && !src.startsWith('__', i)) {
      const close = src.indexOf('_', i + 1);
      if (close > 0) {
        flush();
        splitHighlight(spans, src.substring(i + 1, close), false, true, false, false, hlQuery, '');
        i = close + 1;
        continue;
      }
    }
    plain = plain + src.charAt(i);
    i++;
  }
  flush();
  return spans;
}

/** 前导空格数（tab 记 2 格） */
function indentOf(line: string): number {
  let n = 0;
  for (let i = 0; i < line.length; i++) {
    const c = line.charAt(i);
    if (c === ' ') {
      n++;
    } else if (c === '\t') {
      n += 2;
    } else {
      break;
    }
  }
  return n;
}

/** 分隔线：--- / *** / ___ (≥3 个同字符) */
function isHr(t: string): boolean {
  if (t.length < 3) {
    return false;
  }
  const c = t.charAt(0);
  if (c !== '-' && c !== '*' && c !== '_') {
    return false;
  }
  for (let i = 1; i < t.length; i++) {
    if (t.charAt(i) !== c) {
      return false;
    }
  }
  return true;
}

/** 表格分隔行：| --- | :---: | ---: | */
function isTableSep(cells: Array<string>): boolean {
  if (cells.length === 0) {
    return false;
  }
  for (let i = 0; i < cells.length; i++) {
    const s = cells[i];
    if (s.length < 1) {
      return false;
    }
    let a = 0;
    let b = s.length;
    if (s.charAt(0) === ':') {
      a = 1;
    }
    if (s.length > a && s.charAt(s.length - 1) === ':') {
      b = s.length - 1;
    }
    if (b <= a) {
      return false;
    }
    for (let k = a; k < b; k++) {
      if (s.charAt(k) !== '-') {
        return false;
      }
    }
  }
  return true;
}

/** 切表格行：去首尾空单元，去两端空白 */
function splitRow(t: string): Array<string> {
  const parts = t.split('|');
  const cells: Array<string> = [];
  for (let i = 0; i < parts.length; i++) {
    cells.push(parts[i].trim());
  }
  if (cells.length > 0 && cells[0].length === 0) {
    cells.shift();
  }
  if (cells.length > 0 && cells[cells.length - 1].length === 0) {
    cells.pop();
  }
  return cells;
}

/** 行级解析 → 块数组；hlQuery 用于搜索高亮 */
export function parseMarkdown(src: string, hlQuery: string): Array<MdBlock> {
  const blocks: Array<MdBlock> = [];
  const lines = src.split('\n');
  let inCode = false;
  let codeLang = '';
  let codeLines: Array<string> = [];
  let tableRows: Array<Array<string>> = [];
  let quoteLines: Array<string> = [];
  let para: Array<string> = [];

  const flushCode = (): void => {
    if (codeLines.length === 0 && codeLang.length === 0) {
      return;
    }
    const b = mk('code');
    b.lang = codeLang;
    for (let k = 0; k < codeLines.length; k++) {
      b.lines.push(plainSpans(codeLines[k]));
    }
    blocks.push(b);
    codeLines = [];
    codeLang = '';
  };
  const flushPara = (): void => {
    if (para.length === 0) {
      return;
    }
    const b = mk('p');
    b.spans = parseInline(para.join('\n'), hlQuery);
    blocks.push(b);
    para = [];
  };
  const flushTable = (): void => {
    if (tableRows.length > 0) {
      const b = mk('tbl');
      b.cells = tableRows;
      blocks.push(b);
    }
    tableRows = [];
  };
  const flushQuote = (): void => {
    if (quoteLines.length > 0) {
      const b = mk('quote');
      b.spans = parseInline(quoteLines.join('\n'), hlQuery);
      blocks.push(b);
    }
    quoteLines = [];
  };
  const flushAllSoft = (): void => {
    flushPara();
    flushTable();
    flushQuote();
  };

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const t = line.trim();

    if (inCode) {
      if (t.startsWith('```')) {
        inCode = false;
        flushCode();
      } else {
        codeLines.push(line);
      }
      continue;
    }

    // 代码块围栏（可带语言）
    if (t.startsWith('```')) {
      flushAllSoft();
      inCode = true;
      codeLang = t.substring(3).trim();
      continue;
    }

    // 表格：连续含管道的行
    const isTable = t.indexOf('|') >= 0 && t.split('|').length >= 3 && !t.startsWith('>');
    if (isTable) {
      flushPara();
      flushQuote();
      const cells = splitRow(t);
      if (!isTableSep(cells)) {
        tableRows.push(cells);
      }
      continue;
    }
    if (tableRows.length > 0) {
      flushTable();
    }

    // 引用
    if (t.startsWith('>')) {
      flushPara();
      let q = t.substring(1);
      if (q.startsWith(' ')) {
        q = q.substring(1);
      }
      quoteLines.push(q);
      continue;
    }
    if (quoteLines.length > 0) {
      flushQuote();
    }

    if (t.length === 0) {
      flushPara();
      continue;
    }

    // 分隔线
    if (isHr(t)) {
      flushPara();
      blocks.push(mk('hr'));
      continue;
    }

    // 标题（#### 先判）
    if (t.startsWith('#### ')) {
      flushPara();
      const b = mk('h');
      b.level = 4;
      b.spans = parseInline(t.substring(5), hlQuery);
      blocks.push(b);
      continue;
    }
    if (t.startsWith('### ')) {
      flushPara();
      const b = mk('h');
      b.level = 3;
      b.spans = parseInline(t.substring(4), hlQuery);
      blocks.push(b);
      continue;
    }
    if (t.startsWith('## ')) {
      flushPara();
      const b = mk('h');
      b.level = 2;
      b.spans = parseInline(t.substring(3), hlQuery);
      blocks.push(b);
      continue;
    }
    if (t.startsWith('# ')) {
      flushPara();
      const b = mk('h');
      b.level = 1;
      b.spans = parseInline(t.substring(2), hlQuery);
      blocks.push(b);
      continue;
    }

    // 独占一行的图片
    if (t.startsWith('![')) {
      const closeAlt = t.indexOf('](');
      const close = closeAlt > 0 ? t.indexOf(')', closeAlt + 2) : -1;
      if (close > 0) {
        flushPara();
        const b = mk('img');
        b.imgPath = t.substring(closeAlt + 2, close);
        b.imgAlt = t.substring(2, closeAlt);
        blocks.push(b);
        continue;
      }
    }

    const ind = indentOf(line);
    const depth = ind >= 4 ? 3 : (ind >= 2 ? 2 : 1);

    // 任务列表：- [ ] / - [x] / * [x]
    if ((t.startsWith('- [') || t.startsWith('* [')) && t.length >= 5 && t.charAt(4) === ']' &&
      (t.charAt(3) === ' ' || t.charAt(3) === 'x' || t.charAt(3) === 'X')) {
      flushPara();
      const b = mk('task');
      b.checked = t.charAt(3) === 'x' || t.charAt(3) === 'X';
      b.indent = depth;
      const rest = t.length > 5 ? t.substring(6) : '';
      b.spans = parseInline(rest, hlQuery);
      blocks.push(b);
      continue;
    }

    // 无序列表
    if (t.startsWith('- ') || t.startsWith('* ') || t.startsWith('+ ') || t.startsWith('• ')) {
      flushPara();
      const b = mk('li');
      b.indent = depth;
      b.spans = parseInline(t.substring(2), hlQuery);
      blocks.push(b);
      continue;
    }

    // 有序列表：1. / 12.
    const dot = t.indexOf('. ');
    if (dot > 0 && dot <= 3) {
      let isNum = true;
      for (let k = 0; k < dot; k++) {
        const c = t.charAt(k);
        if (c < '0' || c > '9') {
          isNum = false;
        }
      }
      if (isNum) {
        flushPara();
        const b = mk('oli');
        b.level = parseInt(t.substring(0, dot), 10);
        b.indent = depth;
        b.spans = parseInline(t.substring(dot + 2), hlQuery);
        blocks.push(b);
        continue;
      }
    }

    para.push(t);
  }
  flushPara();
  flushQuote();
  flushTable();
  flushCode(); // 未闭合代码块兜底
  return blocks;
}

/** 本地路径 → file:// URI */
export function fileUri(path: string): string {
  if (path.startsWith('http://') || path.startsWith('https://') || path.startsWith('file://')) {
    return path;
  }
  return 'file://' + (path.startsWith('/') ? path : '/' + path);
}

/** 子串命中数（大小写不敏感） */
export function countMatches(text: string, query: string): number {
  if (query.length === 0) {
    return 0;
  }
  const lower = text.toLowerCase();
  const q = query.toLowerCase();
  let n = 0;
  let from = 0;
  while (from + q.length <= lower.length) {
    const at = lower.indexOf(q, from);
    if (at < 0) {
      break;
    }
    n++;
    from = at + q.length;
  }
  return n;
}
