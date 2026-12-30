import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { Want, common, bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ApiClient } from '../net/HttpClient';
import { getServer, getCookie } from '../common/Prefs';
import { CardStatsData, readCardStats, rememberFormId, forgetFormId } from '../common/CardStats';

const DOMAIN: number = 0x0000;
const TAG: string = 'HERMES_FORM';

/** 卡片展示数据（字段名与 WidgetCard.ets 的 @LocalStorageProp 一一对应） */
interface CardData {
  online: boolean;
  statusText: string;
  unreadText: string;
  pendingText: string;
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

/** 拉取卡片数据：/api/status 判断在线；未读对话数 / 待审批 / 待回答 读应用进程写入的统计快照 */
async function loadCardData(ctx: common.Context): Promise<CardData> {
  const out: CardData = {
    online: false, statusText: '离线', unreadText: '未读 --', pendingText: '待审批 -- · 待回答 --',
    timeText: nowHM(), bundleName: ''
  };
  try {
    out.bundleName = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name;
  } catch (e) {
    out.bundleName = '';
  }
  const st: CardStatsData = readCardStats(ctx);
  out.unreadText = '未读 ' + st.unread.toString();
  out.pendingText = '待审批 ' + st.approval.toString() + ' · 待回答 ' + st.clarify.toString();
  try {
    const server = await getServer(ctx);
    if (server.length === 0) {
      out.statusText = '未连接网关';
      return out;
    }
    const client = new ApiClient(server, await getCookie(ctx));
    let running = false;
    try {
      const info = await client.status(5000);
      running = info.ok && info.gatewayRunning;
    } catch (e) {
      running = false;
    }
    if (running) {
      out.online = true;
      out.statusText = '在线';
    } else {
      out.online = false;
      out.statusText = '离线';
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
    const init: CardData = {
      online: false, statusText: '…', unreadText: '未读 --', pendingText: '待审批 -- · 待回答 --',
      timeText: '', bundleName: bn
    };
    if (formId !== undefined && formId !== null && formId.length > 0) {
      rememberFormId(this.context as common.Context, formId);
      this.refreshLater(formId);
    }
    return formBindingData.createFormBindingData(init);
  }

  onUpdateForm(formId: string): void {
    rememberFormId(this.context as common.Context, formId);
    this.refreshLater(formId);
  }

  onFormEvent(formId: string, message: string): void {
    this.refreshLater(formId);
  }

  onRemoveForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onRemoveForm ' + formId);
    forgetFormId(this.context as common.Context, formId);
  }

  onAcquireFormState(want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }

  private refreshLater(formId: string): void {
    const ctx = this.context as common.Context;
    loadCardData(ctx).then((data: CardData) => {
      formProvider.updateForm(formId, formBindingData.createFormBindingData(data)).then(() => {
        hilog.info(DOMAIN, TAG, 'updateForm ok online=' + data.online + ' ' + data.unreadText);
      }).catch(() => {
        hilog.warn(DOMAIN, TAG, 'updateForm fail');
      });
    }).catch(() => {
      hilog.warn(DOMAIN, TAG, 'loadCardData reject');
    });
  }
}
