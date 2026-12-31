import preferences from '@ohos.data.preferences';
import common from '@ohos.app.ability.common';
import { getSecret, putSecret, delSecret } from './SecureStore';

const PREF_NAME = 'hermes_conn';
const ALIAS_PASSWORD = 'hermes.password';
const ALIAS_COOKIE = 'hermes.cookie';
const ALIAS_CONN_PREFIX = 'hermes.conn.';

let prefInstance: preferences.Preferences | null = null;

/** 收藏连接对应的凭据别名（密码存资产存储，不落 preferences） */
function connAlias(server: string, username: string): string {
  return ALIAS_CONN_PREFIX + server + '|' + username;
}

/**
 * 一次性迁移：旧版本明文存在 preferences 的 password / cookie 迁入资产存储后删除明文字段。
 * 每台设备只跑一次（迁移后字段已不存在）。
 */
async function migrateLegacySecrets(p: preferences.Preferences): Promise<void> {
  try {
    let changed = false;
    if (await p.has('password')) {
      const pw = await p.get('password', '') as string;
      if (pw.length > 0) {
        await putSecret(ALIAS_PASSWORD, pw);
      }
      await p.delete('password');
      changed = true;
    }
    if (await p.has('cookie')) {
      const ck = await p.get('cookie', '') as string;
      if (ck.length > 0) {
        await putSecret(ALIAS_COOKIE, ck);
      }
      await p.delete('cookie');
      changed = true;
    }
    if (changed) {
      await p.flush();
    }
  } catch (e) {
    // 迁移失败不阻塞启动
  }
}

async function pref(context: common.Context): Promise<preferences.Preferences> {
  if (prefInstance === null) {
    prefInstance = await preferences.getPreferences(context, PREF_NAME);
    await migrateLegacySecrets(prefInstance);
  }
  return prefInstance;
}

async function put(context: common.Context, key: string, value: preferences.ValueType): Promise<void> {
  const p = await pref(context);
  await p.put(key, value);
  await p.flush();
}

/** M202 已停用（接入华为隐私托管，同意状态由系统管理）：保留读写函数兼容旧数据，应用内不再用其拦截启动 */
export async function getPrivacyAgreed(context: common.Context): Promise<boolean> {
  const p = await pref(context);
  return await p.get('legal.agreed.v1', false) as boolean;
}

export async function setPrivacyAgreed(context: common.Context, v: boolean): Promise<void> {
  await put(context, 'legal.agreed.v1', v);
}

export async function getServer(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('server', '') as string;
}

export async function setServer(context: common.Context, v: string): Promise<void> {
  await put(context, 'server', v);
}

/** 新会话默认思考深度（''=跟随模型默认档；canonical reasoning 不含 none） */
export async function getDefaultEffort(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('model.default_effort', '') as string;
}

export async function setDefaultEffort(context: common.Context, v: string): Promise<void> {
  await put(context, 'model.default_effort', v);
}

/** 会话 Cookie（等同登录凭据）→ 系统资产存储加密保存 */
export async function getCookie(context: common.Context): Promise<string> {
  return await getSecret(ALIAS_COOKIE);
}

export async function setCookie(context: common.Context, v: string): Promise<void> {
  if (v.length === 0) {
    await delSecret(ALIAS_COOKIE);
    return;
  }
  await putSecret(ALIAS_COOKIE, v);
}

export async function getUsername(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('username', '') as string;
}

export async function setUsername(context: common.Context, v: string): Promise<void> {
  await put(context, 'username', v);
}

/** 登录密码 → 系统资产存储加密保存（不落 preferences） */
export async function getPassword(context: common.Context): Promise<string> {
  return await getSecret(ALIAS_PASSWORD);
}

export async function setPassword(context: common.Context, v: string): Promise<void> {
  if (v.length === 0) {
    await delSecret(ALIAS_PASSWORD);
    return;
  }
  await putSecret(ALIAS_PASSWORD, v);
}

interface SavedConnRec {
  server: string;
  username: string;
  password: string;
  /** M199：收藏别名（之前读写都丢了 name 字段 → 重启后别名恢复成原地址） */
  name: string;
}

async function readSavedRaw(p: preferences.Preferences): Promise<Array<SavedConnRec>> {
  const raw = await p.get('connect.saved', '[]') as string;
  const out: Array<SavedConnRec> = [];
  try {
    const arr = JSON.parse(raw) as Array<Record<string, Object>>;
    if (arr !== null && arr !== undefined) {
      for (const o of arr) {
        const srv = typeof o['server'] === 'string' ? o['server'] as string : '';
        const usr = typeof o['username'] === 'string' ? o['username'] as string : '';
        const pwd = typeof o['password'] === 'string' ? o['password'] as string : '';
        const nm = typeof o['name'] === 'string' ? o['name'] as string : '';
        if (srv.length > 0 && usr.length > 0) {
          const r: SavedConnRec = { server: srv, username: usr, password: pwd, name: nm };
          out.push(r);
        }
      }
    }
  } catch (e) {
    // 损坏的 JSON 当作空列表
  }
  return out;
}

// M170：连接页收藏的服务器信息（JSON 数组字符串）——密码部分存资产存储，preferences 只留 server/username
export async function getSavedConnections(context: common.Context): Promise<string> {
  const p = await pref(context);
  const list = await readSavedRaw(p);
  let dirty = false;
  const stripped: Array<SavedConnRec> = [];
  const filled: Array<SavedConnRec> = [];
  for (const c of list) {
    const alias = connAlias(c.server, c.username);
    let pwd = c.password;
    if (pwd.length > 0) {
      // 旧版本明文收藏密码：迁入资产存储
      await putSecret(alias, pwd);
      dirty = true;
    } else {
      pwd = await getSecret(alias);
    }
    const s: SavedConnRec = { server: c.server, username: c.username, password: '', name: c.name };
    const f: SavedConnRec = { server: c.server, username: c.username, password: pwd, name: c.name };
    stripped.push(s);
    filled.push(f);
  }
  if (dirty) {
    try {
      await p.put('connect.saved', JSON.stringify(stripped));
      await p.flush();
    } catch (e) {
      // 忽略
    }
  }
  return JSON.stringify(filled);
}

export async function setSavedConnections(context: common.Context, v: string): Promise<void> {
  const p = await pref(context);
  const prev = await readSavedRaw(p);
  let next: Array<SavedConnRec> = [];
  try {
    const arr = JSON.parse(v) as Array<Record<string, Object>>;
    if (arr !== null && arr !== undefined) {
      for (const o of arr) {
        const srv = typeof o['server'] === 'string' ? o['server'] as string : '';
        const usr = typeof o['username'] === 'string' ? o['username'] as string : '';
        const pwd = typeof o['password'] === 'string' ? o['password'] as string : '';
        const nm = typeof o['name'] === 'string' ? o['name'] as string : '';
        if (srv.length > 0 && usr.length > 0) {
          const r: SavedConnRec = { server: srv, username: usr, password: pwd, name: nm };
          next.push(r);
        }
      }
    }
  } catch (e) {
    next = [];
  }
  const keep: Array<string> = [];
  const stripped: Array<SavedConnRec> = [];
  for (const c of next) {
    const alias = connAlias(c.server, c.username);
    keep.push(alias);
    if (c.password.length > 0) {
      await putSecret(alias, c.password);
    }
    const s: SavedConnRec = { server: c.server, username: c.username, password: '', name: c.name };
    stripped.push(s);
  }
  for (const o of prev) {
    const alias = connAlias(o.server, o.username);
    if (!keep.includes(alias)) {
      await delSecret(alias);
    }
  }
  await put(context, 'connect.saved', JSON.stringify(stripped));
}

export async function clearSession(context: common.Context): Promise<void> {
  // 只清会话 cookie，保留用户名/密码（用户要求：退出后免重输，cookie 失效时一键重连）
  await setCookie(context, '');
}

// ── 主题（M15 §1.12：accent 强调色 + 壁纸取色占位）──

export async function getAccent(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('theme.accent', '#5B8DEF') as string;
}

export async function setAccent(context: common.Context, v: string): Promise<void> {
  await put(context, 'theme.accent', v);
}

/** 壁纸取色开关（M15 占位：默认关；TODO 鸿蒙 wallpaper 色提取 API 接入） */
export async function getWallpaperColors(context: common.Context): Promise<boolean> {
  const p = await pref(context);
  return await p.get('theme.wallpaperColors', false) as boolean;
}

export async function setWallpaperColors(context: common.Context, v: boolean): Promise<void> {
  await put(context, 'theme.wallpaperColors', v);
}

/** M148：窗口透明（JSON 字符串，见 common/Translucency.ets） */
export async function getTranslucency(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('fx.translucency', '') as string;
}

export async function setTranslucency(context: common.Context, v: string): Promise<void> {
  await put(context, 'fx.translucency', v);
}

/** M148：侧边栏视图（cards 默认 / slim 紧凑 / rows 超紧凑）——对话列表密度 */
export async function getSidebarView(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('sidebar.view', 'cards') as string;
}

export async function setSidebarView(context: common.Context, v: string): Promise<void> {
  await put(context, 'sidebar.view', v);
}
// ── 未读标记（M194：一律存「已读到的最大行 id」，键改名 seen.watermarks，
//    旧键 seen.counts 存的是 message_count（小整数），与行 id 没法区分，直接弃用）──
const SEEN_KEY: string = 'seen.watermarks';

export async function getSeenCounts(context: common.Context): Promise<Record<string, number>> {
  const p = await pref(context);
  const raw = await p.get(SEEN_KEY, '{}') as string;
  try {
    const o = JSON.parse(raw) as Object;
    return o as Record<string, number>;
  } catch (e) {
    return {} as Record<string, number>;
  }
}

export async function setSeenCount(context: common.Context, sessionId: string, count: number): Promise<void> {
  const p = await pref(context);
  const raw = await p.get(SEEN_KEY, '{}') as string;
  let map: Record<string, number> = {} as Record<string, number>;
  try {
    map = JSON.parse(raw) as Record<string, number>;
  } catch (e) {
    map = {} as Record<string, number>;
  }
  map[sessionId] = count;
  await put(context, SEEN_KEY, JSON.stringify(map) as preferences.ValueType);
}

// ── 批D：外观（system/light/dark）、字号（small/standard/large）、通知开关 ──

export async function getAppearance(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('appearance', 'system') as string;
}

export async function setAppearance(context: common.Context, v: string): Promise<void> {
  await put(context, 'appearance', v);
}

export async function getFontScale(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('font.scale', 'standard') as string;
}

export async function setFontScale(context: common.Context, v: string): Promise<void> {
  await put(context, 'font.scale', v);
}

export async function getNotifyEnabled(context: common.Context): Promise<boolean> {
  const p = await pref(context);
  return await p.get('notify.enabled', true) as boolean;
}

export async function setNotifyEnabled(context: common.Context, v: boolean): Promise<void> {
  await put(context, 'notify.enabled', v);
}

/** M155：分场景通知开关（approval / clarify / complete），默认开 */
export async function getNotifyKindEnabled(context: common.Context, kind: string): Promise<boolean> {
  const p = await pref(context);
  return await p.get('notify.kind.' + kind, true) as boolean;
}

export async function setNotifyKindEnabled(context: common.Context, kind: string, v: boolean): Promise<void> {
  await put(context, 'notify.kind.' + kind, v);
}

/** M19：本地归档记录（JSON：[{id,title,at}]）——服务端 session.list 不返回已归档，故本地留一份用于「已归档」恢复 */
export async function getArchivedList(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('archive.list', '[]') as string;
}

export async function setArchivedList(context: common.Context, json: string): Promise<void> {
  await put(context, 'archive.list', json);
}

/** 自建对话文件夹（本地 JSON：[{ id, name, sids: Array<string> }]） */
export async function getFolders(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('folders.v1', '[]') as string;
}

export async function setFolders(context: common.Context, json: string): Promise<void> {
  await put(context, 'folders.v1', json);
}

/** M226：来过足迹（本地累计 JSON：{ 'v:YYYY-MM-DD'|'s:<sessionId>': 'YYYY-MM-DD' }）——不随归档/删除会话缩水 */
export async function getFootprint(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('footprint.v1', '{}') as string;
}

export async function setFootprint(context: common.Context, json: string): Promise<void> {
  await put(context, 'footprint.v1', json);
}

/** M113：助手回复尾部 meta（时长·步数·tokens）本地缓存（JSON: {sid|hash: meta}）——历史接口不带 usage，重开会话靠它还原 */
export async function getChatMetaAll(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('chat.meta', '{}') as string;
}

export async function setChatMetaAll(context: common.Context, json: string): Promise<void> {
  await put(context, 'chat.meta', json);
}

/** M163：聊天气泡美化（移植桌面端 chat-bubbles 插件）——开关 + 双方气泡基色 */
export async function getBubbleEnabled(context: common.Context): Promise<boolean> {
  const p = await pref(context);
  return await p.get('bubble.on', true) as boolean;
}

export async function setBubbleEnabled(context: common.Context, v: boolean): Promise<void> {
  await put(context, 'bubble.on', v);
}

export async function getBubbleUserColor(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('bubble.userColor', '#34C759') as string;
}

export async function setBubbleUserColor(context: common.Context, v: string): Promise<void> {
  await put(context, 'bubble.userColor', v);
}

export async function getBubbleAssistantColor(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('bubble.assistantColor', '#8E8E93') as string;
}

export async function setBubbleAssistantColor(context: common.Context, v: string): Promise<void> {
  await put(context, 'bubble.assistantColor', v);
}

/** M163d：聊天气泡徽标开关（「我」/ HERMES 徽标是否显示） */
export async function getBubbleBadges(context: common.Context): Promise<boolean> {
  const p = await pref(context);
  return await p.get('bubble.badges', true) as boolean;
}

export async function setBubbleBadges(context: common.Context, v: boolean): Promise<void> {
  await put(context, 'bubble.badges', v);
}

/** M132：模型可见性（照桌面端 hermes.desktop.visible-models 本地偏好）——JSON 数组 "slug::model"，'' = 从未自定义走默认 */
export async function getModelVisible(context: common.Context): Promise<string> {
  const p = await pref(context);
  return await p.get('model.visible', '') as string;
}

export async function setModelVisible(context: common.Context, json: string): Promise<void> {
  await put(context, 'model.visible', json);
}