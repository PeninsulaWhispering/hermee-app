/**
 * 数据模型（M2：REST 会话列表 + 会话历史）
 * 字段对齐 NAS 网关 REST 契约（协议.md §1/§6）。
 */

export interface StatusInfo {
  version: string;
  authRequired: boolean;
  gatewayRunning: boolean;   // M7批C 第 5 项：/api/status 的 gateway_running（缺省=视为在线）
  ok: boolean;
  httpCode: number;          // /api/status 的 HTTP 状态码（0=网络层失败没拿到响应）
}

export interface MeInfo {
  ok: boolean;
  username: string;
}

export interface SessionInfo {
  sessionId: string;
  title: string;
  preview: string;
  running: boolean;
  lastActiveAt: string;
  messageCount: number;
  pinned: boolean;
}

export interface MessageRow {
  role: string;
  text: string;
  rowKind: string;
  timestamp: string;
  /** M16.1：数值时间戳（epoch 秒；服务端可能返回 number 或 string），判序用 */
  tsNum?: number;
  /** M19：服务端消息 id（rewind / branch 的 target_message_id / through_message_id） */
  id?: number;
}

export interface LoginResult {
  ok: boolean;
  code: number;      // HTTP 状态码（0 = 网络异常）
  message: string;   // 供 UI 展示的错误文案
}

export class ApiError extends Error {
  readonly code: number;
  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}
