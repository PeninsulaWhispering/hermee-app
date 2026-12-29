import { GatewayEvent } from '../net/WsClient';

/** 对话页渲染行 */
export interface ChatRow {
  kind: string;        // 'user' | 'assistant' | 'tool' | 'reasoning' | 'error' | 'notice'
  text: string;
  running: boolean;    // 工具/生成是否进行中
  collapsed: boolean;
  tag: string;         // tool_id 等配对键
  meta?: string;       // M7批C：assistant 尾部小字「N tokens · Xs」
  ts?: number;         // M7批C：行时间戳（导出用）
  msgId?: number;      // M19：服务端消息 id（rewind / branch 用）
}

/** 审批卡数据（§8.1 canonical） */
export interface ApprovalItem {
  promptId: string;
  executionGeneration: number;
  command: string;
  description: string;
  choices: Array<string>;
  legacyRequestId: string; // 旧线 server→client 请求 id（兼容兜底），canonical 为空
}

/** 提问卡数据（§8.1 canonical） */
export interface ClarifyQ {
  qid: string;
  question: string;
  choices: Array<string>;
  multiSelect: boolean;
}

export interface ClarifyItem {
  promptId: string;
  executionGeneration: number;
  qid: string;
  question: string;
  choices: Array<string>;
  multiSelect: boolean;
  questions: Array<ClarifyQ>;
  legacyRequestId: string;
}

/** 会话快照 rows → 渲染行 */
export function rowsFromResume(snapRows: Array<Record<string, Object>>): Array<ChatRow> {
  const out: Array<ChatRow> = [];
  for (const item of snapRows) {
    const role = typeof item['role'] === 'string' ? item['role'] as string : '';
    const text = firstText(item);
    const rowKind = typeof item['row_kind'] === 'string' ? item['row_kind'] as string : '';
    const msgId = typeof item['id'] === 'number' ? item['id'] as number : 0;
    if (text.length === 0 && rowKind.length === 0) {
      continue;
    }
    // M91：不展示上下文压缩摘要（CONTEXT COMPACTION 注入消息）
    if (isCompactionRow(text, rowKind)) {
      continue;
    }
    if (rowKind === 'tool' || rowKind === 'tool_result') {
      out.push({ kind: 'tool', text: '工具结果 · ' + short(text, 80), running: false, collapsed: true, tag: '', msgId: msgId } as ChatRow);
    } else if (role === 'tool' || isToolOutput(text)) {
      // role=tool / 纯 JSON 工具输出：折叠成一行灰色工具结果，不铺满屏
      out.push({ kind: 'tool', text: '工具结果 · ' + short(text, 80), running: false, collapsed: true, tag: '', msgId: msgId } as ChatRow);
    } else if (role === 'user') {
      let shown = cleanUserText(text);
      if (shown.length === 0 && text.trim().length > 0) {
        shown = '[图片]';
      }
      out.push({ kind: 'user', text: shown, running: false, collapsed: false, tag: '', msgId: msgId } as ChatRow);
    } else {
      out.push({ kind: 'assistant', text: text, running: false, collapsed: false, tag: '', msgId: msgId } as ChatRow);
    }
  }
  return out;
}

/**
 * 清理网关注入到用户消息里的附属内容，只留用户自己写/发的文字：
 * - 图片占位 [Image attached at: /path] / [Image attached: url]（图片本身以附件形式挂在轮次上）
 * - [screenshot] 等占位行
 * - 插件注入的上下文快照尾段（如「fnOS 面板目录（本轮快照……」，附在用户正文之后的一整段）
 */
function cleanUserText(text: string): string {
  let t = text;
  let guard = 0;
  while (guard < 24) {
    guard++;
    const i1 = t.indexOf('[Image attached at:');
    const i2 = t.indexOf('[Image attached:');
    let i = -1;
    if (i1 >= 0 && i2 >= 0) {
      i = i1 < i2 ? i1 : i2;
    } else if (i1 >= 0) {
      i = i1;
    } else {
      i = i2;
    }
    if (i < 0) {
      break;
    }
    const close = t.indexOf(']', i);
    if (close < 0) {
      t = t.substring(0, i);
      break;
    }
    t = t.substring(0, i) + t.substring(close + 1);
  }
  const lines = t.split('\n');
  const kept: Array<string> = [];
  for (const ln of lines) {
    const s = ln.trim();
    if (s === '[screenshot]' || s === '[image]' || s === '[file]') {
      continue;
    }
    kept.push(ln);
  }
  t = kept.join('\n');
  const mk = t.indexOf('fnOS 面板目录（本轮快照');
  if (mk > 0) {
    t = t.substring(0, mk);
  }
  return t.trim();
}

/** M91：上下文压缩摘要行（服务端注入的 CONTEXT COMPACTION 参考消息 / compaction 行） */
function isCompactionRow(text: string, rowKind: string): boolean {
  const k = rowKind.toLowerCase();
  if (k === 'compaction' || k === 'compaction_summary' || k === 'summary') {
    return true;
  }
  const t = text.trim();
  if (t.startsWith('[CONTEXT COMPACTION')) {
    return true;
  }
  if (t.indexOf('CONTEXT COMPACTION — REFERENCE ONLY') >= 0 || t.indexOf('CONTEXT COMPACTION - REFERENCE ONLY') >= 0) {
    return true;
  }
  return false;
}

/** 纯 JSON 工具输出判定：整体是 {…} 或 [……] 且含常见工具输出键 */
function isToolOutput(text: string): boolean {
  const t = text.trim();
  if (t.length < 2) {
    return false;
  }
  const wrapped = (t.startsWith('{') && t.endsWith('}')) || (t.startsWith('[') && t.endsWith(']'));
  if (!wrapped) {
    return false;
  }
  return t.indexOf('"tool_call_id"') >= 0 || t.indexOf('"tool_use_id"') >= 0
    || t.indexOf('"content"') >= 0 || t.indexOf('"result"') >= 0 || t.indexOf('"output"') >= 0;
}

function firstText(item: Record<string, Object>): string {
  const t = item['text'];
  if (typeof t === 'string' && (t as string).length > 0) {
    return t as string;
  }
  const c = item['content'];
  if (typeof c === 'string') {
    return c as string;
  }
  return '';
}

/** 归并过程中的可变状态 */
export interface ReduceState {
  running: boolean;
  generation: number;
  title: string;
  lastSequence: number;
  errorText: string;
  turnStartMs: number;   // M7批C：本轮开始时刻（耗时小字用；页面维护回传）
  steps: number;         // M111：本轮工具步数（meta 小字用；页面维护回传）
}

/** 把事件归并进行列表（§8.2 字段）；approval/clarify 相关事件由页面直接处理，不经过本函数 */
export function applyEvent(rows: Array<ChatRow>, ev: GatewayEvent, st: ReduceState): Array<ChatRow> {
  const t = ev.type;
  const p = ev.payload;
  if (t === 'message.start') {
    closeReasoning(rows);
    st.turnStartMs = Date.now();
    st.steps = 0;
    rows.push({ kind: 'assistant', text: '', running: true, collapsed: false, tag: '', ts: st.turnStartMs } as ChatRow);
    st.running = true;
  } else if (t === 'message.delta') {
    const delta = p['text'];
    if (typeof delta === 'string') {
      appendToLastAssistant(rows, delta as string);
    } else if (delta === null) {
      // M129：text=null 是「段边界」——工具调用前把回复框收口（桌面同款 message.delta(null)），
      // 不收口的话之后的正文/思考会并进同一气泡
      closeReasoning(rows);
      finishLastAssistant(rows);
    }
    st.running = true;
  } else if (t === 'message.interim') {
    // M129：interim＝把当前流式气泡封口（工具调用旁的说明文字 / 校验前草稿）。
    // already_streamed=true 时正文已经由 delta 流过 → 只封口、不再加文本；
    // 原来无条件 push 新行，导致同一段文字在回复下方又出现一遍（且把「思考」多切一段）
    const already = p['already_streamed'] === true;
    const itext = typeof p['text'] === 'string' ? p['text'] as string : '';
    closeReasoning(rows);
    const idx = lastAssistantIdx(rows);
    const hasRunning = idx >= 0 && rows[idx].running;
    if (!already && itext.length > 0) {
      if (hasRunning) {
        appendRemainderToLastAssistant(rows, itext);
      } else if (!sameTurnHasText(rows, itext)) {
        rows.push({ kind: 'assistant', text: itext, running: true, collapsed: false, tag: '' } as ChatRow);
      }
    }
    finishLastAssistant(rows);
  } else if (t === 'message.complete') {
    closeReasoning(rows);
    const text = p['text'];
    if (typeof text === 'string' && (text as string).length > 0) {
      // M114：complete.text 是整条回复全文，而 deltas 已把全文流式写入——只补未流出的余量，不再整段重追加（曾出现回复「好好」）
      appendRemainderToLastAssistant(rows, text as string);
    }
    finishLastAssistant(rows);
    setLastAssistantMeta(rows, usageMeta(p, st));
    st.running = false;
  } else if (t === 'reasoning.delta' || t === 'reasoning.available'
    || t === 'thinking.delta' || t === 'thinking.available') {
    const delta = p['text'];
    if (typeof delta === 'string') {
      // 合并进最后一个未收口的 reasoning 行（跨工具调用同段思考仍归一块）
      let target: ChatRow | null = null;
      for (let i = rows.length - 1; i >= 0; i--) {
        if (rows[i].kind === 'reasoning') {
          if (rows[i].running) {
            target = rows[i];
          }
          break;
        }
      }
      if (target !== null) {
        target.text = target.text + (delta as string);
      } else {
        rows.push({ kind: 'reasoning', text: delta as string, running: true, collapsed: true, tag: '' } as ChatRow);
      }
    }
  } else if (t === 'tool.start') {
    const toolId = strOf(p, 'tool_id');
    const name = strOf(p, 'name');
    let line = (name.length > 0 ? name : '工具') + ' · 运行中';
    const detail = strOf(p, 'args_text');
    if (detail.length === 0) {
      const pv = strOf(p, 'preview');
      if (pv.length > 0) {
        line += ' · ' + short(pv, 60);
      }
    } else {
      line += ' · ' + short(detail, 60);
    }
    rows.push({ kind: 'tool', text: line, running: true, collapsed: true, tag: toolId } as ChatRow);
    st.steps = (st.steps !== undefined ? st.steps : 0) + 1;
  } else if (t === 'tool.progress') {
    const toolId = strOf(p, 'tool_id');
    const name = strOf(p, 'name');
    const msg = strOf(p, 'message');
    const pct = p['percent'];
    let line = (name.length > 0 ? name : '工具') + ' · 进度';
    if (typeof pct === 'number') {
      line += ' ' + (pct as number).toFixed(0) + '%';
    }
    if (msg.length > 0) {
      line += ' · ' + short(msg, 50);
    }
    updateToolRow(rows, toolId, line, true);
  } else if (t === 'tool.complete') {
    const toolId = strOf(p, 'tool_id');
    const name = strOf(p, 'name');
    let detail = strOf(p, 'summary');
    if (detail.length === 0) {
      detail = strOf(p, 'result_text');
    }
    let line = (name.length > 0 ? name : '工具') + ' · 完成';
    if (detail.length > 0) {
      line += ' · ' + short(detail, 100);
    }
    const dur = p['duration_s'];
    if (typeof dur === 'number') {
      line += ' (' + (dur as number).toFixed(1) + 's)';
    }
    updateToolRow(rows, toolId, line, false);
  } else if (t === 'session.title') {
    const title = strOf(p, 'title');
    if (title.length > 0) {
      st.title = title;
    }
  } else if (t === 'status.update') {
    const kind = strOf(p, 'kind');
    if (kind === 'running' || kind === 'busy') {
      st.running = true;
    } else if (kind === 'idle' || kind === 'waiting' || kind === 'terminal') {
      st.running = false;
    }
  } else if (t === 'notice') {
    const msg = strOf(p, 'message');
    if (msg.length > 0) {
      rows.push({ kind: 'notice', text: msg, running: false, collapsed: false, tag: '' } as ChatRow);
    }
  } else if (t === 'error') {
    const msg = strOf(p, 'message');
    st.errorText = msg.length > 0 ? msg : '发生未知错误';
    rows.push({ kind: 'error', text: st.errorText, running: false, collapsed: false, tag: '' } as ChatRow);
  }
  if (ev.seq > 0) {
    st.lastSequence = ev.seq;
  }
  return rows;
}

function strOf(p: Record<string, Object>, key: string): string {
  const v = p[key];
  return typeof v === 'string' ? v as string : '';
}

function updateToolRow(rows: Array<ChatRow>, toolId: string, line: string, running: boolean): void {
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].kind === 'tool' && (toolId.length === 0 || rows[i].tag === toolId)) {
      rows[i].text = line;
      rows[i].running = running;
      return;
    }
  }
  rows.push({ kind: 'tool', text: line, running: running, collapsed: true, tag: toolId } as ChatRow);
}

function closeReasoning(rows: Array<ChatRow>): void {
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].kind === 'reasoning' && rows[i].running) {
      rows[i].running = false;
    }
  }
}

/** M129：同一轮（最后一个 user 行之后）是否已有相同的助手文本——防 interim 重复投递造成重复气泡 */
function sameTurnHasText(rows: Array<ChatRow>, text: string): boolean {
  const want = text.trim();
  if (want.length === 0) {
    return false;
  }
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].kind === 'user') {
      return false;
    }
    if (rows[i].kind === 'assistant') {
      const cur = rows[i].text.trim();
      if (cur.length > 0 && (cur === want || cur.indexOf(want) >= 0)) {
        return true;
      }
    }
  }
  return false;
}

function lastAssistantIdx(rows: Array<ChatRow>): number {
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].kind === 'assistant') {
      return i;
    }
  }
  return -1;
}

function appendToLastAssistant(rows: Array<ChatRow>, delta: string): void {
  const i = lastAssistantIdx(rows);
  // M119：只往「进行中」的助手行追加——中途接管运行中的轮次时历史行全是 running=false，
  // 若无条件追加会把新正文写进上一条已完成的回复里
  if (i >= 0 && rows[i].running) {
    rows[i].text += delta;
    return;
  }
  rows.push({ kind: 'assistant', text: delta, running: true, collapsed: false, tag: '' } as ChatRow);
}

/** M114：complete 全文与已流式文本对齐——只追加尚未显示的部分，已全部显示则不追加 */
function appendRemainderToLastAssistant(rows: Array<ChatRow>, full: string): void {
  const i = lastAssistantIdx(rows);
  if (i < 0 || !rows[i].running) {
    // M119：没有进行中的助手行（中途接管/重复 complete）——已含全文则忽略，否则新起一行
    if (i >= 0 && rows[i].text.indexOf(full) >= 0) {
      return;
    }
    rows.push({ kind: 'assistant', text: full, running: true, collapsed: false, tag: '' } as ChatRow);
    return;
  }
  const cur = rows[i].text;
  if (cur.length === 0) {
    rows[i].text = full;
    return;
  }
  if (full.startsWith(cur)) {
    const rest = full.substring(cur.length);
    if (rest.length > 0) {
      rows[i].text = cur + rest;
    }
    return;
  }
  if (cur.indexOf(full) >= 0) {
    return;
  }
  // 流式文本与 final 不一致（截断/改写）——以 final 的未覆盖尾部为准，避免重复
  rows[i].text = cur + full;
}

function finishLastAssistant(rows: Array<ChatRow>): void {
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].kind === 'assistant') {
      rows[i].running = false;
      return;
    }
  }
}

/** M7批C 第 4 项：turn 完成小字——usage.output+reasoning tokens · 耗时；无 usage 只显示耗时 */
function usageMeta(p: Record<string, Object>, st: ReduceState): string {
  let tokens = 0;
  const u = p['usage'] as Record<string, Object> | undefined;
  if (u !== undefined && u !== null) {
    const out = u['output'];
    const comp = u['completion'];
    const reason = u['reasoning'];
    if (typeof out === 'number') {
      tokens = out as number;
    } else if (typeof comp === 'number') {
      tokens = comp as number;
    }
    if (typeof reason === 'number') {
      tokens += reason as number;
    }
  }
  const secs = st.turnStartMs > 0 ? Math.max(0, Math.round((Date.now() - st.turnStartMs) / 1000)) : 0;
  // M111：dsh-go 格式 时长 · 步数 · tokens（步数=本轮工具调用数）
  const parts: Array<string> = [];
  if (secs > 0) {
    parts.push(secs + 's');
  }
  const steps = st.steps !== undefined ? st.steps : 0;
  if (steps > 0) {
    parts.push(steps + ' 步');
  }
  if (tokens > 0) {
    parts.push(tokens + ' tokens');
  }
  return parts.join(' · ');
}

function setLastAssistantMeta(rows: Array<ChatRow>, meta: string): void {
  if (meta.length === 0) {
    return;
  }
  for (let i = rows.length - 1; i >= 0; i--) {
    if (rows[i].kind === 'assistant') {
      rows[i].meta = meta;
      return;
    }
  }
}

function short(s: string, max: number): string {
  return s.length <= max ? s : s.substring(0, max) + '…';
}
