import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * 敏感凭据安全存储（上架合规）：账号密码、会话 Cookie 走系统资产存储（Asset Store Kit）加密保存，
 * 不再明文落在 preferences 里。
 * - 首次上电后即可访问（DEVICE_FIRST_UNLOCKED），保证后台通知/自动重登可用；
 * - 内存缓存一份，避免每次读取都走 IPC；
 * - 任何失败都降级为「空值」，不阻塞主流程（上层按未保存凭据处理）。
 */

const TAG: string = 'HERMES_SEC';

const cache: Map<string, string> = new Map();

function enc(s: string): Uint8Array {
  return new util.TextEncoder().encodeInto(s);
}

function dec(b: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(b);
}

/** 写入（覆盖）一条敏感值 */
export async function putSecret(alias: string, value: string): Promise<void> {
  if (value.length === 0) {
    await delSecret(alias);
    return;
  }
  const attr: asset.AssetMap = new Map();
  attr.set(asset.Tag.ALIAS, enc(alias));
  attr.set(asset.Tag.SECRET, enc(value));
  attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
  attr.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  try {
    await asset.add(attr);
    cache.set(alias, value);
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'putSecret fail alias=%{public}s err=%{public}s', alias, err.message);
    cache.delete(alias);
  }
}

/** 读取一条敏感值；不存在返回 '' */
export async function getSecret(alias: string): Promise<string> {
  const cached = cache.get(alias);
  if (cached !== undefined) {
    return cached;
  }
  const q: asset.AssetMap = new Map();
  q.set(asset.Tag.ALIAS, enc(alias));
  q.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const res = await asset.query(q);
    if (res !== undefined && res !== null && res.length > 0) {
      const secret = res[0].get(asset.Tag.SECRET);
      if (secret !== undefined && secret !== null) {
        const v = dec(secret as Uint8Array);
        cache.set(alias, v);
        return v;
      }
    }
  } catch (e) {
    const err = e as Error;
    // 24000002 = NOT_FOUND：没存过，属正常情况
    hilog.info(0x0000, TAG, 'getSecret miss alias=%{public}s err=%{public}s', alias, err.message);
  }
  return '';
}

/** 删除一条敏感值（不存在时忽略） */
export async function delSecret(alias: string): Promise<void> {
  cache.delete(alias);
  const q: asset.AssetMap = new Map();
  q.set(asset.Tag.ALIAS, enc(alias));
  try {
    await asset.remove(q);
  } catch (e) {
    const err = e as Error;
    hilog.info(0x0000, TAG, 'delSecret skip alias=%{public}s err=%{public}s', alias, err.message);
  }
}

/** 清空内存缓存（登出/测试用） */
export function clearSecretCache(): void {
  cache.clear();
}
