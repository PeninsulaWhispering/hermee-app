import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { Want, common, bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ApiClient } from '../net/HttpClient';
import { getServer, getCookie, getUsername, getPassword } from '../common/Prefs';
import { ApiError } from '../model/Types';
import { CronJob as NetCronJob } from '../net/HttpClient';

const DOMAIN: number = 0x0000;
const TAG: string = 'HERMES_FORM';

/** 卡片展示数据（字段名与 WidgetCard.ets 的 @LocalStorageProp 一一对应） */
interface CardData {
  online: boolean;
  statusText: string;
  todoText: string;
  timeText: string;
  bundleName: string;
}

function two(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

function nowHM(): string {
  const d = new Date();
  return two(d.getHours()) + ':' + two(d.getMinutes());
}

/** 拉取卡片数据：/api/status 判断在线，/api/cron/jobs 统计启用中的例行任务数作为「待办」 */
async function loadCardData(ctx: common.Context): Promise<CardData> {
  const out: CardData = { online: false, statusText: '离线', todoText: '待办 --', timeText: nowHM(), bundleName: '' };
  try {
    out.bundleName = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name;
  } catch (e) {
    out.bundleName = '';
  }
  try {
    const server = await getServer(ctx);
    if (server.length === 0) {
      out.statusText = '未连接网关';
      return out;
    }
    const client = new ApiClient(server, await getCookie(ctx));
    let running = false;
    try {
      const st = await client.status(5000);
      running = st.ok && st.gatewayRunning;
    } catch (e) {
      running = false;
    }
    if (!running) {
      out.online = false;
      out.statusText = '离线';
      return out;
    }
    out.online = true;
    out.statusText = '在线';
    try {
      let jobs: Array<NetCronJob> = [];
      try {
        jobs = await client.cronJobs();
      } catch (e) {
        const ae = e as ApiError;
        if (ae.code === 401) {
          const u = await getUsername(ctx);
          const p = await getPassword(ctx);
          if (u.length > 0 && p.length > 0) {
            const lr = await client.login(u, p);
            if (lr.ok) {
              jobs = await client.cronJobs();
            }
          }
        }
      }
      let n = 0;
      for (const j of jobs) {
        if (j.enabled) {
          n++;
        }
      }
      out.todoText = n.toString() + ' 个待办';
    } catch (e2) {
      out.todoText = '待办 --';
    }
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'loadCardData fail');
  }
  out.timeText = nowHM();
  return out;
}

export default class HermesFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const formId = want.parameters !== undefined && want.parameters !== null
      ? want.parameters['ohos.extra.param.key.form_identity'] as string : '';
    hilog.info(DOMAIN, TAG, 'onAddForm ' + formId);
    let bn = '';
    try {
      bn = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name;
    } catch (e) {
      bn = '';
    }
    const init: CardData = { online: false, statusText: '…', todoText: '待办 --', timeText: '', bundleName: bn };
    if (formId !== undefined && formId !== null && formId.length > 0) {
      this.refreshLater(formId);
    }
    return formBindingData.createFormBindingData(init);
  }

  onUpdateForm(formId: string): void {
    this.refreshLater(formId);
  }

  onFormEvent(formId: string, message: string): void {
    this.refreshLater(formId);
  }

  onRemoveForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onRemoveForm ' + formId);
  }

  onAcquireFormState(want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }

  private refreshLater(formId: string): void {
    const ctx = this.context as common.Context;
    loadCardData(ctx).then((data: CardData) => {
      formProvider.updateForm(formId, formBindingData.createFormBindingData(data)).then(() => {
        hilog.info(DOMAIN, TAG, 'updateForm ok online=' + data.online + ' ' + data.todoText);
      }).catch(() => {
        hilog.warn(DOMAIN, TAG, 'updateForm fail');
      });
    }).catch(() => {
      hilog.warn(DOMAIN, TAG, 'loadCardData reject');
    });
  }
}
