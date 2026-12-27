/**
 * M142：智能体（子代理/派生树）状态模型——照桌面端 store/subagents + 智能体面板（§8.2 事件）：
 * 会话 WS 事件流里的 subagent.spawn_requested / start / progress / thinking / tool / complete
 * 驱动；进入会话时用 subagent.list 快照补齐（desktop_only 方法，失败静默忽略）。
 */

/** 子代理流式行（progress / thinking / tool / summary） */
export interface SubagentLine {
  kind: string;     // 'progress' | 'thinking' | 'tool' | 'summary'
  text: string;
  isError: boolean;
}

/** 一个子代理（一次派发里的一个工作单元） */
export interface SubagentInfo {
  id: string;
  parentId: string;
  depth: number;
  goal: string;
  status: string;        // 'queued' | 'running' | 'completed' | 'failed' | 'interrupted'
  tool: string;          // 当前/最近工具名
  preview: string;       // 最近一条进度文本
  model: string;
  durationSeconds: number;
  inputTokens: number;
  outputTokens: number;
  toolCount: number;
  summary: string;
  startedAtMs: number;
  updatedAtMs: number;
  lines: Array<SubagentLine>;
  expanded: boolean;
}

const MAX_LINES: number = 40;

export function isSubagentEvent(t: string): boolean {
  return t === 'subagent.spawn_requested' || t === 'subagent.start' || t === 'subagent.progress'
    || t === 'subagent.thinking' || t === 'subagent.tool' || t === 'subagent.complete';
}

export function isTerminalStatus(s: string): boolean {
  return s === 'completed' || s === 'failed' || s === 'interrupted';
}

function strOf(p: Record<string, Object>, key: string): string {
  const v = p[key];
  return typeof v === 'string' ? v as string : '';
}

function numOf(p: Record<string, Object>, key: string): number {
  const v = p[key];
  if (typeof v === 'number') {
    return v as number;
  }
  return 0;
}

/** 状态归一：对齐桌面 asStatus（timeout/error→failed，cancelled→interrupted；complete 事件一律终结） */
export function normalizeStatus(v: string, terminalEvent: boolean): string {
  if (v === 'completed' || v === 'failed' || v === 'interrupted') {
    return v;
  }
  if (v === 'timeout' || v === 'error') {
    return 'failed';
  }
  if (v === 'cancelled' || v === 'canceled') {
    return 'interrupted';
  }
  if (terminalEvent) {
    return 'failed';
  }
  return v === 'queued' ? 'queued' : 'running';
}

function idOf(p: Record<string, Object>): string {
  const sid = strOf(p, 'subagent_id');
  if (sid.length > 0) {
    return sid;
  }
  const parent = strOf(p, 'parent_id');
  const idx = numOf(p, 'task_index');
  const goal = strOf(p, 'goal');
  return (parent.length > 0 ? parent : 'root') + ':' + idx + ':' + goal;
}

function compact(s: string, max: number): string {
  const line = s.replace(/\s+/g, ' ').trim();
  if (line.length <= max) {
    return line;
  }
  return line.substring(0, max - 1) + '…';
}

function appendLine(lines: Array<SubagentLine>, kind: string, text: string, isError: boolean): Array<SubagentLine> {
  const out: Array<SubagentLine> = lines.slice();
  const last = out.length > 0 ? out[out.length - 1] : null;
  if (last !== null && last.kind === kind && last.text === text && last.isError === isError) {
    return out;
  }
  out.push({ kind: kind, text: text, isError: isError } as SubagentLine);
  while (out.length > MAX_LINES) {
    out.shift();
  }
  return out;
}

function cloneInfo(it: SubagentInfo): SubagentInfo {
  return {
    id: it.id, parentId: it.parentId, depth: it.depth, goal: it.goal, status: it.status,
    tool: it.tool, preview: it.preview, model: it.model, durationSeconds: it.durationSeconds,
    inputTokens: it.inputTokens, outputTokens: it.outputTokens, toolCount: it.toolCount,
    summary: it.summary, startedAtMs: it.startedAtMs, updatedAtMs: it.updatedAtMs,
    lines: it.lines.slice(), expanded: it.expanded
  } as SubagentInfo;
}

function newInfo(id: string): SubagentInfo {
  const now = Date.now();
  return {
    id: id, parentId: '', depth: 0, goal: '', status: 'running', tool: '', preview: '', model: '',
    durationSeconds: 0, inputTokens: 0, outputTokens: 0, toolCount: 0, summary: '',
    startedAtMs: now, updatedAtMs: now, lines: [] as Array<SubagentLine>, expanded: false
  } as SubagentInfo;
}

function applyPayload(info: SubagentInfo, p: Record<string, Object>, eventType: string, now: number): SubagentInfo {
  const out = cloneInfo(info);
  const sid = strOf(p, 'subagent_id');
  if (sid.length > 0) {
    out.id = sid;
  }
  const parent = strOf(p, 'parent_id');
  if (parent.length > 0) {
    out.parentId = parent;
  }
  const goal = strOf(p, 'goal');
  if (goal.length > 0) {
    out.goal = goal;
  }
  const model = strOf(p, 'model');
  if (model.length > 0) {
    out.model = model;
  }
  const statusRaw = strOf(p, 'status');
  if (eventType === 'subagent.spawn_requested') {
    // 派发请求：带 status 用 status，否则排队
    out.status = statusRaw.length > 0 ? normalizeStatus(statusRaw, false) : 'queued';
  } else if (eventType === 'subagent.complete') {
    out.status = normalizeStatus(statusRaw, true);
  } else if (statusRaw.length > 0) {
    out.status = normalizeStatus(statusRaw, false);
  } else if (eventType === 'subagent.start') {
    // 真机实测：subagent.start 事件不带 status，必须显式置 running（否则一直显示「排队中」）
    out.status = 'running';
  }
  const dur = numOf(p, 'duration_seconds');
  if (dur > 0) {
    out.durationSeconds = dur;
  }
  const inTok = numOf(p, 'input_tokens');
  if (inTok > 0) {
    out.inputTokens = inTok;
  }
  const outTok = numOf(p, 'output_tokens');
  if (outTok > 0) {
    out.outputTokens = outTok;
  }
  const tc = numOf(p, 'tool_count');
  if (tc > 0) {
    out.toolCount = tc;
  }
  const tool = strOf(p, 'tool_name');
  const toolPreview = strOf(p, 'tool_preview');
  const text = strOf(p, 'text');
  const summary = strOf(p, 'summary');
  const isErr = p['error'] !== undefined && p['error'] !== null && p['error'] !== '';
  if (tool.length > 0) {
    out.tool = tool;
    const tline = toolPreview.length > 0 ? tool + ' · ' + compact(toolPreview, 80) : tool;
    out.lines = appendLine(out.lines, 'tool', tline, isErr);
    out.preview = tline;
  }
  if (eventType === 'subagent.progress' && text.length > 0) {
    const line = compact(text, 120);
    out.lines = appendLine(out.lines, 'progress', line, isErr);
    out.preview = line;
  }
  if (eventType === 'subagent.thinking' && text.length > 0) {
    out.lines = appendLine(out.lines, 'thinking', compact(text, 120), false);
  }
  if (summary.length > 0) {
    out.summary = summary;
  }
  if (isTerminalStatus(out.status)) {
    const fin = summary.length > 0 ? summary : (strOf(p, 'error').length > 0 ? strOf(p, 'error') : text);
    if (fin.length > 0) {
      out.summary = compact(fin, 300);
      out.lines = appendLine(out.lines, 'summary', compact(fin, 300), out.status === 'failed');
    }
    out.tool = '';
  }
  out.updatedAtMs = now;
  return out;
}

/** 事件 → 新列表（返回新数组/新对象，触发 @State 刷新） */
export function applySubagentEvent(list: Array<SubagentInfo>, eventType: string, p: Record<string, Object>):
  Array<SubagentInfo> {
  const now = Date.now();
  const id = idOf(p);
  const out: Array<SubagentInfo> = [];
  let hit = false;
  for (const it of list) {
    if (it.id === id) {
      out.push(applyPayload(it, p, eventType, now));
      hit = true;
    } else {
      out.push(cloneInfo(it));
    }
  }
  if (!hit) {
    const fresh = applyPayload(newInfo(id), p, eventType, now);
    // 运行中事件若没带 goal，给个占位
    if (fresh.goal.length === 0) {
      fresh.goal = '子代理';
    }
    out.push(fresh);
  }
  return out;
}

/** subagent.list 快照合并：活着的子代理补进来（已存在的按现状保留流式行） */
export function reconcileSnapshot(list: Array<SubagentInfo>, children: Array<Record<string, Object>>):
  Array<SubagentInfo> {
  const now = Date.now();
  let out: Array<SubagentInfo> = list.slice();
  for (const c of children) {
    const id = idOf(c);
    if (id.length === 0) {
      continue;
    }
    let idx = -1;
    for (let i = 0; i < out.length; i++) {
      if (out[i].id === id) {
        idx = i;
        break;
      }
    }
    let info: SubagentInfo;
    if (idx >= 0) {
      info = cloneInfo(out[idx]);
    } else {
      info = newInfo(id);
      const started = numOf(c, 'started_at');
      if (started > 0) {
        info.startedAtMs = started * 1000;
      }
      const lastTool = strOf(c, 'last_tool');
      if (lastTool.length > 0) {
        info.lines = appendLine(info.lines, 'tool', lastTool, false);
      }
    }
    const goal = strOf(c, 'goal');
    if (goal.length > 0) {
      info.goal = goal;
    }
    const parent = strOf(c, 'parent_id');
    if (parent.length > 0) {
      info.parentId = parent;
    }
    const model = strOf(c, 'model');
    if (model.length > 0) {
      info.model = model;
    }
    const st = strOf(c, 'status');
    if (st.length > 0) {
      info.status = normalizeStatus(st, false);
    }
    const dur = numOf(c, 'duration_seconds');
    if (dur > 0) {
      info.durationSeconds = dur;
    }
    const lastTool = strOf(c, 'last_tool');
    if (lastTool.length > 0) {
      info.tool = lastTool;
    }
    info.updatedAtMs = now;
    if (idx >= 0) {
      out[idx] = info;
    } else {
      out = out.concat([info]);
    }
  }
  return out;
}

/** 新一轮开始：清掉上一轮已完成的行，保留仍在跑/排队的（桌面 pruneFinishedSessionSubagents 同口径） */
export function pruneFinished(list: Array<SubagentInfo>): Array<SubagentInfo> {
  const out: Array<SubagentInfo> = [];
  for (const it of list) {
    if (!isTerminalStatus(it.status)) {
      out.push(it);
    }
  }
  return out;
}

/** 拍平为显示顺序：按 startedAt 排，子行紧跟父行（深度缩进） */
export function flattenTree(list: Array<SubagentInfo>): Array<SubagentInfo> {
  // 计算深度
  const depthMap: Map<string, number> = new Map();
  for (const it of list) {
    let d = 0;
    let cur = it;
    let guard = 0;
    while (cur.parentId.length > 0 && guard < 8) {
      d++;
      guard++;
      let found: SubagentInfo | null = null;
      for (const x of list) {
        if (x.id === cur.parentId) {
          found = x;
          break;
        }
      }
      if (found === null) {
        break;
      }
      cur = found;
    }
    depthMap.set(it.id, d);
  }
  const sorted: Array<SubagentInfo> = list.slice().sort((a: SubagentInfo, b: SubagentInfo) => {
    if (a.parentId === b.parentId) {
      return a.startedAtMs - b.startedAtMs;
    }
    return a.startedAtMs - b.startedAtMs;
  });
  const out: Array<SubagentInfo> = [];
  // 简单 DFS：先根（parent 不在列表里的）再子
  const roots: Array<SubagentInfo> = [];
  for (const it of sorted) {
    let hasParent = false;
    for (const x of sorted) {
      if (x.id === it.parentId) {
        hasParent = true;
        break;
      }
    }
    if (!hasParent) {
      roots.push(it);
    }
  }
  const walk = (node: SubagentInfo): void => {
    const dn = depthMap.get(node.id);
    node.depth = dn !== undefined ? dn : 0;
    out.push(node);
    for (const x of sorted) {
      if (x.parentId === node.id) {
        walk(x);
      }
    }
  };
  for (const r of roots) {
    walk(r);
  }
  // 环路兜底：没被 walk 到的也补上
  if (out.length < sorted.length) {
    for (const it of sorted) {
      let seen = false;
      for (const o of out) {
        if (o.id === it.id) {
          seen = true;
          break;
        }
      }
      if (!seen) {
        out.push(it);
      }
    }
  }
  return out;
}

export function activeSubagentCount(list: Array<SubagentInfo>): number {
  let n = 0;
  for (const it of list) {
    if (it.status === 'running' || it.status === 'queued') {
      n++;
    }
  }
  return n;
}

/** 展开/收起某一行（返回新数组） */
export function toggleExpanded(list: Array<SubagentInfo>, id: string): Array<SubagentInfo> {
  const out: Array<SubagentInfo> = [];
  for (const it of list) {
    const c = cloneInfo(it);
    if (c.id === id) {
      c.expanded = !c.expanded;
    }
    out.push(c);
  }
  return out;
}
