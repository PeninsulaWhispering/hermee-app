import router from '@ohos.router';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp, replaceWithFade, PageNavParams } from '../common/PageNav';
import common from '@ohos.app.ability.common';
import promptAction from '@ohos.promptAction';
import util from '@ohos.util';
import { getServer, getCookie , getChatMetaAll, setChatMetaAll, getModelVisible, setModelVisible } from '../common/Prefs';
import { ApiClient, ModelOption } from '../net/HttpClient';
import { Gateway } from '../net/Gateway';
import { cardApprovalSettled, cardClarifySettled } from '../common/CardStats';
import { GatewayEvent, ServerRequest } from '../net/WsClient';
import { ensureGateway, getGateway, setLastPick, getLastPick } from '../store/AppSession';
import { DerivedTokens, argb } from '../common/theme';
import { AppTheme } from '../common/AppTheme';
import { VoiceRecognizer } from '../common/VoiceRecognizer';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { countMatches } from '../components/MarkdownParser';
import { VisualFx } from '../common/VisualFx';
import { friendlyNetMessage } from '../common/NetErr';
import { font } from '@kit.ArkUI';
import { inputMethod } from '@kit.IMEKit';
import display from '@ohos.display';
import { systemShare } from '@kit.ShareKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { setSeenCount } from '../common/Prefs';
import { ChatRow, ApprovalItem, ClarifyItem, ClarifyQ, rowsFromResume, applyEvent, ReduceState } from '../model/Reducer';
import { ChatSnap, getChatSnap, putChatSnap } from '../model/ChatCache';
import { SubagentInfo, SubagentLine, isSubagentEvent, applySubagentEvent, reconcileSnapshot, pruneFinished, flattenTree, activeSubagentCount, toggleExpanded, isTerminalStatus } from '../model/Subagents';
import { MessageBubble, BubbleGroup } from '../components/MessageBubble';
import { ApprovalCard } from '../components/ApprovalCard';
import { curves } from '@kit.ArkUI';

/** 思考档位：值 → 中文文案（§8.5；「persistent」按已批清单不提供） */
const EFFORT_LEVELS: Array<string> = ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'] as Array<string>;
const EFFORT_LABELS: Map<string, string> = new Map();
EFFORT_LABELS.set('none', '关闭');
EFFORT_LABELS.set('minimal', '极低');
EFFORT_LABELS.set('low', '低');
EFFORT_LABELS.set('medium', '中');
EFFORT_LABELS.set('high', '高');
EFFORT_LABELS.set('xhigh', '超高');
EFFORT_LABELS.set('max', '最高');
EFFORT_LABELS.set('ultra', '极致');

/** M131：模型选择器行（表头 / 模型 / 思考档位 扁平化，供 List ForEach） */
interface ModelRow {
  key: string;
  kind: string;        // 'head' | 'opt' | 'eff'
  label: string;
  badge1: string;      // 免费 / 已限额
  badgeWarn: boolean;
  badge2: string;      // 快速
  badge3: string;      // 当前思考档（LOW 等）
  isCur: boolean;
  isEffCur: boolean;
  expandable: boolean;
  expanded: boolean;
  disabled: boolean;
  opt: ModelOption | null;
  eff: string;
}

@Entry
@Component
struct ChatPage {
  @State rows: Array<ChatRow> = [];
  // C3：消息分组缓存，rows/折叠态变化时由 refreshBubbleGroups() 重算
  @State cachedGroups: Array<BubbleGroup> = [];
  @State loading: boolean = true;
  @State stateText: string = '';
  // M160：未登录/已退出登录时页面断开态（灰灯 + 不能发送）
  @State loggedOut: boolean = false;
  @State errorText: string = '';
  @State title: string = '会话';
  @State modelLabel: string = '';
  @State @Watch('onRunningChange') running: boolean = false;
  @State inputText: string = '';
  @State approval: ApprovalItem | null = null;
  @State clarify: ClarifyItem | null = null;
  @State clarifySelection: Map<string, boolean> = new Map();
  @State showModelPicker: boolean = false;
  @State modelOptions: Array<ModelOption> = [];
  @State modelLoading: boolean = false;
  @State followBottom: boolean = true;
  @State showScrollBtn: boolean = false;
  @State unreadCount: number = 0;
  // §8.5 会话级模型/思考档
  @State provider: string = '';
  @State reasoningEffort: string = '';
  @State revision: number = 0;
  @State showEffortPicker: boolean = false;
  // M137：审批模式（profile 级 approvals.mode：manual 手动 / smart 智能 / off 关闭）
  @State showApprovalPicker: boolean = false;
  @State approvalMode: string = 'manual';
  @State modelBusy: boolean = false;
  // M131：模型选择器（照桌面端 model-catalog-menu：搜索 / 提供商分组 / 能力徽标 / 思考档子项）
  @State modelQuery: string = '';
  @State modelProvFilter: string = '';
  @State modelExpand: string = '';
  // M133：模型切换确认（选择守卫 confirm_required）
  @State modelConfirmVisible: boolean = false;
  @State modelConfirmTitle: string = '';
  @State modelConfirmMsg: string = '';
  private pendingModel: ModelOption | null = null;
  private pendingEffort: string = '';
  private pendingToken: string = '';
  // M132：编辑模型（显示/隐藏哪些模型）——本地偏好，照桌面端 hermes.desktop.visible-models
  @State modelEditing: boolean = false;
  @State modelHasPref: boolean = false;
  @State modelVisible: Array<string> = [];
  
  // M15 §1.12：accent 派生 token（用户气泡底/粒子色等）
  @State userBubbleBg: string = '#2A3550';
  @State userBubbleFg: string = '#E8ECF4';
  @State accentSoft: string = '#26314A';
  @State onAccentColor: string = '#FFFFFF';
  // M163：聊天气泡美化（移植桌面端 chat-bubbles 插件）
  @State bubbleOn: boolean = true;
  @State bubbleUser: string = '#34C759';
  @State bubbleAssistant: string = '#8E8E93';
  @State bubbleBadges: boolean = true;
  // 批D：深色/页面基色/字号（AppTheme 解析后落 @State）
  @State dark: boolean = false;
  @State pageBg: string = '#F1F3F5';
  @State fontScale: number = 1.0;
  // §1.7 语音输入（仅输入，无朗读）
  private voice: VoiceRecognizer = new VoiceRecognizer();
  @State voiceListening: boolean = false;
  @State voicePartial: string = '';
  @State voiceDisabled: boolean = false;
  @State voiceMode: boolean = false;
  private voicePressed: boolean = false;
  private voiceCancel: boolean = false;   // 返回键退出录音：丢弃本轮 final 文本
  // 批B 第 3 项：会话内搜索
  @State searchOpen: boolean = false;
  @State searchQuery: string = '';
  @State searchTotal: number = 0;
  @State searchCur: number = 0;
  // 批B 第 4 项：相册发图（发送前缩略图可移除）
  @State pendingImageUris: Array<string> = [];   // 待发图片（最多 3 张）
  // M19：输入区增强（+ 菜单 / 全屏编辑 / 斜杠指令面板 / @ 文件引用）
  @State showPlusMenu: boolean = false;
  @State fullEdit: boolean = false;
  @State showSlash: boolean = false;
  @State slashItems: Array<PickItem> = [];
  @State showAt: boolean = false;
  @State atItems: Array<PickItem> = [];
  @State pendingRewindId: number = 0;   // 编辑后重发：发送前先 rewind 到该消息 id
  // M142：智能体（子代理/派生树）——当前会话的 subagent.* 事件 + subagent.list 快照
  @State subagents: Array<SubagentInfo> = [];
  @State showAgents: boolean = false;
  @State steerFor: string = '';
  @State steerText: string = '';
  private pickSeq: number = 0;
  private slashCatalog: Array<PickItem> | null = null;
  private ownSubmitAtMs: number = 0;
  private syncingTail: boolean = false;
  private inputHoldTimer: number = -1;
  // M109：输入框实测宽度（折行行数估算用）
  private taW: number = 0;
  private inputHoldFired: boolean = false;
  private holdDownX: number = 0;
  private holdDownY: number = 0;
  private holdAction: string = '';
  private holdPendingFinal: string = '';   // 按住期间识别器已返回的最终文本（等松手才执行动作）
  private holdMuted: boolean = false;       // 用户主动取消后静默吞掉识别器的结束/未识别回调
  private tlWinStart: number = -1;          // M128：minimap 窗口起点（条目多到放不下时只画窗口内刻度）
  // M20：历史分页（REST before_cursor）与滑动判定
  private olderCursor: string = '';
  private hasOlder: boolean = false;
  private loadingOlder: boolean = false;
  private touchActive: boolean = false;
  private touchAtMs: number = 0;
  // §1.10 视效
  // C4：发送中 busy 态，防双击重复发送
  @State sendBusy: boolean = false;
  private sessionId: string = '';
  private generation: number = 0;
  private lastSequence: number = 0;
  private replayEpoch: string = '';
  private client: ApiClient | null = null;
  private ctx: common.Context | null = null;
  private scroller: Scroller = new Scroller();
  private turnStartMs: number = 0;
  private turnSteps: number = 0;
  // M8批3：断线时刻 + 2 分钟失败提示计时
  private disconnectedAtMs: number = 0;
  private failTimer: number = -1;
  private boundGateway: Gateway | null = null;
  private bootBottomPending: boolean = false;
  // 系统深浅色切换（EntryAbility 配置更新）→ 跟随系统时即时重刷
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;
  @StorageProp('kbHeight') kbHeight: number = 0;
  @State inputFocused: boolean = false;
  // M27：微信式按住说话（长按输入框直接开始识别，上滑出现 取消 / 转文字编辑）
  @State holdVoice: boolean = false;
  @State holdRegion: number = 0;   // 0 默认（松开=发送识别文字）1 取消 2 转文字编辑
  @State holdText: string = '';
  // M28：右侧消息时间线（刻度条，快速定位）
  @State visFirst: number = 0;
  @State visLast: number = 0;
  // M101：时间线区域实际高度（onAreaChange 实测），minimap 按可见消息区全高分布
  @State tlAreaH: number = 0;
  private fullHistLoading: boolean = false;
  private fullHistTried: boolean = false;
  @State tlVisible: boolean = false;   // M30：仅在用户上下滑动时显示，滑完自动隐藏
  private tlHideTimer: number = -1;

  async onThemeTick(): Promise<void> {
    try {
      await this.refreshTheme();
      this.refreshBubbleGroups();
    } catch (e) {
      // 主题刷新失败不阻塞
    }
  }

  /** 新事件/发送后跟随到底；用户上滑查看历史时暂停（M210：手指在屏上拖动期间不强制落底） */
  private scrollToBottom(): void {
    if (this.followBottom && !this.touchActive) {
      this.scroller.scrollEdge(Edge.Bottom);
    }
  }

  /**
   * 历史加载完（loading→false）List 才被创建，此刻 scroller 还没绑定，同步 scrollEdge 无效 →
   * 进会话会停在最早的（顶部）消息。改为延后一帧落底，并暂时屏蔽 onScrollIndex 的离底判定，
   * 避免落底过程中闪出「↓ 到底部」按钮。
   */
  private jumpToBottomAfterLoad(): void {
    this.followBottom = true;
    this.unreadCount = 0;
    this.showScrollBtn = false;
    this.bootBottomPending = true;
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
      this.bootBottomPending = false;
      // 二次兜底：首帧高度测量未完成时再落一次（用户已上滑则 followBottom=false 不打断）
      setTimeout(() => {
        if (this.followBottom && this.rows.length > 0) {
          this.scroller.scrollEdge(Edge.Bottom);
        }
      }, 260);
    }, 60);
  }

  async aboutToAppear(): Promise<void> {
    // M217：先同步取路由参数 + 会话快照并落进状态，让首帧就有标题和消息
    //（原来先 await 注册字体/主题/凭据，期间 loading=true → 每进一次会话都先闪一帧转圈再出内容）
    const p = router.getParams() as ChatParams;
    this.sessionId = p !== undefined && p !== null ? p.sessionId : '';
    this.title = p !== undefined && p !== null && p.title.length > 0 ? p.title : '会话';
    let fromCache = false;
    const snapEarly = getChatSnap(this.sessionId);
    if (snapEarly !== undefined && snapEarly.rows.length > 0) {
      this.rows = snapEarly.rows;
      if (snapEarly.title.length > 0) {
        this.title = snapEarly.title;
      }
      this.modelLabel = snapEarly.modelLabel;
      this.provider = snapEarly.provider;
      this.reasoningEffort = snapEarly.reasoningEffort;
      this.approvalMode = snapEarly.approvalMode;
      this.generation = snapEarly.generation;
      this.revision = snapEarly.revision;
      this.lastSequence = snapEarly.lastSequence;
      this.replayEpoch = snapEarly.replayEpoch;
      this.loading = false;
      fromCache = true;
    }
    // M217：主题派生值同步落一次 + 立刻算气泡组（cachedGroups 初始为空，不先算则首帧有 rows 但消息区空 → 闪一下）
    this.applyThemeSync();
    this.refreshBubbleGroups();
    // M21b：注册桌面端同款字体——正文 Mona Sans、代码 JetBrains Mono（均 OFL）；
    // 中文/无字形字符自动回退系统字体。familyName 不用空格，避免匹配失败。
    try {
      await font.registerFont({ familyName: 'MonaSans', familySrc: $rawfile('fonts/MonaSans.ttf') });
      await font.registerFont({ familyName: 'JetBrainsMono', familySrc: $rawfile('fonts/JetBrainsMono-Regular.ttf') });
      await font.registerFont({ familyName: 'JetBrainsMonoBold', familySrc: $rawfile('fonts/JetBrainsMono-Bold.ttf') });
      console.info('[M21 font] registered');
    } catch (e) {
      const err = e as Error;
      console.info('[M21 font] err=' + (err.message !== undefined ? err.message : String(e)));
    }
    this.ctx = getContext(this) as common.Context;
    const server = await getServer(this.ctx);
    const cookie = await getCookie(this.ctx);
    this.client = new ApiClient(server, cookie);
    
    // 批D：主题解析（深色时换深色基色，用户色未自定义则用深色默认绿）
    await this.refreshTheme();
    this.refreshBubbleGroups();
    if (fromCache) {
      // 快照已上屏：主题就绪后再落一次底
      this.jumpToBottomAfterLoad();
    }
    // M203：不在进入对话页时自动申请通知权限（改为「通知设置页主动开启时」按需申请）
    if (cookie.length === 0) {
      // M160：已退出登录（无 cookie）→ 不连网关，标断开态
      this.loggedOut = true;
      this.stateText = '';
      this.errorText = '登录已退出，请返回连接页重新登录';
      this.loading = false;
      return;
    }
    // 统一出口：连接页已检出网关未运行 → 会话内不再自动重连/刷新探网（点「重试」才尝试）
    if (AppStorage.Get<boolean>('hermes.gwDown') === true) {
      this.loading = false;
      if (!fromCache) {
        this.errorText = '网关未运行，请到连接页检查';
      }
      return;
    }
    // M206：有上次的会话快照 → 立即渲染（不再整页 loading），随后 resumeSession(true) 静默校准
    const g = ensureGateway(server, cookie);
    this.bindGateway(g);
    try {
      // M8批3：进会话前 liveness——仅当 WS 确实未连接才重连；空闲（>15s 无帧）不拆连接，
      // 交给 resume 失败重试（M201：避免切页/进会话就销毁重建 WS 造成误报断开）
      if (!g.isConnected()) {
        await g.forceReconnect();
      } else {
        await g.ensureConnected();
      }
      await this.resumeSession(fromCache);
    } catch (e) {
      const err = e as Error;
      if (!fromCache) {
        this.errorText = err.message.length > 0 ? err.message : '连接失败';
      }
      this.loading = false;
    }
  }

  /** 批D/M15：主题重解析（深浅+字号+accent 派生），设置页改完切回本页即时生效 */
  /** M217：用已加载的 AppTheme 同步落值（进入本页前上一页已 load 过），首帧即正确深浅/字号/气泡，不再切一次 */
  private applyThemeSync(): void {
    this.dark = AppTheme.isDark();
    this.pageBg = AppTheme.pageBg();
    this.fontScale = AppTheme.fontScale();
    const tk: DerivedTokens = AppTheme.derived();
    this.userBubbleBg = tk.userBubbleBg;
    this.userBubbleFg = tk.userBubbleFg;
    this.accentSoft = tk.accentSoft;
    this.onAccentColor = tk.onAccent;
    // M163：聊天气泡偏好（外观页改动后切回即时生效）
    this.bubbleOn = AppTheme.bubbleEnabled();
    this.bubbleUser = AppTheme.bubbleUser();
    this.bubbleAssistant = AppTheme.bubbleAssistant();
    this.bubbleBadges = AppTheme.bubbleBadges();
  }

  private async refreshTheme(): Promise<void> {
    if (this.ctx !== null) {
      await AppTheme.load(this.ctx!);
    }
    this.applyThemeSync();
  }

  /** M8批3：切回前台 liveness 检查（息屏/切走后 NAT 可能已掐死 socket） */
  async onPageShow(): Promise<void> {
    this.pageVisible = true;
    // 批D：设置页改了外观/字号 → 切回即时生效
    try {
      await this.refreshTheme();
      this.refreshBubbleGroups();
    } catch (e) {
      // 主题刷新失败不阻塞
    }
    // M194：回到对话页且当前没在生成 → 把已读水位推到最新（离开这段时间里看到的都算已读）
    if (!this.running) {
      this.markSeenNow();
    }
    const g = getGateway();
    if (g === null || this.sessionId.length === 0) {
      return;
    }
    // 换了服务器（连接页切换 → resetGateway 新建 Gateway 实例）：本页残留的旧子智能体/审批/提问先清掉，
    // 否则旧子智能体永远停在「运行中」（切到 NAS Hermes 后还挂在输入条上）；重绑新网关并重新 resume
    if (this.boundGateway !== null && this.boundGateway !== g) {
      this.subagents = [];
      this.approval = null;
      this.clarify = null;
      this.running = false;
      this.bindGateway(g);
      try {
        await this.resumeSession();
      } catch (e) {
        // 新服务器上可能没有这个会话，交给 resumeSession 内部提示
      }
      return;
    }
    // M201：切页回来时若 WS 仍连着（只是距上次收帧 >15s 的空闲），不要拆掉重连——
    // 原来 msSinceRecv()>15000 会 forceReconnect，导致切页瞬间误报断开；真死 socket 由保活/重连与 resume 失败重试兜底
    if (!g.isConnected() && AppStorage.Get<boolean>('hermes.gwDown') !== true) {
      this.livenessResume();
    }
  }

  /** liveness 触发的恢复：强制重连 → resume（8s 超时一次重试），失败才露错误 */
  private async livenessResume(): Promise<void> {
    const g = getGateway();
    if (g === null) {
      return;
    }
    try {
      await g.forceReconnect();
      await this.resumeSession();
      AppStorage.SetOrCreate('hermes.gwDown', false);
    } catch (e) {
      const err = e as Error;
      this.errorText = err.message.length > 0 ? err.message : '网络不稳定，请重试';
      this.loading = false;
    }
  }

  private bindGateway(g: Gateway): void {
    this.boundGateway = g;
    g.onEvent = (e: GatewayEvent) => {
      if (e.sessionId.length > 0 && e.sessionId !== this.sessionId) {
        return;
      }
      this.handleEvent(e);
    };
    g.onRequest = (r: ServerRequest) => {
      // 旧线兼容兜底（§8.1）：服务端→客户端请求 approval/clarify
      this.handleLegacyRequest(r);
    };
    g.onDisconnected = () => {
      // M8批3 第 5 项：区分「重连中」与持续失败
      this.disconnectedAtMs = Date.now();
      this.stateText = '网络不稳定，正在自动恢复…';
      if (this.failTimer >= 0) {
        clearTimeout(this.failTimer);
      }
      this.failTimer = setTimeout(() => {
        const g2 = getGateway();
        if (g2 === null || !g2.isConnected()) {
          this.stateText = '';
          this.errorText = '连接持续失败';
        }
      }, 120000);
    };
    g.onReconnected = () => {
      this.disconnectedAtMs = 0;
      if (this.failTimer >= 0) {
        clearTimeout(this.failTimer);
        this.failTimer = -1;
      }
      this.stateText = '';
      this.errorText = '';
      this.rebuildAfterReconnect();
    };
  }

  /** §8.1：canonical 事件 + settled 关卡 */
  private handleEvent(e: GatewayEvent): void {
    this.lastEvtAt = Date.now();
    // M163d：跟住服务端每轮递增的 execution_generation（原来只在 resume 快照里取过一次，
    // 新轮次开始后仍是旧值 → 停止按钮 session.interrupt 被服务端以 stale_generation 拒绝）
    if (e.executionGeneration > this.generation) {
      this.generation = e.executionGeneration;
    }
    const t = e.type;
    const p = e.payload;
    // M142：智能体（子代理）事件——不进消息行，单独维护派生树状态
    if (isSubagentEvent(t)) {
      this.subagents = applySubagentEvent(this.subagents, t, p);
      if (e.seq > 0 && e.seq > this.lastSequence) {
        this.lastSequence = e.seq;
      }
      return;
    }
    if (t === 'approval.request') {
      this.openApprovalFromPayload(p, '');
      return;
    }
    if (t === 'clarify.request') {
      this.openClarifyFromPayload(p, '');
      return;
    }
    if (t === 'message.start') {
      // M142：新一轮开始——清掉上一轮已结束的子代理行，仍在跑的保留（桌面 pruneFinishedSessionSubagents 同口径）
      this.subagents = pruneFinished(this.subagents);
      // M20b：别的客户端（桌面端/定时任务）发起的轮次——补拉服务端新增的用户消息行，
      // 否则本机只收到助手流，看不到这条提问（气泡顺序看起来像是「回复跑到提问前面」）
      this.syncTailOnTurnStart();
    }
    if (t === 'approval.settled' || t === 'clarify.settled') {
      const pid = typeof p['prompt_id'] === 'string' ? p['prompt_id'] as string : '';
      const sameSess = e.sessionId === undefined || e.sessionId === null || e.sessionId.length === 0 || e.sessionId === this.sessionId;
      if (this.approval !== null && (pid.length === 0 || this.approval!.promptId === pid
        || (sameSess && t === 'approval.settled'))) {
        this.approval = null;
      }
      if (this.clarify !== null && (pid.length === 0 || this.clarify!.promptId === pid
        || (sameSess && t === 'clarify.settled'))) {
        this.clarify = null;
      }
      return;
    }
    if (t === 'request.cancel') {
      // 网关撤回未完成的审批/提问请求（例如超时或其它客户端已应答）→ 本端卡片也要收起
      const rid = typeof p['id'] === 'string' ? p['id'] as string : '';
      const rmethod = typeof p['method'] === 'string' ? p['method'] as string : '';
      const sameSess2 = e.sessionId === undefined || e.sessionId === null || e.sessionId.length === 0 || e.sessionId === this.sessionId;
      if (this.approval !== null && (rmethod === '' || rmethod === 'approval')
        && (rid.length === 0 || this.approval!.promptId === rid || this.approval!.legacyRequestId === rid || sameSess2)) {
        this.approval = null;
      }
      if (this.clarify !== null && (rmethod === '' || rmethod === 'clarify')
        && (rid.length === 0 || this.clarify!.promptId === rid || this.clarify!.legacyRequestId === rid || sameSess2)) {
        cardClarifySettled(this.clarify!.promptId.length > 0 ? this.clarify!.promptId : this.clarify!.legacyRequestId);
        this.clarify = null;
      }
      return;
    }
    if (t === 'session.updated') {
      // §8.5：模型/思考档变更与拒绝播报（DeferredPick 边界生效也走这里）
      const status = typeof p['status'] === 'string' ? p['status'] as string : '';
      if (status === 'refused') {
        const reason = typeof p['reason'] === 'string' ? p['reason'] as string : '';
        promptAction.showToast({ message: '切换未生效: ' + reason, duration: 3000 });
      }
      const committed = typeof p['committed_model'] === 'string' ? p['committed_model'] as string : '';
      const model = typeof p['model'] === 'string' ? p['model'] as string : '';
      const shown = committed.length > 0 ? committed : model;
      if (shown.length > 0 && status !== 'refused') {
        this.modelLabel = shown;
      }
      const re = typeof p['reasoning_effort'] === 'string' ? p['reasoning_effort'] as string : '';
      if (re.length > 0) {
        this.reasoningEffort = re;
      }
      // M137：config.set approvals.mode 后网关会回推 session info（_emit_all_session_info）
      const am = typeof p['approval_mode'] === 'string' ? p['approval_mode'] as string : '';
      if (am.length > 0) {
        this.approvalMode = am;
      }
      return;
    }
    const st: ReduceState = {
      running: this.running, generation: this.generation, title: this.title,
      lastSequence: this.lastSequence, errorText: '', turnStartMs: this.turnStartMs,
        steps: this.turnSteps
    };
    // M29：未读计数口径＝新消息条数（每条新回复 +1），不再按流式分片逐包累加
    if (t === 'message.start' && !this.followBottom && !this.bootBottomPending) {
      this.unreadCount = this.unreadCount + 1;
    }
    const newRows = applyEvent(this.rows, e, st);
    this.rows = newRows.slice();
    this.refreshBubbleGroups();
    this.running = st.running;
    this.generation = st.generation;
    this.turnStartMs = st.turnStartMs;
    this.turnSteps = st.steps;
    if (t === 'message.complete') {
      this.persistMeta(this.rows);
      // 本轮已收口而子智能体还标着「运行中」→ 用服务端快照校准一次（漏掉 complete 事件时不会永远转圈）
      if (!this.running && activeSubagentCount(this.subagents) > 0) {
        const gNow = getGateway();
        if (gNow !== null) {
          this.loadSubagentSnapshot(gNow);
        }
      }
    }
    this.scrollToBottom();
    if (st.title.length > 0 && st.title !== this.title) {
      this.title = st.title;
    }
    if (st.lastSequence > this.lastSequence) {
      this.lastSequence = st.lastSequence;
    }
    if (st.errorText.length > 0) {
      promptAction.showToast({ message: st.errorText, duration: 3000 });
    }
  }

  private openApprovalFromPayload(p: Record<string, Object>, legacyId: string): void {
    const choicesRaw = p['choices'] as Array<Object>;
    const choices: Array<string> = [];
    if (choicesRaw !== undefined && choicesRaw !== null) {
      for (const c of choicesRaw) {
        choices.push(typeof c === 'string' ? c as string : '' + c);
      }
    }
    this.approval = {
      promptId: typeof p['prompt_id'] === 'string' ? p['prompt_id'] as string : '',
      executionGeneration: typeof p['execution_generation'] === 'number'
        ? p['execution_generation'] as number : this.generation,
      command: typeof p['command'] === 'string' ? p['command'] as string : '',
      description: typeof p['description'] === 'string' ? p['description'] as string : '',
      choices: choices.length > 0 ? choices : ['once', 'deny'] as Array<string>,
      legacyRequestId: legacyId
    } as ApprovalItem;
  }

  private openClarifyFromPayload(p: Record<string, Object>, legacyId: string): void {
    const qs: Array<ClarifyQ> = [];
    const rawQs = p['questions'] as Array<Object>;
    if (rawQs !== undefined && rawQs !== null && rawQs.length > 0) {
      for (let i = 0; i < rawQs.length; i++) {
        const item = rawQs[i] as Record<string, Object>;
        const cs = item['choices'] as Array<Object>;
        const list: Array<string> = [];
        if (cs !== undefined && cs !== null) {
          for (const c of cs) {
            list.push(typeof c === 'string' ? c as string : '' + c);
          }
        }
        qs.push({
          qid: typeof item['qid'] === 'string' ? item['qid'] as string : 'q' + i,
          question: typeof item['question'] === 'string' ? item['question'] as string : '',
          choices: list,
          multiSelect: item['multi_select'] === true
        } as ClarifyQ);
      }
    }
    if (qs.length === 0) {
      const choicesRaw = p['choices'] as Array<Object>;
      const choices: Array<string> = [];
      if (choicesRaw !== undefined && choicesRaw !== null) {
        for (const c of choicesRaw) {
          choices.push(typeof c === 'string' ? c as string : '' + c);
        }
      }
      qs.push({
        qid: typeof p['qid'] === 'string' ? p['qid'] as string : 'q0',
        question: typeof p['question'] === 'string' ? p['question'] as string : '',
        choices: choices,
        multiSelect: p['multi_select'] === true
      } as ClarifyQ);
    }
    this.clarifySelection = new Map();
    this.clarify = {
      promptId: typeof p['prompt_id'] === 'string' ? p['prompt_id'] as string : '',
      executionGeneration: typeof p['execution_generation'] === 'number'
        ? p['execution_generation'] as number : this.generation,
      qid: qs[0].qid,
      question: qs[0].question,
      choices: qs[0].choices,
      multiSelect: qs[0].multiSelect,
      questions: qs,
      legacyRequestId: legacyId
    } as ClarifyItem;
  }

  /** 旧线兼容：server→client 请求 approval/clarify */
  private handleLegacyRequest(r: ServerRequest): void {
    const g = getGateway();
    if (g === null) {
      return;
    }
    if (r.method === 'approval') {
      this.openApprovalFromPayload(r.params, r.id);
    } else if (r.method === 'clarify') {
      // M112：批量提问（questions[]，答案按 qid 回传）——不再只取 questions[0]
      this.openClarifyFromPayload(r.params, r.id);
    } else {
      // 未实现的服务端请求：回 -32601 防后端挂起
      const err: Record<string, Object> = {};
      err['code'] = -32601;
      err['message'] = 'unsupported request method';
      const frame: Record<string, Object> = {};
      frame['code'] = -32601;
      frame['message'] = 'unsupported';
      g.respondRequestError(r.id);
    }
  }

  /** M142：进入会话时用 subagent.list 快照补齐（desktop_only 方法，失败静默忽略） */
  private async loadSubagentSnapshot(g: Gateway): Promise<void> {
    if (this.sessionId.length === 0) {
      return;
    }
    try {
      const p: Record<string, Object> = {};
      p['session_id'] = this.sessionId;
      const r = await g.call('subagent.list', p, 8000);
      const arr = r['subagents'] as Array<Object>;
      if (arr === undefined || arr === null) {
        // 老网关没有 subagents 字段：不动本地状态（只靠实时事件）
        return;
      }
      const children: Array<Record<string, Object>> = [];
      const keep: Set<string> = new Set<string>();
      for (const it of arr) {
        const rec = it as Record<string, Object>;
        children.push(rec);
        const sid = rec['id'];
        if (typeof sid === 'string' && (sid as string).length > 0) {
          keep.add(sid as string);
        }
      }
      // 以服务端快照为准：快照里没有的本地行清掉（重连/换连接后残留的旧子智能体不再显示「运行中」）
      const kept: Array<SubagentInfo> = [];
      for (const s of this.subagents) {
        if (keep.has(s.id)) {
          kept.push(s);
        }
      }
      this.subagents = children.length > 0 ? reconcileSnapshot(kept, children) : [];
    } catch (e) {
      // 老网关/无该能力：忽略——只影响打开会话那一刻的快照补齐，实时事件仍生效
    }
  }

  /** M142：给子代理排队一条引导指令（subagent.steer） */
  private async steerSubagent(id: string): Promise<void> {
    const text = this.steerText.trim();
    const g = getGateway();
    if (text.length === 0 || id.length === 0 || g === null) {
      return;
    }
    const p: Record<string, Object> = {};
    p['session_id'] = this.sessionId;
    p['subagent_id'] = id;
    p['text'] = text;
    try {
      await g.call('subagent.steer', p, 15000);
      this.steerText = '';
      this.steerFor = '';
      promptAction.showToast({ message: '已排队，等待下一个检查点', duration: 2000 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '引导失败: ' + err.message, duration: 3000 });
    }
  }

  /** M142：停止一个子代理（subagent.interrupt） */
  private async interruptSubagent(id: string): Promise<void> {
    const g = getGateway();
    if (g === null || id.length === 0) {
      return;
    }
    const p: Record<string, Object> = {};
    p['session_id'] = this.sessionId;
    p['subagent_id'] = id;
    try {
      await g.call('subagent.interrupt', p, 15000);
      promptAction.showToast({ message: '已请求停止', duration: 2000 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '停止失败: ' + err.message, duration: 3000 });
    }
  }

  private agentFmtDur(sec: number): string {
    if (sec < 60) {
      return Math.round(sec) + 's';
    }
    const m = Math.floor(sec / 60);
    const s = Math.round(sec % 60);
    return m + 'm' + (s < 10 ? '0' + s : '' + s) + 's';
  }

  private agentDur(it: SubagentInfo): number {
    if (isTerminalStatus(it.status)) {
      return it.durationSeconds;
    }
    if (it.durationSeconds > 0) {
      return it.durationSeconds;
    }
    return Math.max(0, (Date.now() - it.startedAtMs) / 1000);
  }

  private agentClock(ms: number): string {
    const d = new Date(ms);
    const h = d.getHours();
    const m = d.getMinutes();
    return (h < 10 ? '0' + h : '' + h) + ':' + (m < 10 ? '0' + m : '' + m);
  }

  private agentStatusText(it: SubagentInfo): string {
    const parts: Array<string> = [];
    if (it.status === 'queued') {
      parts.push('排队中');
    } else if (it.status === 'running') {
      // 运行中不逐秒刷新（面板不挂定时器），显示开始时刻；完成/中断后显示总耗时
      parts.push('运行中');
      if (it.startedAtMs > 0) {
        parts.push('开始 ' + this.agentClock(it.startedAtMs));
      }
    } else if (it.status === 'completed') {
      parts.push('完成');
      if (this.agentDur(it) > 0) {
        parts.push(this.agentFmtDur(this.agentDur(it)));
      }
    } else if (it.status === 'interrupted') {
      parts.push('已中断');
    } else {
      parts.push('失败');
    }
    const tok = it.inputTokens + it.outputTokens;
    if (tok > 0) {
      parts.push(tok + ' tokens');
    }
    if (it.toolCount > 0) {
      parts.push(it.toolCount + ' 步');
    }
    if (it.model.length > 0) {
      parts.push(it.model);
    }
    return parts.join(' · ');
  }

  private agentStatusColor(it: SubagentInfo): string {
    if (it.status === 'completed') {
      return this.dark ? '#34D399' : '#0F7A57';
    }
    if (it.status === 'failed' || it.status === 'interrupted') {
      return this.dark ? '#F87171' : '#B42318';
    }
    return this.cAccent();
  }

  private async rebuildAfterReconnect(): Promise<void> {
    const g = getGateway();
    if (g === null || this.sessionId.length === 0) {
      return;
    }
    try {
      const rep = await g.eventsSince(this.sessionId, this.lastSequence, this.replayEpoch);
      if (rep.snapshotRequired || rep.truncated) {
        await this.resumeSession();
        return;
      }
      const st: ReduceState = {
        running: this.running, generation: this.generation, title: this.title,
        lastSequence: this.lastSequence, errorText: '', turnStartMs: this.turnStartMs,
        steps: this.turnSteps
      };
      let newRows = this.rows;
      for (const ev of rep.events) {
        if (ev.executionGeneration > st.generation) {
          st.generation = ev.executionGeneration;
        }
        if (ev.type === 'approval.request') {
          this.openApprovalFromPayload(ev.payload, '');
          continue;
        }
        if (ev.type === 'clarify.request') {
          this.openClarifyFromPayload(ev.payload, '');
          continue;
        }
        if (isSubagentEvent(ev.type)) {
          this.subagents = applySubagentEvent(this.subagents, ev.type, ev.payload);
          continue;
        }
        newRows = applyEvent(newRows, ev, st);
      }
      this.rows = newRows.slice();
    this.refreshBubbleGroups();
      this.running = st.running;
      this.generation = st.generation;
      this.scrollToBottom();
      if (st.title.length > 0) {
        this.title = st.title;
      }
      this.lastSequence = rep.lastSequence;
      this.replayEpoch = rep.replayEpoch;
      // 重连后校准子智能体：掉线期间漏掉的 complete 事件不再让旧行永远停在「运行中」
      await this.loadSubagentSnapshot(g);
      // M195：网关重启 / WS 重连后服务端订阅是按连接存的，这条新连接还没有本会话订阅——
      // 不补一次 session.resume，用户下一次发送会被拒 permission_denied(resume required)（12-28 早上的报错）
      await this.ensureSubscribed(g);
    } catch (e) {
      await this.resumeSession();
    }
  }

  /** M195：给当前连接补上本会话订阅（session.resume 带 session_id 即 attach） */
  private async ensureSubscribed(g: Gateway): Promise<void> {
    try {
      const rp: Record<string, Object> = {};
      rp['session_id'] = this.sessionId;
      const snap = await g.call('session.resume', rp, g.longTimeout());
      if (typeof snap['last_sequence'] === 'number' && (snap['last_sequence'] as number) > this.lastSequence) {
        this.lastSequence = snap['last_sequence'] as number;
      }
      if (typeof snap['replay_epoch'] === 'string' && (snap['replay_epoch'] as string).length > 0) {
        this.replayEpoch = snap['replay_epoch'] as string;
      }
      if (typeof snap['execution_generation'] === 'number' && (snap['execution_generation'] as number) > this.generation) {
        this.generation = snap['execution_generation'] as number;
      }
    } catch (e) {
      // 补订阅失败：发送时还会兜底重试一次
    }
  }

  /** M20：滑到顶时向前拉更早一页历史（REST before_cursor），并保持当前阅读位置 */
  private async loadOlder(): Promise<void> {
    if (this.loadingOlder || !this.hasOlder || this.olderCursor.length === 0 || this.client === null) {
      return;
    }
    this.loadingOlder = true;
    const cursor = this.olderCursor;
    try {
      const pg = await this.client.messagesPage(this.sessionId, 200, cursor);
      if (pg.rows.length > 0) {
        const recs: Array<Record<string, Object>> = [];
        for (const m of pg.rows) {
          const rec: Record<string, Object> = {};
          rec['role'] = m.role;
          rec['text'] = m.text;
          rec['row_kind'] = m.rowKind;
          if (m.id !== undefined) {
            rec['id'] = m.id;
          }
          recs.push(rec);
        }
        const older = rowsFromResume(recs);
        if (older.length > 0) {
          const prevGroups = this.cachedGroups.length;
          this.rows = older.concat(this.rows);
          this.refreshBubbleGroups();
          const delta = this.cachedGroups.length - prevGroups;
          if (delta > 0) {
            // 保持阅读位置：把原来的首条分组重新对齐到视口顶部
            setTimeout(() => {
              this.scroller.scrollToIndex(delta, false, ScrollAlign.START);
            }, 0);
          }
        }
      }
      this.olderCursor = pg.nextCursor;
      this.hasOlder = pg.hasMore && pg.nextCursor.length > 0;
    } catch (e) {
      // 失败保留游标，下次滑到顶还能重试
    }
    this.loadingOlder = false;
  }

  /** M20b：轮次由别的客户端发起时，补拉服务端在已知最大 id 之后新增的行（通常是用户提问） */
  private async syncTailOnTurnStart(): Promise<void> {
    if (this.syncingTail || this.client === null) {
      return;
    }
    // 本机刚提交的轮次已经有本地用户气泡，不重复补拉
    if (Date.now() - this.ownSubmitAtMs < 10000) {
      return;
    }
    // M118：补拉与 message.start 有竞态——本函数在这里（同步，await 之前）记下插入位置，
    // 此时 message.start 的新助手行还没被 applyEvent 推进 rows；若不按此位置插入，
    // 用户行会被 concat 到新助手行后面 → 新一轮的回复文字写进上一轮的分组（两个回答粘成一个）
    const insertAt = this.rows.length;
    let maxKnown = 0;
    let knownCount = 0;
    for (const r of this.rows) {
      if (r.msgId !== undefined && r.msgId > 0) {
        knownCount++;
        if (r.msgId > maxKnown) {
          maxKnown = r.msgId;
        }
      }
    }
    if (knownCount === 0) {
      // 快照回退加载（无 id）时不补拉，避免重复
      return;
    }
    this.syncingTail = true;
    try {
      const pg = await this.client.messagesPage(this.sessionId, 20, '');
      const recs: Array<Record<string, Object>> = [];
      for (const m of pg.rows) {
        if (m.id === undefined || (m.id as number) <= maxKnown) {
          continue;
        }
        const rec: Record<string, Object> = {};
        rec['role'] = m.role;
        rec['text'] = m.text;
        rec['row_kind'] = m.rowKind;
        rec['id'] = m.id;
        recs.push(rec);
      }
      if (recs.length > 0) {
        const extra = rowsFromResume(recs);
        if (extra.length > 0) {
          // M118：插到本轮新助手行之前（insertAt 可能超出当前长度时钳到末尾）
          const at = insertAt <= this.rows.length ? insertAt : this.rows.length;
          this.rows = this.rows.slice(0, at).concat(extra).concat(this.rows.slice(at));
          this.refreshBubbleGroups();
          this.scrollToBottom();
        }
      }
    } catch (e) {
      // 补拉失败不影响流式显示
    }
    this.syncingTail = false;
  }

  /** M217：行指纹——静默校准拿到的新行与当前显示内容完全一致时，不重设 rows（否则整屏重建会闪一下） */
  private rowsSig(rows: Array<ChatRow>): string {
    let h = 0;
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      const s = r.kind + '|' + (r.msgId !== undefined ? r.msgId : 0) + '|' + (r.running ? 1 : 0) + '|' + r.text;
      for (let k = 0; k < s.length; k++) {
        h = (h * 31 + s.charCodeAt(k)) % 1000003;
      }
      h = (h * 31 + i) % 1000003;
    }
    return String(rows.length) + '-' + String(h);
  }

  /** M217：把 resume 拿到的行落到界面；silent 且内容未变则跳过（返回是否真的换了行） */
  private applyResumeRows(next: Array<ChatRow>, silent: boolean): boolean {
    if (silent && this.rowsSig(next) === this.rowsSig(this.rows)) {
      return false;
    }
    this.rows = next;
    this.refreshBubbleGroups();
    this.restoreMeta(this.rows);
    return true;
  }

  private async resumeSession(silent: boolean = false): Promise<void> {
    const g = getGateway();
    if (g === null || this.sessionId.length === 0) {
      return;
    }
    // M206：silent（已有快照首屏）时不清画面、不显示 loading/错误；后台静默校准
    if (!silent) {
      this.loading = true;
      this.errorText = '';
    }
    try {
      // M8批3 第 4 项：历史改走 REST（GET /api/sessions/{id}/messages，响应键 data，行含 role/content/timestamp）。
      // REST 失败不阻塞（降级用 WS resume 的 messages）。
      let restRows: Array<Record<string, Object>> = [];
      if (this.client !== null) {
        try {
          const pg = await this.client.messagesPage(this.sessionId, 200, '');
          const hist = pg.rows;
          this.olderCursor = pg.nextCursor;
          this.hasOlder = pg.hasMore && pg.nextCursor.length > 0;
          for (const m of hist) {
            const rec: Record<string, Object> = {};
            rec['role'] = m.role;
            rec['text'] = m.text;
            rec['row_kind'] = m.rowKind;
            if (m.id !== undefined) {
              rec['id'] = m.id;
            }
            restRows.push(rec);
          }
        } catch (e) {
          // REST 失败 → 留空，走 WS 快照
        }
      }
      if (restRows.length > 0) {
        this.applyResumeRows(rowsFromResume(restRows), silent);
      }
      // WS resume 仅取游标（last_sequence/replay_epoch）与运行态/模型信息；8s 超时，超时强制重连重试一次
      const attempt = async (): Promise<Record<string, Object>> => {
        const p: Record<string, Object> = {};
        p['session_id'] = this.sessionId;
        return await g.call('session.resume', p, 8000);
      };
      let snap: Record<string, Object>;
      try {
        snap = await attempt();
      } catch (e) {
        await g.forceReconnect();
        snap = await attempt();
      }
      if (restRows.length === 0) {
        const msgList = snap['messages'] as Array<Object>;
        const snapRows: Array<Record<string, Object>> = [];
        if (msgList !== undefined && msgList !== null) {
          for (const m of msgList) {
            snapRows.push(m as Record<string, Object>);
          }
        }
        this.applyResumeRows(rowsFromResume(snapRows), silent);
      }
      this.running = snap['running'] === true;
      // M119：中途打开一个正在运行的会话——历史行全是 running=false，末尾补一条进行中的助手占位行：
      // 否则思考与工具图标显示成 ✔、且随后到达的流式正文会被追加到上一条已完成的回复里（新回复不显示）
      if (this.running) {
        let lastAsst: ChatRow | null = null;
        for (let i = this.rows.length - 1; i >= 0; i--) {
          if (this.rows[i].kind === 'assistant') {
            lastAsst = this.rows[i];
            break;
          }
        }
        if (lastAsst === null || !lastAsst.running) {
          this.rows = this.rows.concat([
            { kind: 'assistant', text: '', running: true, collapsed: false, tag: '', ts: Date.now() } as ChatRow
          ]);
          this.refreshBubbleGroups();
        }
      }
      this.scrollToBottom();
      this.generation = typeof snap['execution_generation'] === 'number'
        ? snap['execution_generation'] as number : 0;
      this.revision = typeof snap['revision'] === 'number' ? snap['revision'] as number : 0;
      this.lastSequence = typeof snap['last_sequence'] === 'number'
        ? snap['last_sequence'] as number : 0;
      this.replayEpoch = typeof snap['replay_epoch'] === 'string'
        ? snap['replay_epoch'] as string : '';
      this.modelBusy = false;
      const info = snap['info'] as Record<string, Object>;
      if (info !== undefined && info !== null) {
        const t = info['title'];
        if (typeof t === 'string' && (t as string).length > 0) {
          this.title = t as string;
        }
        const m = info['model'];
        if (typeof m === 'string' && (m as string).length > 0) {
          this.modelLabel = m as string;
        }
        const pv = info['provider'];
        this.provider = typeof pv === 'string' ? pv as string : '';
        const re = info['reasoning_effort'];
        this.reasoningEffort = typeof re === 'string' ? re as string : '';
        // M137：会话信息里的审批模式（gateway session_local.py: info['approval_mode']）
        const am = info['approval_mode'];
        if (typeof am === 'string' && (am as string).length > 0) {
          this.approvalMode = am as string;
        }
      }
      // §8.1: prompts[] 里未答的审批/提问
      const prompts = snap['prompts'] as Array<Object>;
      if (prompts !== undefined && prompts !== null) {
        for (const pr of prompts) {
          const po = pr as Record<string, Object>;
          const kind = typeof po['kind'] === 'string' ? po['kind'] as string : '';
          if (kind === 'approval') {
            this.openApprovalFromPayload(po, '');
          } else if (kind === 'clarify') {
            this.openClarifyFromPayload(po, '');
          }
        }
      }
      // M142：子代理快照补齐（失败静默）
      await this.loadSubagentSnapshot(g);
      // M7批C 第 3 项：打开会话即清零未读（M63：水位改为最大原始行 id，见 markSeenNow）
      await this.markSeenNow();
    } catch (e) {
      const err = e as Error;
      if (!silent) {
        this.errorText = err.message.length > 0 ? err.message : '恢复会话失败';
      }
    } finally {
      this.loading = false;
      this.stateText = '';
      if (!silent) {
        this.jumpToBottomAfterLoad();
      }
      this.saveChatSnap(true);
    }
  }

  private async answerApproval(choice: string): Promise<void> {
    const g = getGateway();
    const a = this.approval;
    if (g === null || a === null) {
      return;
    }
    this.approval = null;
    try {
      if (a.legacyRequestId.length > 0) {
        // 旧线：结果帧 {choice}
        const result: Record<string, Object> = {};
        result['choice'] = choice;
        g.respondRequest(a.legacyRequestId, result);
      } else {
        const p: Record<string, Object> = {};
        p['session_id'] = this.sessionId;
        p['execution_generation'] = a.executionGeneration;
        p['prompt_id'] = a.promptId;
        p['choice'] = choice;
        await g.call('approval.respond', p, g.longTimeout());
      }
      cardApprovalSettled(a.promptId.length > 0 ? a.promptId : a.legacyRequestId);
    } catch (e) {
      promptAction.showToast({ message: '审批应答失败', duration: 2500 });
    }
  }

  /** C8：clarify 是否已有选中项 */
  private clarifyKey(qid: string, i: number): string {
    return qid + '|' + i;
  }

  /** 每道题都必须至少选一项（多选题多选，单选一题一项） */
  private clarifyHasSelection(): boolean {
    const c = this.clarify;
    if (c === null) {
      return false;
    }
    for (const q of c.questions) {
      let any = false;
      for (let i = 0; i < q.choices.length; i++) {
        if (this.clarifySelection.get(this.clarifyKey(q.qid, i)) === true) {
          any = true;
          break;
        }
      }
      if (!any) {
        return false;
      }
    }
    return c.questions.length > 0;
  }

  /** 取某题的答案串：多选回传 JSON 数组字符串（服务端按 JSON 解析），单选回原选项文本 */
  private clarifyAnswerOf(q: ClarifyQ): string {
    const picked: Array<string> = [];
    for (let i = 0; i < q.choices.length; i++) {
      if (this.clarifySelection.get(this.clarifyKey(q.qid, i)) === true) {
        picked.push(q.choices[i]);
      }
    }
    if (q.multiSelect) {
      return JSON.stringify(picked);
    }
    return picked.length > 0 ? picked[0] : '';
  }

  private async answerClarify(): Promise<void> {
    const g = getGateway();
    const c = this.clarify;
    if (g === null || c === null || !this.clarifyHasSelection()) {
      return;
    }
    try {
      if (c.legacyRequestId.length > 0) {
        // M112：server→client 请求线：answers 必须按 **qid** 做键（原来用题面做键，服务端过滤掉了 → 全部记未作答）
        const answers: Record<string, Object> = {};
        for (const q of c.questions) {
          answers[q.qid] = this.clarifyAnswerOf(q);
        }
        const result: Record<string, Object> = {};
        result['answers'] = answers;
        result['outcome'] = 'submitted';
        g.respondRequest(c.legacyRequestId, result);
      } else {
        // 事件线 §8.1：{session_id, execution_generation, prompt_id, answer}
        const p: Record<string, Object> = {};
        p['session_id'] = this.sessionId;
        p['execution_generation'] = c.executionGeneration;
        p['prompt_id'] = c.promptId;
        p['answer'] = this.clarifyAnswerOf(c.questions[0]);
        await g.call('clarify.respond', p, g.longTimeout());
      }
      cardClarifySettled(c.promptId.length > 0 ? c.promptId : c.legacyRequestId);
      this.clarify = null;
    } catch (e) {
      promptAction.showToast({ message: '提问应答失败，请重试', duration: 2500 });
    }
  }

  /** M113：meta 缓存键——按会话 + 回复正文哈希（历史接口不带 usage，重开会话用它还原） */
  private metaHash(text: string): string {
    const t = text.trim();
    let h = 2166136261;
    for (let i = 0; i < t.length; i++) {
      h = h ^ t.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    return (h >>> 0).toString(16) + '_' + t.length;
  }

  private async persistMeta(rows: Array<ChatRow>): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    let meta = '';
    let text = '';
    for (let i = rows.length - 1; i >= 0; i--) {
      if (rows[i].kind === 'assistant') {
        meta = rows[i].meta !== undefined ? rows[i].meta as string : '';
        text = rows[i].text;
        break;
      }
    }
    if (meta.length === 0 || text.trim().length === 0) {
      return;
    }
    try {
      const m: Record<string, string> = JSON.parse(await getChatMetaAll(this.ctx!)) as Record<string, string>;
      m[this.sessionId + '|' + this.metaHash(text)] = meta;
      const keys = Object.keys(m);
      let next: Record<string, string> = m;
      if (keys.length > 500) {
        next = {};
        for (let i = keys.length - 400; i < keys.length; i++) {
          next[keys[i]] = m[keys[i]];
        }
      }
      await setChatMetaAll(this.ctx!, JSON.stringify(next));
    } catch (e) {
      // 缓存失败不影响主流程
    }
  }

  private async restoreMeta(rows: Array<ChatRow>): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const m: Record<string, string> = JSON.parse(await getChatMetaAll(this.ctx!)) as Record<string, string>;
      let hit = false;
      for (const r of rows) {
        if (r.kind === 'assistant' && (r.meta === undefined || (r.meta as string).length === 0)) {
          const v = m[this.sessionId + '|' + this.metaHash(r.text)];
          if (v !== undefined) {
            r.meta = v;
            hit = true;
          }
        }
      }
      if (hit) {
        this.rows = rows.slice();
        this.refreshBubbleGroups();
      }
    } catch (e) {
      // 忽略
    }
  }

  // ── M131：模型选择器数据（照桌面端 model-catalog-menu.tsx） ──

  /** 'deepseek-flash' → 'Deepseek Flash'（展示名；id 原样保留用来 mutate） */
  private modelTitle(id: string): string {
    const parts = id.replace(/_/g, '-').split('-');
    const out: Array<string> = [];
    for (const p of parts) {
      if (p.length === 0) {
        continue;
      }
      const c = p.charAt(0);
      const up = c.toUpperCase();
      out.push(c === up ? p : up + p.substring(1));
    }
    return out.length > 0 ? out.join(' ') : id;
  }

  /** 该模型可选的思考档：能力声明优先，否则全套阶梯（不可关时去掉 none） */
  private effortListOf(opt: ModelOption): Array<string> {
    if (opt.efforts.length > 0) {
      return opt.efforts;
    }
    if (opt.canDisable) {
      return EFFORT_LEVELS;
    }
    return EFFORT_LEVELS.slice(1);
  }

  /** 提供商筛选 chip 列表：'' = 所有提供商（顺序按 payload） */
  private modelProvChips(): Array<string> {
    const out: Array<string> = [''];
    for (const o of this.modelOptions) {
      if (out.indexOf(o.providerName) < 0) {
        out.push(o.providerName);
      }
    }
    return out;
  }

  private modelMatch(o: ModelOption, q: string, pf: string): boolean {
    if (pf.length > 0 && o.providerName !== pf) {
      return false;
    }
    if (q.length === 0) {
      return true;
    }
    return o.model.toLowerCase().indexOf(q) >= 0 || o.providerName.toLowerCase().indexOf(q) >= 0
      || o.provider.toLowerCase().indexOf(q) >= 0;
  }

  private modelRows(): Array<ModelRow> {
    const out: Array<ModelRow> = [];
    const q = this.modelQuery.trim().toLowerCase();
    const pf = this.modelProvFilter;
    const names: Array<string> = [];
    for (const o of this.modelOptions) {
      if (this.modelMatch(o, q, pf) && this.isModelVisible(o) && names.indexOf(o.providerName) < 0) {
        names.push(o.providerName);
      }
    }
    for (const nm of names) {
      out.push({
        key: 'h|' + nm, kind: 'head', label: nm, badge1: '', badgeWarn: false, badge2: '', badge3: '',
        isCur: false, isEffCur: false, expandable: false, expanded: false, disabled: false, opt: null, eff: ''
      } as ModelRow);
      for (const o of this.modelOptions) {
        if (o.providerName !== nm || !this.modelMatch(o, q, pf) || !this.isModelVisible(o)) {
          continue;
        }
        const mk = o.provider + '/' + o.model;
        const exp = this.modelExpand === mk;
        const isCur = this.modelLabel.length > 0
          ? (o.model === this.modelLabel
            && (this.provider.length === 0 || this.provider === o.provider || this.provider === o.providerName))
          : o.current;
        const effTag = isCur && o.reasoning && this.reasoningEffort.length > 0 ? this.reasoningEffort.toUpperCase() : '';
        out.push({
          key: 'o|' + mk + '|' + (isCur ? 'c' : '-') + (exp ? '+' : '-') + (o.authed ? 'a' : 'n')
            + '|' + o.limited + (o.free ? 'f' : '-') + (o.fast ? 'q' : '-') + '|' + effTag,
          kind: 'opt',
          label: this.modelTitle(o.model),
          badge1: o.limited > 0 ? (o.limited === 1 ? '已限额' : '限额') : (o.free ? '免费' : ''),
          badgeWarn: o.limited > 0,
          badge2: o.fast ? '快速' : '',
          badge3: effTag,
          isCur: isCur,
          isEffCur: false,
          expandable: o.reasoning,
          expanded: exp,
          disabled: !o.authed || o.limited > 0,
          opt: o,
          eff: ''
        } as ModelRow);
        if (exp && o.reasoning) {
          for (const ef of this.effortListOf(o)) {
            const cur = isCur && ef === this.reasoningEffort;
            out.push({
              key: 'e|' + mk + '|' + ef + (cur ? '*' : '-'),
              kind: 'eff',
              label: EFFORT_LABELS.get(ef) !== undefined ? EFFORT_LABELS.get(ef) as string : ef,
              badge1: '', badgeWarn: false, badge2: '', badge3: '',
              isCur: false, isEffCur: cur, expandable: false, expanded: false, disabled: false,
              opt: o, eff: ef
            } as ModelRow);
          }
        }
      }
    }
    return out;
  }

  // ── M132：模型可见性（编辑模型面板：显示/隐藏哪些模型） ──

  private visKey(o: ModelOption): string {
    return o.provider + '::' + o.model;
  }

  private async loadModelVisible(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const raw = await getModelVisible(this.ctx!);
      if (raw.length === 0) {
        this.modelHasPref = false;
        this.modelVisible = [];
        return;
      }
      const arr = JSON.parse(raw) as Array<string>;
      const out: Array<string> = [];
      if (arr instanceof Array) {
        for (const k of arr) {
          if (typeof k === 'string') {
            out.push(k as string);
          }
        }
      }
      this.modelVisible = out;
      this.modelHasPref = true;
    } catch (e) {
      this.modelHasPref = false;
      this.modelVisible = [];
    }
  }

  private saveModelVisible(): void {
    if (this.ctx === null) {
      return;
    }
    setModelVisible(this.ctx!, this.modelHasPref ? JSON.stringify(this.modelVisible) : '');
  }

  /** 桌面端 defaultVisibleKeys：有 featured_models 只默认展示 featured，否则提供商前 50 */
  private isModelVisible(o: ModelOption): boolean {
    if (!this.modelHasPref) {
      return o.featuredCount > 0 ? o.featured : o.idxInProv < 50;
    }
    if (this.modelVisible.indexOf(o.provider + '::') >= 0) {
      return false;
    }
    return this.modelVisible.indexOf(this.visKey(o)) >= 0;
  }

  /** 物化当前生效集合为显式清单（首次改动时） */
  private materializeVisible(): Array<string> {
    if (this.modelHasPref) {
      return this.modelVisible.slice();
    }
    const arr: Array<string> = [];
    for (const x of this.modelOptions) {
      if (this.isModelVisible(x)) {
        arr.push(this.visKey(x));
      }
    }
    return arr;
  }

  private toggleModelVis(o: ModelOption): void {
    const arr = this.materializeVisible();
    const k = this.visKey(o);
    const i = arr.indexOf(k);
    if (i >= 0) {
      arr.splice(i, 1);
    } else {
      arr.push(k);
    }
    // M132：整家被关光时写 'slug::' 哨兵，否则默认规则会把它重新放开（桌面 emptyProviderSentinelKey）
    const prefix = o.provider + '::';
    const sentinel = prefix;
    let anyOn = false;
    for (const x of arr) {
      if (x.indexOf(prefix) === 0 && x.length > prefix.length) {
        anyOn = true;
        break;
      }
    }
    const si = arr.indexOf(sentinel);
    if (!anyOn) {
      if (si < 0) {
        arr.push(sentinel);
      }
    } else if (si >= 0) {
      arr.splice(si, 1);
    }
    this.modelVisible = arr;
    this.modelHasPref = true;
    this.saveModelVisible();
  }

  private setProvVis(o: ModelOption, on: boolean): void {
    const arr = this.materializeVisible();
    const prefix = o.provider + '::';
    const next: Array<string> = [];
    for (const x of arr) {
      if (x.indexOf(prefix) !== 0) {
        next.push(x);
      }
    }
    if (on) {
      for (const x of this.modelOptions) {
        if (x.provider === o.provider) {
          next.push(this.visKey(x));
        }
      }
    } else {
      next.push(prefix);
    }
    this.modelVisible = next;
    this.modelHasPref = true;
    this.saveModelVisible();
  }

  private resetModelVis(): void {
    this.modelHasPref = false;
    this.modelVisible = [];
    this.saveModelVisible();
    promptAction.showToast({ message: '已恢复默认显示', duration: 1600 });
  }

  private provAllVisible(o: ModelOption): boolean {
    let any = false;
    for (const x of this.modelOptions) {
      if (x.provider !== o.provider) {
        continue;
      }
      if (!this.isModelVisible(x)) {
        return false;
      }
      any = true;
    }
    return any;
  }

  /** 编辑模型面板行：提供商表头 + 模型开关 */
  private editRows(): Array<ModelRow> {
    const out: Array<ModelRow> = [];
    const q = this.modelQuery.trim().toLowerCase();
    const pf = this.modelProvFilter;
    const names: Array<string> = [];
    for (const o of this.modelOptions) {
      if (this.modelMatch(o, q, pf) && names.indexOf(o.providerName) < 0) {
        names.push(o.providerName);
      }
    }
    for (const nm of names) {
      let first: ModelOption | null = null;
      let total = 0;
      let on = 0;
      for (const o of this.modelOptions) {
        if (o.providerName !== nm || !this.modelMatch(o, q, pf)) {
          continue;
        }
        if (first === null) {
          first = o;
        }
        total++;
        if (this.isModelVisible(o)) {
          on++;
        }
      }
      if (first === null) {
        continue;
      }
      const allOn = on === total;
      out.push({
        key: 'eh|' + nm + '|' + on + '/' + total, kind: 'ehead', label: nm, badge1: '', badgeWarn: false,
        badge2: '', badge3: '', isCur: allOn, isEffCur: false, expandable: false, expanded: false,
        disabled: false, opt: first, eff: ''
      } as ModelRow);
      for (const o of this.modelOptions) {
        if (o.providerName !== nm || !this.modelMatch(o, q, pf)) {
          continue;
        }
        const v = this.isModelVisible(o);
        out.push({
          key: 'eo|' + this.visKey(o) + (v ? '1' : '0'), kind: 'eopt', label: this.modelTitle(o.model),
          badge1: o.free ? '免费' : '', badgeWarn: false, badge2: '', badge3: '', isCur: false,
          isEffCur: v, expandable: false, expanded: false, disabled: !o.authed, opt: o, eff: ''
        } as ModelRow);
      }
    }
    return out;
  }

  private async refreshModels(): Promise<void> {
    if (this.modelLoading || this.client === null) {
      return;
    }
    this.modelLoading = true;
    try {
      this.modelOptions = await this.client.modelOptions(true);
      promptAction.showToast({ message: '已刷新 ' + this.modelOptions.length + ' 个模型', duration: 1600 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '刷新失败: ' + err.message, duration: 2500 });
    } finally {
      this.modelLoading = false;
    }
  }

  private async openModelPicker(): Promise<void> {
    this.showModelPicker = true;
    this.modelQuery = '';
    this.modelProvFilter = '';
    this.modelExpand = '';
    this.modelEditing = false;
    await this.loadModelVisible();
    if (this.modelOptions.length === 0 && this.client !== null) {
      this.modelLoading = true;
      try {
        this.modelOptions = await this.client.modelOptions();
      } catch (e) {
        const err = e as Error;
        promptAction.showToast({ message: '模型列表获取失败: ' + err.message, duration: 3000 });
      } finally {
        this.modelLoading = false;
      }
    }
  }

  /** §8.5 canonical session.mutate：revision/generation 双 fence，revision 过期时刷新重试一次 */
  private async mutateSession(operation: string, payload: Record<string, Object>):
    Promise<Record<string, Object>> {
    const g = getGateway();
    if (g === null) {
      throw new Error('未连接');
    }
    const attempt = async (): Promise<Record<string, Object>> => {
      const p: Record<string, Object> = {};
      p['session_id'] = this.sessionId;
      p['request_id'] = util.generateRandomUUID(false);
      p['expected_revision'] = this.revision;
      p['expected_generation'] = this.generation;
      p['operation'] = operation;
      p['payload'] = payload;
      return await g.call('session.mutate', p);
    };
    try {
      return await attempt();
    } catch (e) {
      const err = e as Error;
      if (err.message.indexOf('revision_conflict') >= 0 || err.message.indexOf('stale_generation') >= 0) {
        await this.resumeSession();
        return await attempt();
      }
      throw new Error(err.message);
    }
  }

  /** mutate 收据统一处理：deferred=排队（下轮边界生效）；session_busy=置灰 */
  private applyPickReceipt(r: Record<string, Object>): boolean {
    if (typeof r['revision'] === 'number') {
      this.revision = r['revision'] as number;
    }
    const status = typeof r['status'] === 'string' ? r['status'] as string : '';
    if (status === 'deferred') {
      promptAction.showToast({ message: '本轮结束后生效', duration: 2500 });
      return true;
    }
    return false;
  }

  /** M131：effort 非空时切模型后顺带设思考档（模型行展开的档位子项点了就走这里） */
  private async pickModel(opt: ModelOption, effort: string = ''): Promise<void> {
    this.showModelPicker = false;
    this.modelExpand = '';
    if (this.modelBusy) {
      promptAction.showToast({ message: '会话忙碌，暂不可切换', duration: 2000 });
      return;
    }
    await this.doPickModel(opt, effort, '');
  }

  /**
   * M133：照桌面端 lib/guarded-model-switch.ts —— 网关的选择守卫（费用 / 数据策略 / 大上下文切换）
   * 先拒绝写入并回 {status:'confirmation_required', confirm:<token>, confirm_message, warnings}，
   * 客户端必须弹确认；用户点「仍然切换」时把同一个 confirm 令牌放进 payload 重发才生效。
   */
  private async doPickModel(opt: ModelOption, effort: string, token: string): Promise<void> {
    const payload: Record<string, Object> = {};
    payload['model'] = opt.model;
    payload['provider'] = opt.provider;
    if (token.length > 0) {
      payload['confirm'] = token;
    }
    try {
      const r = await this.mutateSession('model', payload);
      if (r['confirm_required'] === true && token.length === 0) {
        this.pendingModel = opt;
        this.pendingEffort = effort;
        this.pendingToken = typeof r['confirm'] === 'string' ? r['confirm'] as string : '';
        this.modelConfirmTitle = '切换到 ' + this.modelTitle(opt.model) + '？';
        const cm = typeof r['confirm_message'] === 'string' ? r['confirm_message'] as string : '';
        this.modelConfirmMsg = cm.length > 0 ? cm : '此模型切换需要确认。';
        this.modelConfirmVisible = true;
        return;
      }
      this.applyPickReceipt(r);
      this.modelLabel = opt.model;
      this.provider = opt.provider;
      setLastPick(opt.provider, opt.model, this.reasoningEffort);
      if (typeof r['status'] !== 'string' || (r['status'] as string) !== 'deferred') {
        promptAction.showToast({ message: '模型已切换: ' + opt.model + '，下一条消息开始生效', duration: 2500 });
      }
      if (effort.length > 0 && effort !== this.reasoningEffort) {
        const ep: Record<string, Object> = {};
        ep['effort'] = effort;
        try {
          const er = await this.mutateSession('reasoning', ep);
          this.applyPickReceipt(er);
          this.reasoningEffort = effort;
          setLastPick(opt.provider, opt.model, effort);
        } catch (ee) {
          const e2 = ee as Error;
          promptAction.showToast({ message: '思考档设置失败: ' + e2.message, duration: 2500 });
        }
      }
    } catch (e) {
      const err = e as Error;
      if (err.message.indexOf('session_busy') >= 0) {
        this.modelBusy = true;
        promptAction.showToast({ message: '会话忙碌，稍后重试', duration: 2500 });
      } else {
        promptAction.showToast({ message: '切换失败: ' + err.message, duration: 3000 });
      }
    }
  }

  private cancelModelSwitch(): void {
    this.modelConfirmVisible = false;
    this.pendingModel = null;
    this.pendingEffort = '';
    this.pendingToken = '';
    promptAction.showToast({ message: '已保留当前模型', duration: 1600 });
  }

  private async confirmModelSwitch(): Promise<void> {
    this.modelConfirmVisible = false;
    const o = this.pendingModel;
    const ef = this.pendingEffort;
    const tok = this.pendingToken;
    this.pendingModel = null;
    this.pendingEffort = '';
    this.pendingToken = '';
    if (o === null) {
      return;
    }
    await this.doPickModel(o, ef, tok);
  }

  /** M137：审批模式显示名（同桌面端 i18n approvalMode.manual/smart/off） */
  private approvalLabel(): string {
    if (this.approvalMode === 'manual') {
      return '手动';
    }
    if (this.approvalMode === 'off') {
      return '关闭';
    }
    return '智能';
  }

  private approvalLabelOf(mode: string): string {
    if (mode === 'manual') {
      return '手动';
    }
    if (mode === 'off') {
      return '关闭';
    }
    return '智能';
  }

  private approvalDesc(mode: string): string {
    if (mode === 'manual') {
      return '执行需要审批的操作前询问';
    }
    if (mode === 'off') {
      return '不显示审批提示，直接运行';
    }
    return '自动评估操作，并在需要时询问';
  }

  /** M137：切换审批模式——桌面端 approval-mode-menu 同一路径：RPC config.set approvals.mode（profile 级） */
  private async pickApproval(mode: string): Promise<void> {
    this.showApprovalPicker = false;
    const g = getGateway();
    if (g === null) {
      promptAction.showToast({ message: '未连接网关', duration: 2000 });
      return;
    }
    const prev = this.approvalMode;
    this.approvalMode = mode;
    const rec: Record<string, Object> = {};
    rec['key'] = 'approvals.mode';
    rec['value'] = mode;
    try {
      const res = await g.call('config.set', rec, 8000);
      const v = typeof res['value'] === 'string' ? res['value'] as string : mode;
      const norm = v === 'manual' ? 'manual' : (v === 'off' ? 'off' : 'smart');
      this.approvalMode = norm;
      promptAction.showToast({ message: '审批模式已设为「' + this.approvalLabel() + '」', duration: 2000 });
    } catch (e) {
      this.approvalMode = prev;
      const err = e as Error;
      promptAction.showToast({ message: '审批模式切换失败: ' + err.message, duration: 3000 });
    }
  }

  private async pickEffort(effort: string): Promise<void> {
    this.showEffortPicker = false;
    if (this.modelBusy) {
      promptAction.showToast({ message: '会话忙碌，暂不可切换', duration: 2000 });
      return;
    }
    // §8.5：reasoning payload 恰好 {"effort": X}；「关闭」发 "none"
    const payload: Record<string, Object> = {};
    payload['effort'] = effort;
    try {
      const r = await this.mutateSession('reasoning', payload);
      this.applyPickReceipt(r);
      this.reasoningEffort = effort;
      setLastPick(this.provider, this.modelLabel, effort);
      if (typeof r['status'] !== 'string' || (r['status'] as string) !== 'deferred') {
        promptAction.showToast({ message: '思考深度已设为 ' + EFFORT_LABELS.get(effort), duration: 2000 });
      }
    } catch (e) {
      const err = e as Error;
      if (err.message.indexOf('session_busy') >= 0) {
        this.modelBusy = true;
        promptAction.showToast({ message: '会话忙碌，稍后重试', duration: 2500 });
      } else {
        promptAction.showToast({ message: '设置失败: ' + err.message, duration: 3000 });
      }
    }
  }

  // M103：生成态看门狗——若因断流漏掉 turn 结束事件，running 会一直卡在 true（生成中 + 呼吸灯不灭）
  private lastEvtAt: number = 0;
  private runWatchTimer: number = -1;
  private runWatchMiss: number = 0;
  /** M194：本页是否在前台（后台回合结束不算已读，否则未读角标永远 0） */
  private pageVisible: boolean = false;

  private startRunWatch(): void {
    if (this.runWatchTimer >= 0) {
      return;
    }
    this.runWatchMiss = 0;
    this.runWatchTimer = setInterval(async () => {
      if (!this.running) {
        this.stopRunWatch();
        return;
      }
      if (Date.now() - this.lastEvtAt < 6000) {
        this.runWatchMiss = 0;
        return;
      }
      const live = await this.queryRunningLive();
      if (live === undefined) {
        // M194：断网/网关不可达时查询一直失败——原来直接 return，running 永远卡在 true（呼吸灯一直闪）。
        // 连续 3 次（约 6s）查不到就按「已停止」收态；重连后 rebuildAfterReconnect 会按 resume 快照校准回来。
        this.runWatchMiss++;
        if (this.runWatchMiss >= 3) {
          this.running = false;
        }
        return;
      }
      if (live) {
        this.runWatchMiss = 0;
      } else {
        this.runWatchMiss++;
        if (this.runWatchMiss >= 2) {
          this.running = false;   // 触发 onRunningChange → 收起生成中/呼吸灯 + markSeenNow
        }
      }
    }, 2000);
  }

  private stopRunWatch(): void {
    if (this.runWatchTimer >= 0) {
      clearInterval(this.runWatchTimer);
      this.runWatchTimer = -1;
    }
    this.runWatchMiss = 0;
  }

  /** 网关 session.list(live) 里本会话是否真在运行；undefined=查询失败 */
  private async queryRunningLive(): Promise<boolean | undefined> {
    const g = getGateway();
    if (g === null || this.sessionId.length === 0) {
      return undefined;
    }
    try {
      const p: Record<string, Object> = {};
      p['limit'] = 200;
      p['scope'] = 'live';
      p['include_hidden'] = false;
      const res = await g.call('session.list', p, 8000);
      const arr = res['sessions'] as Array<Object>;
      if (arr === undefined || arr === null) {
        return undefined;
      }
      for (const it of arr) {
        const o = it as Record<string, Object>;
        if (o['session_id'] === this.sessionId || o['id'] === this.sessionId) {
          return o['running'] === true;
        }
      }
      return false;
    } catch (e) {
      return undefined;
    }
  }

  /** M57：一轮结束即刷新已读水位；M124：生成中显隐延迟与呼吸灯已随顶栏指示器移除，只留轮次运行态监听 */
  private onRunningChange(): void {
    if (this.running) {
      this.startRunWatch();
    } else {
      this.stopRunWatch();
      // M194：只有本页在前台才把水位刷到最新——后台/别的页面里回合结束不能算「已读」，
      // 否则对话列表的未读角标永远是 0（页面还在路由栈里，onRunningChange 照样触发）
      if (this.pageVisible) {
        this.markSeenNow();
        // M206：回合结束消息落库有延迟，~900ms 后再校准一次水位，避免已读会话退出后冒 +1
        setTimeout(() => {
          if (this.pageVisible) {
            this.markSeenNow();
          }
        }, 900);
      }
    }
  }

  /** 离开会话页：后台保活任务由网关事件总线的回合态管，不在这里停（否则后台收不到完成通知） */
  aboutToDisappear(): void {
    this.pageVisible = false;
    // M206：退出前落快照（下次进来秒开）+ 再刷一次已读水位（避免回合结束瞬间 REST 未入库导致漏标）
    this.saveChatSnap(true);
    this.markSeenNow();
  }

  /** M57：把当前会话的已读水位刷到最新；M63：水位 = 服务端最新一页的最大原始行 id（会话页打开期间看到的消息都算已读） */
  private async markSeenNow(): Promise<void> {
    if (this.ctx === null || this.client === null || this.sessionId.length === 0) {
      return;
    }
    try {
      const pg = await this.client.messagesPage(this.sessionId, 20, '');
      let maxId = 0;
      for (const r of pg.rows) {
        if (r.id !== undefined && r.id > maxId) {
          maxId = r.id;
        }
      }
      // M206：本地行有 msgId 的也纳入（流式回合刚结束时 REST 可能还没返回最后一条）
      for (const r of this.rows) {
        if (r.msgId !== undefined && r.msgId > maxId) {
          maxId = r.msgId;
        }
      }
      if (maxId > 0) {
        await setSeenCount(this.ctx, this.sessionId, maxId);
      }
    } catch (e) {
      // 忽略：下次轮询/打开会话时再校准
    }
  }

  private effortDisplay(): string {
    if (this.reasoningEffort.length === 0) {
      return '默认';
    }
    const label = EFFORT_LABELS.get(this.reasoningEffort);
    return label !== undefined ? label : this.reasoningEffort;
  }

  // ── 批D：语义色快捷（深浅两套，随 @State dark） ──
  private cMain(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private cSub(): string {
    return this.dark ? '#99EBEEF5' : '#55606E';
  }

  private cChipText(): string {
    return this.dark ? '#B8BEC9' : '#4B5563';
  }

  private cChipBg(): string {
    return this.dark ? '#232936' : '#ECEFF3';
  }

  private cCard(): string {
    return this.dark ? '#1A1C22' : '#FFFFFF';
  }

  private cBorder(): string {
    return this.dark ? '#2E3340' : '#14182431';
  }

  private cAccent(): string {
    return AppTheme.accent();
  }

  private cInputBg(): string {
    return this.dark ? '#1D2230' : '#FFFFFF';
  }

  private cCodeBg(): string {
    return this.dark ? '#1F2937' : '#F3F4F6';
  }

  /** §1.7 语音输入：按住说话 → 松手把最终文本追加进输入框（不自动发送） */
  private async voiceStart(): Promise<void> {
    if (this.voiceDisabled || this.voiceListening) {
      return;
    }
    this.voicePartial = '';
    const ok = await this.voice.start(this.ctx!, (partial: string): void => {
      this.voicePartial = partial;
    }, (finalText: string): void => {
      this.voiceListening = false;
      this.voicePartial = '';
      // 追加进输入框，不自动发送；识别结果为空时 toast，不清空输入框
      this.inputText = this.inputText.length > 0 ? this.inputText + finalText : finalText;
    }, (message: string, fatal: boolean): void => {
      this.voiceListening = false;
      this.voicePartial = '';
      if (fatal) {
        this.voiceDisabled = true;
      }
      promptAction.showToast({ message: message, duration: 3000 });
    });
    this.voiceListening = ok;
    // M25：权限弹窗/引擎初始化期间就松手了 → 启动完成后立刻停止，避免录不停
    if (ok && !this.voicePressed) {
      this.voiceStop();
    }
  }

  private voiceStop(): void {
    this.voice.stop();
    this.voiceListening = false;
  }

  /** M205：输入框内麦克风按钮显隐——聚焦（或正在识别）且输入为空时显示；有文字后隐藏；长按说话浮层期间隐藏 */
  private inputMicVisible(): boolean {
    return (this.inputFocused || this.voiceListening) && this.inputText.length === 0 && !this.holdVoice;
  }

  /** M205：点输入框内麦克风 → 开始/结束语音转文字（复用 VoiceRecognizer；权限在此时才申请，合规） */
  private async toggleInlineVoice(): Promise<void> {
    if (this.voiceListening) {
      this.voiceStop();
      return;
    }
    if (this.voiceDisabled) {
      promptAction.showToast({ message: '语音不可用', duration: 1500 });
      return;
    }
    this.voicePartial = '';
    this.voiceCancel = false;
    const ok = await this.voice.start(this.ctx!, (partial: string): void => {
      this.voicePartial = partial;
    }, (finalText: string): void => {
      this.voiceListening = false;
      this.voicePartial = '';
      // 返回键退出录音时丢弃本轮转写结果，不往输入框里塞字
      if (this.voiceCancel) {
        this.voiceCancel = false;
        return;
      }
      if (finalText.length > 0) {
        this.inputText = this.inputText.length > 0 ? this.inputText + finalText : finalText;
      }
    }, (message: string, fatal: boolean): void => {
      this.voiceListening = false;
      this.voicePartial = '';
      if (fatal) {
        this.voiceDisabled = true;
      }
      promptAction.showToast({ message: message, duration: 3000 });
    });
    this.voiceListening = ok;
  }

  // ── M27：微信式按住说话 ──

  private screenWVp(): number {
    try {
      const d = display.getDefaultDisplaySync();
      return d.width / d.densityPixels;
    } catch (e) {
      return 360;
    }
  }

  /** 长按输入框满 450ms：直接开始识别并浮出「松开 发送 / 上滑 取消·编辑」面板 */
  private async beginHoldVoice(): Promise<void> {
    if (this.voiceDisabled) {
      promptAction.showToast({ message: '语音不可用', duration: 1500 });
      focusControl.requestFocus('chatInput');
      return;
    }
    if (this.voiceListening || this.holdVoice) {
      return;
    }
    this.holdText = '';
    this.holdRegion = 0;
    this.holdAction = '';
    this.holdPendingFinal = '';
    this.holdMuted = false;
    this.holdVoice = true;
    // 按住说话期间收起键盘（初始触摸可能已聚焦输入框）
    try {
      inputMethod.getController().stopInputSession();
    } catch (e) {
      // 忽略
    }
    const ok = await this.voice.start(this.ctx!, (partial: string): void => {
      this.holdText = partial;
    }, (finalText: string): void => {
      // M27c：识别器（VAD 静音判定）可能在手指还按着时就给 final —— 只记下来，等松手再发送/编辑
      if (this.holdAction.length === 0 && this.holdVoice) {
        this.holdPendingFinal = finalText;
        this.holdText = finalText;
        this.voiceListening = false;
        return;
      }
      this.onHoldFinal(finalText);
    }, (message: string, fatal: boolean): void => {
      // M27e：用户主动取消（左滑松手）后的引擎回调一律静默，不弹「未识别到语音内容」等提示
      if (this.holdMuted) {
        this.voiceListening = false;
        if (fatal) {
          this.voiceDisabled = true;
        }
        return;
      }
      // 按住期间若已拿到最终文本（如引擎结束上报 60s 上限），保持浮层等松手，不丢内容
      if (this.holdVoice && this.holdPendingFinal.length > 0) {
        this.voiceListening = false;
        return;
      }
      this.holdVoice = false;
      this.holdText = '';
      this.holdPendingFinal = '';
      this.voiceListening = false;
      this.holdAction = '';
      if (fatal) {
        this.voiceDisabled = true;
      }
      promptAction.showToast({ message: message, duration: 2500 });
    });
    this.voiceListening = ok;
    if (!ok) {
      this.holdVoice = false;
    }
    // 启动期间（权限弹窗等）用户已松手 → 立刻收尾
    if (ok && this.inputHoldFired === false) {
      this.finishHold();
    }
  }

  /** 松手：按当前指向区域收尾（0 发送 / 1 取消 / 2 转文字编辑） */
  private finishHold(): void {
    if (!this.holdVoice) {
      return;
    }
    this.holdAction = this.holdRegion === 1 ? 'cancel' : (this.holdRegion === 2 ? 'edit' : 'send');
    // M27e：左半边「取消」→ 立即静默收尾（不等识别器、不弹任何提示）
    if (this.holdAction === 'cancel') {
      this.holdMuted = true;
      if (this.voiceListening) {
        this.voiceStop();
      }
      this.holdVoice = false;
      this.holdAction = '';
      this.holdRegion = 0;
      this.holdText = '';
      this.holdPendingFinal = '';
      this.voiceListening = false;
      return;
    }
    // 按住期间已经拿到最终文本 → 直接用，不必等识别器
    if (this.holdPendingFinal.length > 0) {
      this.onHoldFinal(this.holdPendingFinal);
      return;
    }
    if (!this.voiceListening) {
      // 识别器已经结束（无 final），用现有 partial 收尾
      this.onHoldFinal(this.holdText);
      return;
    }
    this.voiceStop();
    // 兜底：识别器没回 final 时用当前 partial 收尾
    setTimeout(() => {
      if (this.holdVoice) {
        this.onHoldFinal(this.holdPendingFinal.length > 0 ? this.holdPendingFinal : this.holdText);
      }
    }, 1500);
  }

  private onHoldFinal(finalText: string): void {
    if (!this.holdVoice && this.holdAction.length === 0) {
      return;
    }
    const act = this.holdAction.length > 0 ? this.holdAction : 'send';
    this.holdVoice = false;
    this.holdAction = '';
    this.holdRegion = 0;
    this.holdText = '';
    this.holdPendingFinal = '';
    this.voiceListening = false;
    const t = finalText.trim();
    if (act === 'cancel') {
      return;
    }
    if (t.length === 0) {
      promptAction.showToast({ message: '没听清，请再说一次', duration: 1500 });
      return;
    }
    if (act === 'edit') {
      this.inputText = t;
      setTimeout(() => {
        focusControl.requestFocus('chatInput');
      }, 300);
      promptAction.showToast({ message: '已转文字，可编辑后发送', duration: 1500 });
      return;
    }
    // 默认：松开即把识别文字发送出去
    this.inputText = t;
    this.sendMessage();
  }

  // ── 批B 第 3 项：会话内搜索 ──

  /** 全部命中数（user/assistant/notice/error 行文本） */
  private countAllMatches(query: string): number {
    if (query.trim().length === 0) {
      return 0;
    }
    let n = 0;
    for (let i = 0; i < this.rows.length; i++) {
      n += countMatches(this.rows[i].text, query.trim());
    }
    return n;
  }

  /** 第 k 个命中的行号（0-based） */
  private rowOfMatch(k: number): number {
    let n = 0;
    for (let i = 0; i < this.rows.length; i++) {
      const c = countMatches(this.rows[i].text, this.searchQuery.trim());
      if (c > 0) {
        if (k < n + c) {
          return i;
        }
        n += c;
      }
    }
    return -1;
  }

  /** 行号 → 消息分组序号（scrollToIndex 目标） */
  private groupIndexOfRow(rowIdx: number): number {
    const groups = this.cachedGroups;
    for (let i = 0; i < groups.length; i++) {
      const g = groups[i];
      if (rowIdx >= g.startIdx && rowIdx < g.startIdx + g.rows.length) {
        return i;
      }
    }
    return -1;
  }

  private scrollToMatch(k: number): void {
    const row = this.rowOfMatch(k);
    if (row < 0) {
      return;
    }
    const gi = this.groupIndexOfRow(row);
    if (gi >= 0) {
      this.scroller.scrollToIndex(gi, true, ScrollAlign.START);
    }
  }

  private jumpMatch(dir: number): void {
    if (this.searchTotal <= 0) {
      return;
    }
    this.searchCur = (this.searchCur + dir + this.searchTotal) % this.searchTotal;
    this.scrollToMatch(this.searchCur);
  }

  // ── 批B 第 4 项：相册发图 ──

  private async pickImage(): Promise<void> {
    try {
      const picker = new photoAccessHelper.PhotoViewPicker();
      const opts = new photoAccessHelper.PhotoSelectOptions();
      opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      // M2xx：多选，连同已挂的最多 3 张
      const left = 3 - this.pendingImageUris.length;
      if (left <= 0) {
        promptAction.showToast({ message: '最多附带 3 张图片', duration: 2000 });
        return;
      }
      opts.maxSelectNumber = left;
      const res = await picker.select(opts);
      if (res.photoUris !== undefined && res.photoUris.length > 0) {
        const next = this.pendingImageUris.concat(res.photoUris.slice(0, left));
        this.pendingImageUris = next.slice(0, 3);
      }
    } catch (e) {
      promptAction.showToast({ message: '选择图片失败', duration: 2000 });
    }
  }

  /** 选中图片 → base64（发送时调用）：先缩到最长边 ≤1600 再 JPEG q80 编码，避免原图 5-10MB 超时/超限 */
  private async readImageBase64(uri: string): Promise<string> {
    const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const helper = new util.Base64Helper();
      try {
        const src = image.createImageSource(file.fd);
        const info = await src.getImageInfo();
        const w = info.size.width;
        const h = info.size.height;
        const maxSide = 1600;
        const scale = Math.max(w, h) > maxSide ? maxSide / Math.max(w, h) : 1;
        const dec: image.DecodingOptions = {
          desiredSize: { width: Math.round(w * scale), height: Math.round(h * scale) }
        };
        const pm = await src.createPixelMap(dec);
        const packer = image.createImagePacker();
        const packOpts: image.PackingOption = { format: 'image/jpeg', quality: 80 };
        const data = await packer.packToData(pm, packOpts);
        await packer.release();
        await pm.release();
        const u8 = new Uint8Array(data);
        if (u8.byteLength > 0) {
          return helper.encodeToStringSync(u8);
        }
      } catch (e) {
        // 解码失败回退原始读取
      }
      // 回退：原始字节
      const stat = fileIo.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fileIo.readSync(file.fd, buf);
      return helper.encodeToStringSync(new Uint8Array(buf));
    } finally {
      fileIo.closeSync(file);
    }
  }

  // ── M19：输入区增强（+ 菜单 / 全屏编辑 / 斜杠指令 / @ 文件引用） ──

  /** 拍照（CameraKit 系统相机，结果 URI 走同一 pendingImageUri 流程） */
  private async pickCamera(): Promise<void> {
    try {
      const ctx = this.ctx as common.UIAbilityContext;
      const profile: cameraPicker.PickerProfile = {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
      };
      const res = await cameraPicker.pick(ctx, [cameraPicker.PickerMediaType.PHOTO], profile);
      if (res.resultCode === 0 && res.resultUri !== undefined && res.resultUri.length > 0) {
        this.pendingImageUris = this.pendingImageUris.concat([res.resultUri]).slice(0, 3);
      }
    } catch (e) {
      promptAction.showToast({ message: '拍照不可用', duration: 2000 });
    }
  }

  /** 选择文件 → base64 → file.attach（网关暂存）→ 把 @file: 引用追加到输入框 */
  private async pickFile(): Promise<void> {
    try {
      const ctx = this.ctx as common.UIAbilityContext;
      const opt = new picker.DocumentSelectOptions();
      opt.maxSelectNumber = 1;
      const p = new picker.DocumentViewPicker(ctx);
      const uris = await p.select(opt);
      if (uris === undefined || uris.length === 0) {
        return;
      }
      const uri = uris[0];
      const f = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      let b64 = '';
      let name = 'file';
      try {
        const stat = fileIo.statSync(f.fd);
        if (stat.size > 8 * 1024 * 1024) {
          promptAction.showToast({ message: '文件超过 8MB，暂不支持', duration: 2500 });
          return;
        }
        const buf = new ArrayBuffer(stat.size);
        fileIo.readSync(f.fd, buf);
        const helper = new util.Base64Helper();
        b64 = helper.encodeToStringSync(new Uint8Array(buf));
        const last = uri.lastIndexOf('/');
        name = decodeURIComponent(uri.substring(last + 1));
        if (name.length === 0) {
          name = 'file';
        }
      } finally {
        fileIo.closeSync(f);
      }
      const g = getGateway();
      if (g === null) {
        return;
      }
      const req: Record<string, Object> = {};
      req['session_id'] = this.sessionId;
      req['data_url'] = 'data:application/octet-stream;base64,' + b64;
      req['name'] = name;
      const out = await g.call('file.attach', req);
      const refText = typeof out['ref_text'] === 'string' ? out['ref_text'] as string : '';
      if (refText.length > 0) {
        const sep = this.inputText.length > 0 && !this.inputText.endsWith(' ') && !this.inputText.endsWith('\n') ? ' ' : '';
        this.inputText = this.inputText + sep + refText + ' ';
        promptAction.showToast({ message: '已引用文件：' + name, duration: 2000 });
      } else {
        promptAction.showToast({ message: '文件附加失败', duration: 2000 });
      }
    } catch (e) {
      promptAction.showToast({ message: '选择文件失败', duration: 2000 });
    }
  }

  /** 输入变化 → 触发 / 指令面板 与 @ 文件引用面板（去抖 + 序号防乱序） */
  private onInputChanged(v: string): void {
    this.inputText = v;
    this.pickSeq++;
    const seq = this.pickSeq;
    this.showSlash = false;
    this.showAt = false;
    if (v.length === 0 || this.fullEdit) {
      this.slashItems = [];
      this.atItems = [];
      return;
    }
    const trimmed = v.replace(/\s+$/, '');
    const sp = Math.max(trimmed.lastIndexOf(' '), trimmed.lastIndexOf('\n'));
    const token = sp >= 0 ? trimmed.substring(sp + 1) : trimmed;
    if (token.startsWith('/') && token.indexOf(' ') < 0) {
      setTimeout(async (): Promise<void> => {
        if (seq !== this.pickSeq) {
          return;
        }
        const g = getGateway();
        if (g === null) {
          return;
        }
        try {
          const p: Record<string, Object> = {};
          p['session_id'] = this.sessionId;
          p['text'] = token;
          let items: Array<PickItem> = [];
          try {
            const out = await g.call('complete.slash', p, 8000);
            if (seq !== this.pickSeq) {
              return;
            }
            items = this.parsePickItems(out);
          } catch (e) {
            // 网关对会话内补全可能返回 storage_unavailable → 退回全局命令目录本地筛选
            items = await this.slashFromCatalog(g, token);
            if (seq !== this.pickSeq) {
              return;
            }
          }
          this.slashItems = this.fixSlashItems(items);
          this.showSlash = this.slashItems.length > 0;
        } catch (e) {
          const err = e as Error;
        }
      }, 100);
      return;
    }
    if (token.startsWith('@') && token.length >= 2) {
      setTimeout(async (): Promise<void> => {
        if (seq !== this.pickSeq) {
          return;
        }
        const g = getGateway();
        if (g === null) {
          return;
        }
        try {
          const p: Record<string, Object> = {};
          p['session_id'] = this.sessionId;
          p['word'] = token;
          const out = await g.call('complete.path', p, 8000);
          if (seq !== this.pickSeq) {
            return;
          }
          this.atItems = this.parsePickItems(out);
          this.showAt = this.atItems.length > 0;
        } catch (e) {
          // 静默忽略
        }
      }, 150);
    }
  }

  /**
   * M130：网关 complete.slash 的 item.text 是「/ 后面的命令名」（prompt_toolkit Completion 只替换 / 后面的词），
   * 直接写进输入框就变成普通文字（点 /new 插入 "new" 而不是 "/new"，发出去成了普通提问）。
   * 这里把 text/display 补回前导 /。
   */
  private fixSlashItems(items: Array<PickItem>): Array<PickItem> {
    const out: Array<PickItem> = [];
    for (const it of items) {
      let t = it.text;
      let d = it.display;
      if (t.length > 0 && !t.startsWith('/')) {
        t = '/' + t;
      }
      if (d.length > 0 && !d.startsWith('/')) {
        d = '/' + d;
      }
      out.push({ text: t, display: d, meta: it.meta } as PickItem);
    }
    return out;
  }

  /** 命令目录只需拉一次（commands.catalog 不含对会话的依赖，storage_unavailable 时可用） */
  private async slashFromCatalog(g: Gateway, token: string): Promise<Array<PickItem>> {
    if (this.slashCatalog === null) {
      const out = await g.call('commands.catalog', {} as Record<string, Object>, 15000);
      const list: Array<PickItem> = [];
      const pairs = out['pairs'] as Array<Array<Object>>;
      if (pairs !== undefined && pairs !== null) {
        for (const row of pairs) {
          if (row === undefined || row === null || row.length < 1) {
            continue;
          }
          let name = String(row[0]);
          if (name.length === 0) {
            continue;
          }
          if (!name.startsWith('/')) {
            name = '/' + name;
          }
          const desc = row.length > 1 && row[1] !== undefined && row[1] !== null ? String(row[1]) : '';
          list.push({ text: name, display: name, meta: desc } as PickItem);
        }
      }
      this.slashCatalog = list;
    }
    const q = token.toLowerCase();
    const prefix: Array<PickItem> = [];
    const sub: Array<PickItem> = [];
    for (const it of this.slashCatalog) {
      const low = it.text.toLowerCase();
      if (low.startsWith(q)) {
        prefix.push(it);
      } else if (low.indexOf(q) >= 0 || it.meta.toLowerCase().indexOf(q.substring(1)) >= 0) {
        if (q.length > 1) {
          sub.push(it);
        }
      }
      if (prefix.length + sub.length >= 20) {
        break;
      }
    }
    return prefix.concat(sub);
  }

  private parsePickItems(out: Record<string, Object>): Array<PickItem> {
    const arr: Array<PickItem> = [];
    const raw = out['items'] as Array<Object>;
    if (raw === undefined || raw === null) {
      return arr;
    }
    for (const it of raw) {
      const o = it as Record<string, Object>;
      const text = typeof o['text'] === 'string' ? o['text'] as string : '';
      if (text.length === 0) {
        continue;
      }
      const display = typeof o['display'] === 'string' ? o['display'] as string : text;
      const meta = typeof o['meta'] === 'string' ? o['meta'] as string : '';
      arr.push({ text: text, display: display, meta: meta } as PickItem);
    }
    return arr;
  }

  /** 点选补全项：替换当前 / 或 @ token */
  private applyPickItem(item: PickItem): void {
    const v = this.inputText;
    const trimmed = v.replace(/\s+$/, '');
    const sp = Math.max(trimmed.lastIndexOf(' '), trimmed.lastIndexOf('\n'));
    const prefix = sp >= 0 ? trimmed.substring(0, sp + 1) : '';
    this.inputText = prefix + item.text + ' ';
    this.showSlash = false;
    this.showAt = false;
    this.slashItems = [];
    this.atItems = [];
    this.pickSeq++;
  }

  /** 最后一个用户行下标（没有返回 -1） */
  private lastUserIndex(): number {
    for (let i = this.rows.length - 1; i >= 0; i--) {
      if (this.rows[i].kind === 'user') {
        return i;
      }
    }
    return -1;
  }

  /** 解析某用户行对应的服务端消息 id（内存里没有则查 REST 最近 50 条按文本匹配） */
  private async resolveUserId(idx: number): Promise<number> {
    if (idx < 0 || idx >= this.rows.length) {
      return 0;
    }
    const r = this.rows[idx];
    if (r.msgId !== undefined && r.msgId > 0) {
      return r.msgId;
    }
    if (this.client === null) {
      return 0;
    }
    try {
      const hist = await this.client.messages(this.sessionId, 50);
      const want = r.text.trim();
      for (let i = hist.length - 1; i >= 0; i--) {
        if (hist[i].role === 'user' && hist[i].text.trim() === want
          && hist[i].id !== undefined && (hist[i].id as number) > 0) {
          return hist[i].id as number;
        }
      }
    } catch (e) {
      // 忽略
    }
    return 0;
  }

  /** 重新回答：rewind 到最后一条用户消息，再按原文重新提交 */
  private async retryLastTurn(): Promise<void> {
    if (this.running) {
      promptAction.showToast({ message: '当前回复还在生成', duration: 1500 });
      return;
    }
    const idx = this.lastUserIndex();
    if (idx < 0) {
      promptAction.showToast({ message: '没有可重答的消息', duration: 1500 });
      return;
    }
    const text = this.rows[idx].text;
    const id = await this.resolveUserId(idx);
    if (id <= 0) {
      promptAction.showToast({ message: '找不到这条消息的 id，请重新进入会话后再试', duration: 2500 });
      return;
    }
    try {
      const pl: Record<string, Object> = {};
      pl['target_message_id'] = id;
      await this.mutateSession('rewind', pl);
      await this.resumeSession();
      if (text.length > 0 && !text.startsWith('/')) {
        this.inputText = text;
        this.pendingRewindId = 0;
        await this.sendMessage();
      }
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '重新回答失败: ' + err.message, duration: 2500 });
    }
  }

  /** 编辑后重发：把原消息放回输入框；下次发送前先 rewind 到该消息 */
  private async editUserTurn(startIdx: number): Promise<void> {
    if (startIdx < 0 || startIdx >= this.rows.length) {
      return;
    }
    const r = this.rows[startIdx];
    if (r.kind !== 'user') {
      return;
    }
    // M163c：先立刻回填输入框 + 提示，再解析消息 id（原来 await 网络查找在前，
    // 历史消息缺 msgId 时解析慢/失败会表现得像「点了没反应」）
    this.inputText = r.text;
    promptAction.showToast({ message: '修改后发送将替换这条消息', duration: 2200 });
    // M163d：同时把焦点给输入框（弹出键盘），反馈更明确
    try {
      focusControl.requestFocus('chatInput');
    } catch (ef) {
      // 忽略
    }
    if (r.msgId !== undefined && r.msgId > 0) {
      this.pendingRewindId = r.msgId;
      return;
    }
    const id = await this.resolveUserId(startIdx);
    this.pendingRewindId = id;
  }

  /** 从这里分叉：session.mutate branch {through_message_id} → 打开新对话 */
  private async forkAt(msgId: number): Promise<void> {
    try {
      const pl: Record<string, Object> = {};
      pl['through_message_id'] = msgId;
      const out = await this.mutateSession('branch', pl);
      const sid = typeof out['branched_session_id'] === 'string' ? out['branched_session_id'] as string : '';
      if (sid.length === 0) {
        promptAction.showToast({ message: '分叉失败：未返回新对话', duration: 2500 });
        return;
      }
      promptAction.showToast({ message: '已从这里分叉出新对话', duration: 1500 });
      const p: Record<string, Object> = {};
      p['sessionId'] = sid;
      p['title'] = this.title + ' · 分叉';
      router.pushUrl({ url: 'pages/ChatPage', params: p });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '分叉失败: ' + err.message, duration: 2500 });
    }
  }

  onPageHide(): void {
    // M57：离开会话页前再刷一次已读水位（中途离开时，已看到的消息不应算未读）
    this.pageVisible = false;
    this.markSeenNow();
    // 页面隐藏释放引擎，避免泄漏
    if (this.voiceListening) {
      this.voiceStop();
    }
    this.voice.shutdown();
    this.voiceDisabled = this.voice.disabled;
  }

  /** M7批C 第 6 项：拼纯文本（含双方角色与时间）→ 系统分享面板 */
  private async exportChat(): Promise<void> {
    if (this.rows.length === 0) {
      promptAction.showToast({ message: '没有可导出的内容', duration: 2000 });
      return;
    }
    const pad = (n: number): string => n < 10 ? '0' + n : '' + n;
    let out = '# ' + this.title + '\n';
    for (let i = 0; i < this.rows.length; i++) {
      const r = this.rows[i];
      if (r.kind !== 'user' && r.kind !== 'assistant') {
        continue;
      }
      let when = '';
      if (r.ts !== undefined && r.ts > 0) {
        const d = new Date(r.ts);
        when = '[' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' '
          + pad(d.getHours()) + ':' + pad(d.getMinutes()) + '] ';
      }
      const who = r.kind === 'user' ? '我' : 'Hermes';
      out += when + who + ': ' + r.text + '\n\n';
    }
    try {
      const data = new systemShare.SharedData({
        utd: 'general.plain-text', content: out
      });
      // 拉起系统分享面板（原来 getWant+startAbility 直跳会报「没有可用的打开方式」）
      const ctrl = new systemShare.ShareController(data);
      const uiCtx = this.ctx as common.UIAbilityContext;
      await ctrl.show(uiCtx, {
        previewMode: systemShare.SharePreviewMode.DEFAULT
      } as systemShare.ShareControllerOptions);
    } catch (e) {
      const err = e as Error;
      // 分享面板失败兜底：复制到剪贴板
      const data = pasteboard.createPlainTextData(out);
      pasteboard.getSystemPasteboard().setData(data, () => {
        promptAction.showToast({ message: '分享失败，已复制全文: ' + err.message, duration: 3000 });
      });
    }
  }

  /** §1.8 分组：相邻非 user 行归入一个助手玻璃背板；user 行单独成组 */
  private bubbleGroups(): Array<BubbleGroup> {
    const out: Array<BubbleGroup> = [];
    let cur: BubbleGroup | null = null;
    let lastUserKey = '';
    for (let i = 0; i < this.rows.length; i++) {
      const r = this.rows[i];
      if (r.kind === 'user') {
        cur = null;
        const rows1: Array<ChatRow> = [r];
        // 回合稳定键：优先用户消息 msgId（服务端持久化后不变），否则文本哈希+ts（流式中尚未入库时）
        let uk = '';
        if (r.msgId !== undefined && r.msgId > 0) {
          uk = 'm' + r.msgId;
        } else {
          let h = 0;
          const s = r.text.substring(0, 24);
          for (let j = 0; j < s.length; j++) {
            h = (h * 31 + s.charCodeAt(j)) % 1000003;
          }
          uk = 'u' + h + '-' + (r.ts !== undefined ? r.ts : 0);
        }
        lastUserKey = uk;
        const g: BubbleGroup = { isUser: true, rows: rows1, startIdx: i, running: false, turnKey: uk } as BubbleGroup;
        out.push(g);
      } else {
        if (cur === null) {
          cur = { isUser: false, rows: [], startIdx: i, running: false, turnKey: lastUserKey } as BubbleGroup;
          out.push(cur);
        }
        cur.rows.push(r);
        if (r.kind === 'assistant' && r.running) {
          cur.running = true;
        }
      }
    }
    return out;
  }

  private lastSnapAt: number = 0;

  /** M206：把当前会话快照写入内存缓存（供退出再进快速首屏）；force=true 忽略节流 */
  private saveChatSnap(force: boolean = false): void {
    if (this.sessionId.length === 0 || this.rows.length === 0) {
      return;
    }
    const now = Date.now();
    if (!force && now - this.lastSnapAt < 500) {
      return;
    }
    this.lastSnapAt = now;
    const copy: Array<ChatRow> = [];
    for (const r of this.rows) {
      copy.push({
        kind: r.kind, text: r.text, running: r.running, collapsed: r.collapsed,
        tag: r.tag, ts: r.ts, msgId: r.msgId
      } as ChatRow);
    }
    putChatSnap({
      sessionId: this.sessionId, rows: copy, title: this.title, modelLabel: this.modelLabel,
      provider: this.provider, reasoningEffort: this.reasoningEffort, approvalMode: this.approvalMode,
      generation: this.generation, revision: this.revision, lastSequence: this.lastSequence,
      replayEpoch: this.replayEpoch, ts: now
    } as ChatSnap);
  }

  /** M206：从内存快照恢复会话画面（行/元信息/游标），不触网
   *  M217：改为在 aboutToAppear 顶部同步内联（首帧前），此方法保留但不再调用会告警 → 删除 */

  /** C3：重算并缓存消息分组（避免 onScrollIndex 每帧重算） */
  private refreshBubbleGroups(): void {
    this.cachedGroups = this.bubbleGroups();
    this.syncTlWindow();
    this.saveChatSnap(false);
  }

  /**
   * M20b：分组键（内容稳定 + 带主题），不用 startIdx。
   * 之前键里含 startIdx/长度：分页前插/REST 重载后同一 key 对应了不同消息，
   * List 虚拟化复用旧项 → 气泡内容错位（出现「回复跑到提问上方」）；
   * 不含主题时切换深浅色后 ForEach 不重建 → 气泡留着旧配色（浅色底上的浅色字看不清）。
   */
  private groupKey(grp: BubbleGroup): string {
    const n = grp.rows.length;
    let a = '0';
    let b = '0';
    let h = 0;
    if (n > 0) {
      const r0 = grp.rows[0];
      const rN = grp.rows[n - 1];
      a = r0.msgId !== undefined && r0.msgId > 0 ? String(r0.msgId) : ('t' + r0.text.length);
      b = rN.msgId !== undefined && rN.msgId > 0 ? String(rN.msgId) : ('t' + rN.text.length);
      const sample = r0.text.substring(0, 16);
      for (let i = 0; i < sample.length; i++) {
        h = (h * 31 + sample.charCodeAt(i)) % 1000003;
      }
    }
    let col = '';
    for (let i = 0; i < n; i++) {
      col += grp.rows[i].collapsed ? '1' : '0';
    }
    return (grp.isUser ? 'u' : 'a') + '-' + a + '-' + b + '-' + n + '-' + h + '-' + col + '-'
      + (grp.running ? '1' : '0') + '-' + (this.dark ? 'D' : 'L') + this.fontScale;
  }

  private async sendMessage(): Promise<void> {
    if (this.loggedOut) {
      promptAction.showToast({ message: '已断开，请重新登录后再发送', duration: 2200 });
      return;
    }
    const g = getGateway();
    const text = this.inputText.trim();
    // 允许只发图片：有文字 或 有待发图片才继续
    if (g === null || (text.length === 0 && this.pendingImageUris.length === 0)) {
      return;
    }
    // C4：上一次发送未完成时忽略再次点击
    if (this.sendBusy) {
      return;
    }
    this.sendBusy = true;
    try {
    // M19：编辑后重发——先把该消息及其之后立即撤销（rewind），失败则不发送
    if (this.pendingRewindId > 0) {
      const rid = this.pendingRewindId;
      try {
        const pl: Record<string, Object> = {};
        pl['target_message_id'] = rid;
        await this.mutateSession('rewind', pl);
      } catch (e) {
        const err = e as Error;
        promptAction.showToast({ message: '替换原消息失败: ' + err.message, duration: 2500 });
        return;
      }
      this.pendingRewindId = 0;
      // 本地行同步裁掉原轮次
      let cut = -1;
      for (let i = this.rows.length - 1; i >= 0; i--) {
        if (this.rows[i].kind === 'user' && this.rows[i].msgId === rid) {
          cut = i;
          break;
        }
      }
      if (cut < 0) {
        cut = this.lastUserIndex();
      }
      if (cut >= 0) {
        this.rows = this.rows.slice(0, cut);
        this.refreshBubbleGroups();
      }
    }
    // 图片附件先挂（image.attach_bytes，params 照 protocol/rpc-methods.json）
    let attachedN = 0;
    for (const uri of this.pendingImageUris) {
      try {
        const b64 = await this.readImageBase64(uri);
        const ip: Record<string, Object> = {};
        ip['session_id'] = this.sessionId;
        ip['content_base64'] = b64;
        ip['filename'] = 'photo-' + Date.now().toString() + '-' + attachedN.toString() + '.jpg';
        ip['ext'] = 'jpg';
        const att = await g.call('image.attach_bytes', ip);
        if (att['attached'] === true) {
          attachedN++;
        } else {
          const msg = typeof att['message'] === 'string' ? att['message'] as string : '未知原因';
          promptAction.showToast({ message: '图片附加失败: ' + msg, duration: 3000 });
          break;
        }
      } catch (e) {
        const err = e as Error;
        promptAction.showToast({ message: '图片读取失败: ' + err.message + '，仅发送文本', duration: 3000 });
        break;
      }
    }
    if (attachedN > 0) {
      promptAction.showToast({ message: '已附加 ' + attachedN.toString() + ' 张图片', duration: 2000 });
    }
    this.pendingImageUris = [];
    this.inputText = '';
    this.followBottom = true;
    const shownText = text.length > 0 ? text : '[图片]';
    this.rows = this.rows.concat([{ kind: 'user', text: shownText, running: false, collapsed: false, tag: '', ts: Date.now() } as ChatRow]);
    this.refreshBubbleGroups();
    this.scrollToBottom();
    // M91：客户端本地命令（服务端本地会话对这些回 unsupported_command）：
    // /new(/reset) 新建会话、/resume(/sessions) 回会话列表、/clear(/redraw) 清空当前视图
    if (text.startsWith('/')) {
      const head = text.trim().slice(1).split(' ')[0].toLowerCase();
      if (head === 'new' || head === 'reset') {
        await this.cmdNewSession(g);
        return;
      }
      if (head === 'resume' || head === 'sessions') {
        router.back();
        return;
      }
      if (head === 'clear' || head === 'redraw') {
        this.rows = [];
        this.refreshBubbleGroups();
        promptAction.showToast({ message: '仅清空本地显示，会话记录仍在', duration: 2000 });
        return;
      }
    }
    // 斜杠命令走 slash.exec（服务端 _parse 收 {session_id, command}）
    if (text.startsWith('/')) {
      try {
        const cp: Record<string, Object> = {};
        cp['session_id'] = this.sessionId;
        cp['command'] = text;
        const out = await g.call('slash.exec', cp);
        let msg = '';
        if (typeof out['output'] === 'string') {
          msg = out['output'] as string;
        } else {
          msg = JSON.stringify(out);
        }
        this.rows = this.rows.concat([{ kind: 'notice', text: msg.length > 0 ? msg : '(无输出)',
          running: false, collapsed: false, tag: '' } as ChatRow]);
        this.refreshBubbleGroups();
        this.scrollToBottom();
      } catch (e) {
        const err = e as Error;
        this.rows = this.rows.concat([{ kind: 'error', text: '命令失败: ' + err.message,
          running: false, collapsed: false, tag: '' } as ChatRow]);
        this.refreshBubbleGroups();
      }
      return;
    }
    const p: Record<string, Object> = {};
    p['session_id'] = this.sessionId;
    p['text'] = text;
    // 服务端要求 submission_id（handler 必填）：唯一请求 id
    p['submission_id'] = 'harmony-' + Date.now().toString() + '-' + Math.floor(Math.random() * 100000).toString();
    p['queued'] = this.running;
    this.ownSubmitAtMs = Date.now();
    try {
      let subOut: Record<string, Object>;
      try {
        subOut = await g.call('prompt.submit', p, g.longTimeout());
      } catch (e0) {
        const m0 = (e0 as Error).message;
        // M195：服务端说「还没 resume（没订阅）」→ 补订阅后重发一次（submission_id 不变，服务端按它去重）
        if (m0.indexOf('resume required') >= 0 || m0.indexOf('subscription') >= 0 || m0.indexOf('permission_denied') >= 0) {
          await this.ensureSubscribed(g);
          subOut = await g.call('prompt.submit', p, g.longTimeout());
        } else {
          throw e0 as Error;
        }
      }
      // M163d：回执带本轮 execution_generation（排队中可能为 null），立刻记下，停止按钮才能匹配最新一代
      const subGen = subOut['execution_generation'];
      if (typeof subGen === 'number' && (subGen as number) > this.generation) {
        this.generation = subGen as number;
      }
      if (this.running) {
        promptAction.showToast({ message: '已加入队列，等当前回复结束', duration: 2000 });
      }
    } catch (e) {
      const err = e as Error;
      this.rows = this.rows.concat([{ kind: 'error', text: '发送失败: ' + err.message,
        running: false, collapsed: false, tag: '' } as ChatRow]);
      this.refreshBubbleGroups();
    }
    } finally {
      this.sendBusy = false;
    }
  }

  /** M91：/new 客户端新建会话并切过去（与列表页 + 号同参：source=gui + 上次胶囊模型/思考档） */
  private async cmdNewSession(g: Gateway): Promise<void> {
    try {
      const p: Record<string, Object> = {};
      p['source'] = 'gui';
      const lp = getLastPick();
      if (lp['model'].length > 0 && lp['provider'].length > 0) {
        p['model'] = lp['model'];
        p['provider'] = lp['provider'];
      }
      if (lp['effort'].length > 0 && lp['effort'] !== 'none') {
        p['reasoning'] = lp['effort'];
      }
      const snap = await g.call('session.create', p);
      const sid = typeof snap['session_id'] === 'string' ? snap['session_id'] as string : '';
      if (sid.length === 0) {
        throw new Error('未返回 session_id');
      }
      const info = snap['info'] as Record<string, Object>;
      let t = '新会话';
      if (info !== undefined && info !== null && typeof info['title'] === 'string') {
        t = info['title'] as string;
      }
      await replaceWithFade('pages/ChatPage', { sessionId: sid, title: t } as PageNavParams);
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '新建会话失败: ' + err.message, duration: 3000 });
    }
  }

  private async stopGeneration(): Promise<void> {
    const g = getGateway();
    if (g === null) {
      return;
    }
    try {
      await this.callInterrupt(g, this.generation);
      promptAction.showToast({ message: '已请求停止', duration: 1500 });
      return;
    } catch (e) {
      // M163d：手机上可能因 execution_generation 过期被服务端拒绝（stale_generation）——
      // 用 session.resume 快照刷新到最新一代后重试一次
      try {
        const sp: Record<string, Object> = {};
        sp['session_id'] = this.sessionId;
        const snap = await g.call('session.resume', sp, g.longTimeout());
        const gen = typeof snap['execution_generation'] === 'number' ? snap['execution_generation'] as number : 0;
        if (gen > 0) {
          this.generation = gen;
        }
        await this.callInterrupt(g, this.generation);
        promptAction.showToast({ message: '已请求停止', duration: 1500 });
      } catch (e2) {
        const err = e2 as Error;
        promptAction.showToast({ message: '停止失败: ' + err.message, duration: 2600 });
      }
    }
  }

  private async callInterrupt(g: Gateway, gen: number): Promise<void> {
    const p: Record<string, Object> = {};
    p['session_id'] = this.sessionId;
    p['execution_generation'] = gen;
    await g.call('session.interrupt', p);
  }

  /** M122：页面底色 + 透明度（#AARRGGBB） */
  private bgAlpha(a: string): string {
    const b = this.pageBg.startsWith('#') ? this.pageBg.substring(1) : this.pageBg;
    return '#' + a + b;
  }

  /** 全屏沉浸：状态栏避让（vp） */
  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  /** 手势条避让高度（vp），输入条延伸进底部安全区时补足 padding */
  private navInset(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }

  /** 键盘是否弹出（EntryAbility keyboardHeightChange 写入，StorageProp 驱动重排） */
  private kbOpen(): boolean {
    return this.kbHeight > 0;
  }

  /** M109：行高与字宽随字号缩放（原先写死 15/21，用户放大字号后折行与行号全错 → 高度多一行、光标跨行定位失败） */
  private inputLineH(): number {
    return Math.round(15 * this.fontScale * 1.32);
  }

  private inputCw(code: number): number {
    const fs = 15 * this.fontScale;
    return code > 255 ? fs : fs * 0.5;
  }

  private inputAvail(): number {
    const w = this.taW > 0 ? this.taW - 28 : (this.screenWVp() - 205);
    return Math.max(100, w);
  }

  /** M104/M109：输入框文字视觉行数（按实际 TextArea 宽与当前字号估算，1~4 行） */
  private inputLines(): number {
    const t = this.inputText;
    if (t.length === 0) {
      return 1;
    }
    const avail = this.inputAvail();
    let lines = 1;
    let w = 0;
    for (let i = 0; i < t.length; i++) {
      const code = t.charCodeAt(i);
      if (code === 10) {
        lines++;
        w = 0;
        continue;
      }
      const cw = this.inputCw(code);
      if (w + cw > avail) {
        lines++;
        w = cw;
      } else {
        w += cw;
      }
    }
    return lines > 4 ? 4 : lines;
  }

  /** M104/M109：TextArea 自身高度（单行 = 行高，每增一行 +行高，最多 4 行） */
  private inputTextH(): number {
    const lh = this.inputLineH();
    return lh + (this.inputLines() - 1) * lh;
  }

  /** M104：输入胶囊高度（上下各留 10，最小保持原 42） */
  private inputBoxH(): number {
    const h = this.inputTextH() + 20;
    return h < 42 ? 42 : h;
  }

  /** M14 §1.11-3：快捷指令磁贴（@Builder 按值传参但磁贴内容静态，点击预填 prompt） */
  @Builder
  quickTile(prompt: string, title: string, sub: string, icon: string, color: string) {
    Row({ space: 8 }) {
      Row() {
        if (icon === 'doc') {
          SymbolGlyph($r('sys.symbol.folder')).fontSize(14).fontColor(['#FFFFFF'])
        } else if (icon === 'bolt') {
          SymbolGlyph($r('sys.symbol.bolt')).fontSize(14).fontColor(['#FFFFFF'])
        } else if (icon === 'lightbulb') {
          SymbolGlyph($r('sys.symbol.lightbulb')).fontSize(14).fontColor(['#FFFFFF'])
        } else {
          SymbolGlyph($r('sys.symbol.ellipsis_bubble')).fontSize(14).fontColor(['#FFFFFF'])
        }
      }
      .width(30)
      .height(30)
      .justifyContent(FlexAlign.Center)
      .borderRadius(9)
      .backgroundColor(color)
      Column({ space: 1 }) {
        Text(title)
          .fontSize(13 * this.fontScale)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.cMain())
          .maxLines(1)
        Text(sub)
          .fontSize(10)
          .fontColor(this.cSub())
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .alignItems(VerticalAlign.Center)
    .layoutWeight(1)
    .padding({ left: 10, right: 8, top: 10, bottom: 10 })
    .borderRadius(18)
    .backgroundColor(this.cCard())
    .border({ width: 1, color: this.cBorder() })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.applyPrompt(prompt);
    })
  }

  /** M19：输入补全面板（/ 指令、@ 文件） */
  @Builder
  pickPanel(items: Array<PickItem>) {
    Column() {
      Column() {
        ForEach(items.slice(0, 6), (it: PickItem) => {
          Row({ space: 8 }) {
            Text(it.display)
              .fontSize(13.5 * this.fontScale)
              .fontColor(this.cMain())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (it.meta.length > 0) {
              Text(it.meta)
                .fontSize(11.5 * this.fontScale)
                .fontColor(this.cSub())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: '52%' })
            }
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.applyPickItem(it);
          })
        }, (it: PickItem) => it.text + '-' + it.meta)
      }
      .width('100%')
      .borderRadius(18)
      .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
      .border({ width: 1, color: this.cBorder() })
      .clip(true)
    }
    .width('100%')
    .constraintSize({ maxWidth: 640 })
    .padding({ left: 10, right: 10, bottom: 6 })
    .transition(TransitionEffect.OPACITY.animation({ duration: 240, curve: curves.springMotion(0.3, 0.9) }))
  }

  /** M19：＋ 菜单行 */
  @Builder
  plusRow(label: string, sub: string, sym: string, onTap: () => void) {
    Row({ space: 12 }) {
      Row() {
        if (sym === 'picture') {
          SymbolGlyph($r('sys.symbol.picture')).fontSize(20).fontColor([this.cMain()])
        } else if (sym === 'camera') {
          SymbolGlyph($r('sys.symbol.camera')).fontSize(20).fontColor([this.cMain()])
        } else {
          SymbolGlyph($r('sys.symbol.folder')).fontSize(20).fontColor([this.cMain()])
        }
      }
      .width(40)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .borderRadius(12)
      .backgroundColor(this.cChipBg())
      Column({ space: 2 }) {
        Text(label).fontSize(15 * this.fontScale).fontColor(this.cMain())
        Text(sub).fontSize(11.5 * this.fontScale).fontColor(this.cSub())
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .padding({ left: 10, right: 10, top: 10, bottom: 10 })
    .borderRadius(12)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      onTap();
    })
  }

  /** 输入区容器（输入条上方气泡：占位，避免布局跳动） */
  @Builder
  emptyBox() {
    Column()
  }

  /** M14：磁贴点击 → 预填 prompt（不直接发送） */
  private applyPrompt(prompt: string): void {
    this.inputText = prompt;
  }

  // ── M28：右侧消息时间线（刻度条，快速定位） ──

  private showTimeline(): void {
    if (this.tlHideTimer > 0) {
      clearTimeout(this.tlHideTimer);
      this.tlHideTimer = -1;
    }
    if (!this.tlVisible) {
      this.tlVisible = true;
    }
    // M217：去掉「一滑动就把全部更早历史补拉进来」（loadAllOlder）——它会把几十页历史前置插进列表并重排滚动，
    // 表现为「上滑一下直接跳到第一段对话」。时间线只按已加载的分组画刻度；更早历史仍由滑到顶 onReachStart → loadOlder 分页加载。
  }

  /** M101：循环补拉全部更早历史（供 minimap 完整长度；保持当前阅读位置由 loadOlder 处理）
   *  M217：不再自动调用（会致「上滑一下跳到第一段对话」），保留代码备将来手动触发 */
  private async loadAllOlder(): Promise<void> {
    if (this.fullHistLoading) {
      return;
    }
    this.fullHistLoading = true;
    try {
      let guard = 0;
      while (this.hasOlder && guard < 60) {
        const before = this.rows.length;
        await this.loadOlder();
        guard++;
        if (this.rows.length === before) {
          break;
        }
      }
    } finally {
      this.fullHistLoading = false;
      this.fullHistTried = false;
      this.refreshBubbleGroups();
    }
  }

  private scheduleHideTimeline(): void {
    if (this.tlHideTimer > 0) {
      clearTimeout(this.tlHideTimer);
    }
    this.tlHideTimer = setTimeout(() => {
      this.tlHideTimer = -1;
      this.tlVisible = false;
    }, 900);
  }

  /**
   * M128：照搬桌面端 Hermes 的 thread timeline（apps/desktop .../thread/timeline*.tsx）：
   * ① 条目=用户消息（每条一段，含预览文本，桌面用于 tooltip）；
   * ② 固定步距 0.4375rem → 手机取 7vp，刻度等距排开（不按权重、不按内容长度）；
   * ③ 整条滑轨高度 = min(条目数*步距, 可视区一半)，垂直居中（桌面 min(n*0.4375rem, 50%)）；
   * ④ 条目超出可视高度时只渲染窗口内的刻度，窗口跟随当前段（桌面虚拟滚动 + keepActiveInView）；
   * ⑤ 当前段 = 视口顶部及以上最后一条用户消息（跟随底部时=最后一段）；
   * ⑥ 刻度宽：基准 8vp，当前段 16vp，邻近按高斯曲线 exp(-d²/1.35) 衰减（>3 不生效）；
   * ⑦ 点刻度平滑滚到该段顶部（桌面 170ms ease-out + haptic）。
   */
  private tlTurnStarts(): Array<number> {
    const out: Array<number> = [];
    const g = this.cachedGroups;
    for (let i = 0; i < g.length; i++) {
      if (g[i].isUser) {
        out.push(i);
      }
    }
    if (out.length === 0 && g.length > 0) {
      out.push(0);
    }
    return out;
  }

  private tlPitch(): number {
    return 7;
  }

  /** 可视区内能放下的刻度数（滑轨最多占可视区一半） */
  private tlMaxN(): number {
    const padB = this.kbOpen() ? 8 : 80;
    const area = this.tlAreaH > 0 ? this.tlAreaH - padB : 560;
    let n = Math.floor(area * 0.5 / this.tlPitch());
    if (n < 4) {
      n = 4;
    }
    return n;
  }

  /** 当前段下标：跟随底部=最后一段；否则=视口顶部及以上最后一条用户消息 */
  private tlActiveIdx(starts: Array<number>): number {
    const m = starts.length;
    if (m <= 1) {
      return 0;
    }
    if (this.followBottom) {
      return m - 1;
    }
    let idx = 0;
    for (let k = 0; k < m; k++) {
      if (starts[k] <= this.visFirst) {
        idx = k;
      } else {
        break;
      }
    }
    return idx;
  }

  /** 桌面 timelineBarWidth：0.5rem + 0.5rem * exp(-d²/1.35)，|d|>3 为 0 */
  private tlBarWidth(d: number): number {
    const ad = Math.abs(d);
    if (ad > 3) {
      return 8;
    }
    return 8 + 8 * Math.exp(-(ad * ad) / 1.35);
  }

  /** 窗口跟随当前段：只在当前段跑出窗口时挪动（桌面 keepActiveInView） */
  private syncTlWindow(): void {
    const starts = this.tlTurnStarts();
    const m = starts.length;
    if (m === 0) {
      return;
    }
    const maxN = this.tlMaxN();
    if (m <= maxN) {
      if (this.tlWinStart !== 0) {
        this.tlWinStart = 0;
      }
      return;
    }
    const a = this.tlActiveIdx(starts);
    let s = this.tlWinStart;
    if (a < s) {
      s = a;
    }
    if (a >= s + maxN) {
      s = a - maxN + 1;
    }
    if (s < 0) {
      s = 0;
    }
    if (s > m - maxN) {
      s = m - maxN;
    }
    if (s !== this.tlWinStart) {
      this.tlWinStart = s;
    }
  }

  private tlWinOf(m: number): number {
    const maxN = this.tlMaxN();
    if (m <= maxN) {
      return 0;
    }
    let s = this.tlWinStart;
    if (s < 0) {
      s = 0;
    }
    if (s > m - maxN) {
      s = m - maxN;
    }
    return s;
  }

  private tlCountOf(m: number): number {
    const maxN = this.tlMaxN();
    return m <= maxN ? m : maxN;
  }

  private tlBarH(): number {
    const m = this.tlTurnStarts().length;
    if (m === 0) {
      return 0;
    }
    return this.tlCountOf(m) * this.tlPitch();
  }

  private timelineTicks(): Array<TimelineTick> {
    const starts = this.tlTurnStarts();
    const m = starts.length;
    const out: Array<TimelineTick> = [];
    if (m === 0) {
      return out;
    }
    const count = this.tlCountOf(m);
    const win = this.tlWinOf(m);
    const a = this.tlActiveIdx(starts);
    const pitch = this.tlPitch();
    for (let k = 0; k < count; k++) {
      const idx = win + k;
      const active = idx === a;
      const w = Math.round(this.tlBarWidth(idx - a));
      const y = Math.round(k * pitch + (pitch - 3) / 2);
      out.push({ key: 'tl-' + idx + '-' + w + (active ? 'A' : 'a'), y: y, w: w, active: active } as TimelineTick);
    }
    return out;
  }

  private onTimelineTouch(ev: TouchEvent): void {
    this.showTimeline();
    if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
      this.scheduleHideTimeline();
    }
    if (ev.type !== TouchType.Up) {
      return;
    }
    // M128：桌面是「点刻度跳到该段」，不做拖拽
    let y = -1;
    if (ev.changedTouches !== undefined && ev.changedTouches.length > 0) {
      y = ev.changedTouches[0].y;
    } else if (ev.touches !== undefined && ev.touches.length > 0) {
      y = ev.touches[0].y;
    }
    if (y < 0) {
      return;
    }
    const starts = this.tlTurnStarts();
    const m = starts.length;
    if (m === 0) {
      return;
    }
    const count = this.tlCountOf(m);
    const win = this.tlWinOf(m);
    let k = Math.floor(y / this.tlPitch());
    if (k < 0) {
      k = 0;
    }
    if (k > count - 1) {
      k = count - 1;
    }
    const gi = starts[win + k];
    if (gi !== undefined) {
      this.scroller.scrollToIndex(gi, true, ScrollAlign.START);
    }
  }

  @Builder
  timelineBar() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(this.timelineTicks(), (tk: TimelineTick) => {
        Row()
          .width(tk.w)
          .height(2)
          .borderRadius(1)
          .backgroundColor(tk.active ? this.cAccent() : this.cSub())
          .opacity(tk.active ? 1 : 0.65)
          .position({ x: 20 - tk.w, y: tk.y })
      }, (tk: TimelineTick) => tk.key)
    }
    .width(20)
    .height(this.tlBarH())
    .onTouch((ev: TouchEvent) => {
      this.onTimelineTouch(ev);
    })
  }

  /** M142：智能体面板（底部抽屉）——当前会话子代理派生树：实时状态 + 流式活动行 + 引导/停止 */
  @Builder
  agentsSheet() {
    Column() {
      Column() {
        Row() {
          Column().width(36).height(4).borderRadius(2)
            .backgroundColor(this.dark ? '#4B5563' : '#D1D5DB')
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 8, bottom: 2 })
        Row({ space: 8 }) {
          Text('智能体')
            .fontSize(16 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
          if (activeSubagentCount(this.subagents) > 0) {
            Text('运行中 ' + activeSubagentCount(this.subagents))
              .fontSize(11.5 * this.fontScale).fontColor(this.cAccent())
          }
          Row().layoutWeight(1)
          Row() {
            SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭').fontSize(18).fontColor([this.cSub()])
          }
          .width(36).height(36).justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.showAgents = false;
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.subagents.length === 0) {
          Column({ space: 6 }) {
            Text('暂无活跃子代理')
              .fontSize(14 * this.fontScale).fontColor(this.cMain())
            Text('当某个回合派发子任务时，子代理会在这里实时显示进度')
              .fontSize(12 * this.fontScale).fontColor(this.cSub()).textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ top: 30, bottom: 30 })
        } else {
          Scroll() {
            Column({ space: 6 }) {
              ForEach(flattenTree(this.subagents), (it: SubagentInfo) => {
                Column({ space: 6 }) {
                  Row({ space: 8 }) {
                    if (it.status === 'running' || it.status === 'queued') {
                      LoadingProgress().width(14).height(14).color(this.cAccent())
                    } else {
                      SymbolGlyph(it.status === 'completed' ? $r('sys.symbol.checkmark') : $r('sys.symbol.xmark'))
                        .fontSize(13).fontColor([this.agentStatusColor(it)])
                    }
                    Column({ space: 2 }) {
                      Text(it.goal.length > 0 ? it.goal : '子代理')
                        .fontSize(13.5 * this.fontScale).fontColor(this.cMain())
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                      Text(this.agentStatusText(it))
                        .fontSize(11 * this.fontScale).fontColor(this.cSub())
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                    }
                    .alignItems(HorizontalAlign.Start).layoutWeight(1)
                    SymbolGlyph(it.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                      .fontSize(13).fontColor([this.cSub()])
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.subagents = toggleExpanded(this.subagents, it.id);
                  })

                  if (it.expanded) {
                    Column({ space: 3 }) {
                      if (it.lines.length === 0) {
                        Text(it.status === 'queued' ? '排队中，等待开始…' : '等待活动…')
                          .fontSize(11.5 * this.fontScale).fontColor(this.cSub()).width('100%')
                      }
                      ForEach(it.lines, (ln: SubagentLine, li: number) => {
                        Text((ln.kind === 'tool' ? '▸ ' : (ln.kind === 'thinking' ? '… ' : (ln.kind === 'summary' ? '✓ ' : '· '))) + ln.text)
                          .fontSize(11.5 * this.fontScale)
                          .fontColor(ln.isError ? (this.dark ? '#F87171' : '#B42318') : (ln.kind === 'thinking' ? this.cSub() : this.cChipText()))
                          .width('100%')
                      }, (ln: SubagentLine, li: number) => it.id + '-' + li + '-' + ln.kind + '-' + ln.text)
                    }
                    .padding({ left: 22 })
                    .width('100%')
                    .alignItems(HorizontalAlign.Start)

                    if (it.status === 'running' || it.status === 'queued') {
                      if (this.steerFor === it.id) {
                        Row({ space: 6 }) {
                          TextInput({ text: this.steerText, placeholder: '给子代理的指令…' })
                            .fontSize(12.5 * this.fontScale)
                            .height(34)
                            .layoutWeight(1)
                            .borderRadius(10)
                            .backgroundColor(this.cCodeBg())
                            .fontColor(this.cMain())
                            .placeholderColor(this.cSub())
                            .onChange((v: string) => {
                              this.steerText = v;
                            })
                          Text('发送')
                            .fontSize(12.5 * this.fontScale).fontColor(this.cAccent())
                            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                            .onClick(() => {
                              this.steerSubagent(it.id);
                            })
                        }
                        .width('100%')
                        .padding({ left: 22 })
                        .alignItems(VerticalAlign.Center)
                      }
                      Row({ space: 8 }) {
                        Text('引导')
                          .fontSize(12 * this.fontScale).fontColor(this.cAccent())
                          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                          .borderRadius(8)
                          .backgroundColor(this.dark ? '#22333A' : '#E3F3F0')
                          .onClick(() => {
                            this.steerFor = this.steerFor === it.id ? '' : it.id;
                            this.steerText = '';
                          })
                        Text('停止')
                          .fontSize(12 * this.fontScale).fontColor(this.dark ? '#F87171' : '#B42318')
                          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                          .borderRadius(8)
                          .backgroundColor(this.dark ? '#2A1F24' : '#FDECEC')
                          .onClick(() => {
                            this.interruptSubagent(it.id);
                          })
                      }
                      .width('100%')
                      .padding({ left: 22 })
                    }
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .padding({ left: 10 + it.depth * 14, right: 10, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor(this.dark ? '#20263A' : '#F7F8FA')
                .width('100%')
              }, (it: SubagentInfo) => it.id + '|' + it.status + '|' + it.expanded
                + '|' + it.lines.length + '|' + (this.steerFor === it.id ? 's' : ''))
            }
            .width('100%')
          }
          .constraintSize({ maxHeight: 480 })
          .scrollBar(BarState.Off)
          .margin({ top: 6 })
        }
      }
      .padding({ left: 14, right: 14, top: 2, bottom: this.navInset() + 12 })
      .borderRadius({ topLeft: 20, topRight: 20 })
      .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
          .systemMaterial(VisualFx.popupMaterial())
      .width('100%')
      .constraintSize({ maxWidth: 640 })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#00000066')
    .justifyContent(FlexAlign.End)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.showAgents = false;
    })
    .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
  }

  pageTransition(): void {
    // M221：按华为「通用应用 UX 体验标准 2.1.5.1.1 层级转场」——左右位移、优先弹簧曲线、时长 ≥200ms：
    // push 新页整幅滑入（w→0）、旧页 -0.3w 视差；pop 当前页整幅滑回、下层页复位；全程不透明。
    // M222：时长 350→420（用户觉得偏快）；方向随页签位置（左侧页签自左滑入、右侧页签自右滑入）
    PageTransitionEnter({ type: RouteType.Push, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navEnterPushX() })
    PageTransitionExit({ type: RouteType.Push, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navExitPushX() })
    PageTransitionEnter({ type: RouteType.Pop, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navEnterPopX() })
    PageTransitionExit({ type: RouteType.Pop, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navExitPopX() })
  }

  /** 退出录音状态（松手后残留的语音模式/识别中）：不发送任何文字，只收尾 */
  private exitVoiceState(): void {
    this.voiceCancel = true;   // 丢弃识别器收尾时回调的 final 文本
    if (this.holdVoice) {
      this.holdAction = 'cancel';
      this.finishHold();
    }
    if (this.voiceListening) {
      this.voiceStop();
    }
    setTimeout(() => {
      this.voiceCancel = false;
    }, 1500);
    this.holdVoice = false;
    this.holdAction = '';
    this.holdRegion = 0;
    this.holdText = '';
    this.holdPendingFinal = '';
    this.voicePartial = '';
    this.voiceListening = false;
    this.voiceMode = false;
  }

  /** M226：返回统一出口——栈里没有上一页（如从通知直接冷启动进会话、栈被收敛成只剩本页）时
   *  回对话主页而不是退出 App */
  private goBackToList(): void {
    let len = 0;
    try {
      len = parseInt(router.getLength());
    } catch (e) {
      len = 0;
    }
    if (isNaN(len) || len <= 1) {
      replaceWithFade('pages/SessionsPage');
    } else {
      router.back();
    }
  }

  /** M217：系统返回键先关本页弹层（原来直接 pop 回会话列表、丢了当前会话位置） */
  onBackPress(): boolean {
    // 录音/语音录入态下按返回键：先退出录音状态，不退出会话
    if (this.voiceListening || this.holdVoice || this.voiceMode) {
      this.exitVoiceState();
      return true;
    }
    if (this.modelConfirmVisible) {
      this.modelConfirmVisible = false;
      return true;
    }
    if (this.showModelPicker) {
      this.showModelPicker = false;
      return true;
    }
    if (this.showEffortPicker) {
      this.showEffortPicker = false;
      return true;
    }
    if (this.showApprovalPicker) {
      this.showApprovalPicker = false;
      return true;
    }
    if (this.showPlusMenu) {
      this.showPlusMenu = false;
      return true;
    }
    if (this.showSlash) {
      this.showSlash = false;
      return true;
    }
    if (this.showAt) {
      this.showAt = false;
      return true;
    }
    if (this.showAgents) {
      this.showAgents = false;
      return true;
    }
    if (this.searchOpen) {
      this.searchOpen = false;
      return true;
    }
    if (this.fullEdit) {
      this.fullEdit = false;
      return true;
    }
    // M226：栈里只剩本页时返回键回对话主页，不退出 App
    let len = 0;
    try {
      len = parseInt(router.getLength());
    } catch (e) {
      len = 0;
    }
    if (isNaN(len) || len <= 1) {
      this.goBackToList();
      return true;
    }
    return false;
  }

  build() {
    Stack() {
      Column() {
        // 顶栏（对齐 dsh-go：无胶囊、无浮起，一条安静的栏）：‹ 返回 · 标题 + 模型/思考深度 · 状态 · 搜索 · 分享
        Stack({ alignContent: Alignment.TopEnd }) {
        Row() {
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(22)
              .fontColor([this.cMain()])
              .fontWeight(FontWeight.Medium)
          }
          .width(44)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .accessibilityText('返回')
          .accessibilityGroup(true)
          .onClick(() => {
            this.goBackToList();
          })
          Column({ space: 1 }) {
            Text(this.title)
              .fontSize(16 * this.fontScale)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 6 }) {
              // M137：模型名+箭头单独成可点区域（原来挂在整列 Column 上，会把档位/审批 chip 的点击一起吃掉）
              // M194：模型名限宽（原来只 flexShrink，长模型名会把右侧「思考深度 / 审批」挤出栏、压到搜索球上）
              Row({ space: 4 }) {
                Text(this.modelLabel.length > 0 ? this.modelLabel : '模型未设置')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 124 * this.fontScale })
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(9)
                  .fontColor([this.cSub()])
              }
              .alignItems(VerticalAlign.Center)
              .padding({ left: 2, right: 2, top: 2, bottom: 2 })
              .constraintSize({ maxWidth: 142 * this.fontScale })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.openModelPicker();
              })
              // M54：去掉中间「·」分隔点——模型与档位各自带下拉箭头，用间距区分即可
              // 思考深度：与模型名同行，右侧带下拉小箭头提示可点开浮层（M53）
              Row({ space: 1 }) {
                Text(this.effortDisplay())
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(9)
                  .fontColor([this.cSub()])
              }
              .alignItems(VerticalAlign.Center)
              .padding({ left: 4, right: 4, top: 2, bottom: 2 })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                if (!this.modelBusy) {
                  this.showEffortPicker = true;
                }
              })
              // M137：审批模式（手动 / 智能 / 关闭），档位旁边、带下拉箭头；同桌面端 approval-mode-menu
              Row({ space: 1 }) {
                Text(this.approvalLabel())
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.approvalMode === 'off' ? (this.dark ? '#FBBF24' : '#B45309') : this.cSub())
                  .maxLines(1)
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(9)
                  .fontColor([this.cSub()])
              }
              .alignItems(VerticalAlign.Center)
              .padding({ left: 4, right: 4, top: 2, bottom: 2 })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.showApprovalPicker = true;
              })
            }
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding({ left: 2, right: 6 })
          // M199：断网提示不再显示在顶栏标题右侧（改由消息区中心统一中文提示）
          // M124：顶栏「生成中」+ 呼吸灯去掉——正文前的三点脉冲已足够表达生成状态
          // 智能体（子代理）入口已从顶栏移走（原先压在模型/审批 chip 上）——见输入区上方细带
          // 会话内搜索入口
          Row() {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(21)
              .fontColor([this.cMain()])
              .fontWeight(FontWeight.Medium)
          }
          .width(44)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.searchOpen = !this.searchOpen;
            if (!this.searchOpen) {
              this.searchQuery = '';
            }
          })
          // 导出对话全文 → 系统分享面板
          Row() {
            SymbolGlyph($r('sys.symbol.share'))
              .fontSize(21)
              .fontColor([this.cMain()])
              .fontWeight(FontWeight.Medium)
          }
          .width(44)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.exportChat();
          })
        }
        .width('100%')
        // M148：窗口透明——栏底色按透明度/淡出叠 alpha，玻璃模式挂系统材质
        .backgroundColor(VisualFx.barBg(this.cCard()))
        // M77：顶栏自身延伸到状态栏下（沉浸式），玻璃材质与底色覆盖状态栏区域，不再出现色块分界
        .padding({ left: 4, right: 4, top: 6 + this.sysTop(), bottom: 6 })
        .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())
        // 流式生成粒子已移除（dsh-go：顶栏不挂循环装饰动画；生成态由「● 生成中」指示）
        }
        // 顶栏下沿封边：裁掉粒子越界 + 一条细分隔线，消息区在顶栏下明确起见
        .clip(true)
        .border({ width: { bottom: 1 }, color: this.cBorder() })

        // 搜索条：关键词 → 高亮 + 上下条跳转
        if (this.searchOpen) {
          Row({ space: 6 }) {
            TextInput({ text: this.searchQuery, placeholder: '会话内搜索…' })
              .fontSize(14 * this.fontScale)
              .height(34)
              .layoutWeight(1)
              .borderRadius(17)
              .backgroundColor(this.cCodeBg())
              .fontColor(this.cMain())
              .placeholderColor(this.cSub())
              .caretColor(this.cAccent())
              .onChange((v: string) => {
                this.searchQuery = v;
                this.searchCur = 0;
                this.searchTotal = this.countAllMatches(v);
                if (this.searchTotal > 0) {
                  this.scrollToMatch(0);
                }
              })
            Text(this.searchTotal > 0 ? (this.searchCur + 1) + '/' + this.searchTotal : '0/0')
              .fontSize(12)
              .fontColor(this.cSub())
            Row() {
              SymbolGlyph($r('sys.symbol.chevron_left')).accessibilityText('上一处')
                .fontSize(16).fontColor([this.cChipText()])
            }
            .height(40).justifyContent(FlexAlign.Center).padding({ left: 6, right: 6 })
            .opacity(this.searchTotal > 0 ? 1 : 0.4)
            .enabled(this.searchTotal > 0)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.jumpMatch(-1);
            })
            Row() {
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16).fontColor([this.cChipText()])
            }
            .height(40).justifyContent(FlexAlign.Center).padding({ left: 6, right: 6 })
            .opacity(this.searchTotal > 0 ? 1 : 0.4)
            .enabled(this.searchTotal > 0)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.jumpMatch(1);
            })
            Text('取消')
              .fontSize(14 * this.fontScale)
              .fontColor(this.cAccent())
              .padding({ left: 10, right: 4, top: 6, bottom: 6 })
              .onClick(() => {
                this.searchOpen = false;
                this.searchQuery = '';
                this.searchTotal = 0;
                this.searchCur = 0;
              })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          .backgroundColor(this.cCard())
          .transition(TransitionEffect.OPACITY.animation({ duration: 280, curve: curves.springMotion(0.32, 0.85) }))
        }

        // 消息流
        if (this.loading) {
          Column() {
            LoadingProgress().width(44).height(44)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.errorText.length > 0) {
          Column() {
            Text(friendlyNetMessage(this.errorText)).fontSize(14 * this.fontScale).fontColor(this.dark ? '#F87171' : '#B42318')
              .textAlign(TextAlign.Center).width('80%')
            Button('重试').margin({ top: 16 }).onClick(() => {
              this.livenessResume();
            })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Stack({ alignContent: Alignment.BottomEnd }) {
          // 空会话欢迎页：背景低速漂浮光点（Stack 顶层独立区域）
          if (this.rows.length === 0) {
            Stack() {
              Column({ space: 12 }) {
                Text('Hi, HERMES')
                  .fontSize(22 * this.fontScale)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.cMain())
                  .letterSpacing(1)
                Text('你的 AI 助手，就在手边')
                  .fontSize(12 * this.fontScale)
                  .fontColor(this.cSub())
                // M14 §1.11-3：快捷指令磁贴 2×2（点击预填 prompt，不直接发送）
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    this.quickTile('帮我总结今天的对话要点和待办事项', '总结今天', '输出要点与待办', 'doc', '#FF9500')
                    this.quickTile('检查当前设备的服务状态和磁盘占用', '设备状态', '服务健康巡检', 'bolt', '#34C759')
                  }
                  Row({ space: 8 }) {
                    this.quickTile('继续上次没做完的任务', '继续任务', '接着上次的进度', 'lightbulb', '#007AFF')
                    this.quickTile('帮我想一个新的选题', '新建会话', '头脑风暴选题', 'ellipsis_bubble', '#AF52DE')
                  }
                }
                .width('86%')
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
            }
            .width('100%')
            .height('100%')
          }
          if (this.rows.length > 0) {
          Stack({ alignContent: Alignment.Top }) {
          Row() {
          List({ space: 14, scroller: this.scroller }) {
            // M15 §1.12：统一分组渲染（助手平铺 / 用户 accent 圆角条）
              ForEach(this.cachedGroups, (grp: BubbleGroup, gi: number) => {
                ListItem() {
                  MessageBubble({
                    group: grp,
                    hlQuery: (this.searchOpen && this.searchQuery.trim().length > 0) ? this.searchQuery.trim() : '',
                    dark: this.dark,
                    fontScale: this.fontScale,
                    userBg: this.userBubbleBg,
                    userFg: this.userBubbleFg,
                    accent: this.cAccent(),
                    bubbleOn: this.bubbleOn,
                    bubbleUser: this.bubbleUser,
                    bubbleAssistant: this.bubbleAssistant,
                    bubbleBadges: this.bubbleBadges,
                    onToggleCollapse: (idx: number): void => {
                      const r2 = this.rows[idx];
                      r2.collapsed = !r2.collapsed;
                      this.rows = this.rows.slice();
                      this.refreshBubbleGroups();
                    },
                    canRetry: gi === this.cachedGroups.length - 1 && !grp.isUser && !this.running && this.rows.length > 0,
                    onRetry: (): void => {
                      this.retryLastTurn();
                    },
                    onFork: (msgId: number): void => {
                      this.forkAt(msgId);
                    },
                    onEditUser: (startIdx: number): void => {
                      this.editUserTurn(startIdx);
                    }
                  })
                }
              }, (grp: BubbleGroup, gi: number) => this.groupKey(grp) + (gi === this.cachedGroups.length - 1 ? '-L' : '')
                + (gi === this.cachedGroups.length - 1 && this.rows.length > 0 ? '-R' : '')
                + (this.searchOpen ? '|s:' + this.searchQuery.trim() : ''))
            }
          .width('100%')
          .height('100%')
          .padding({ left: 12, right: 20, top: 10, bottom: 4 })
          .edgeEffect(EdgeEffect.Spring)
          .scrollBar(BarState.Off)
          .onReachStart(() => {
            // M20：滑到最上方 → 向服务端拉更早一页历史
            if (this.loading || this.bootBottomPending) {
              return;
            }
            this.loadOlder();
          })
          .onTouch((ev: TouchEvent) => {
            if (ev.type === TouchType.Down) {
              this.touchActive = true;
              this.touchAtMs = Date.now();
            } else if (ev.type === TouchType.Move) {
              this.touchAtMs = Date.now();
              this.showTimeline();
            } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
              if (this.touchActive && this.tlVisible) {
                this.scheduleHideTimeline();
              }
              this.touchActive = false;
              this.touchAtMs = Date.now();
            }
          })
          .onScrollIndex((first: number, last: number) => {
            // M28：记录当前可视区间（时间线高亮用）——首屏落底阶段也要记
            if (first >= 0 && last >= 0) {
              this.visFirst = first;
              this.visLast = last;
              this.syncTlWindow();
            }
            // M210：跟随底部判定改到 onDidScroll（按像素 isAtEnd），此处只管时间线高亮
          })
          // M210：用户拖动/惯性滚动时按真实像素位置更新是否跟随底部：
          // 旧实现用 onScrollIndex(last>=count-1) + 800ms 触摸窗口，长消息内上滑时 last 不变、
          // 或被流式小事件/静默校准前的状态污染，followBottom 仍为 true → 下一刻 scrollEdge(Bottom) 地把回看历史的人拽回底部
          .onDidScroll((scrollOffset: number, scrollState: ScrollState) => {
            if (this.bootBottomPending) {
              return;
            }
            if (scrollState !== ScrollState.Scroll && scrollState !== ScrollState.Fling) {
              return; // 仅响应用户拖动/惯性；程序化 scrollEdge/scrollTo 的滚动不改变跟随态
            }
            const atBottom = this.scroller.isAtEnd();
            this.followBottom = atBottom;
            if (atBottom) {
              this.unreadCount = 0;
              this.showScrollBtn = false;
            } else {
              this.showScrollBtn = true;
            }
          })
          .constraintSize({ maxWidth: 640 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          // M122：顶部渐隐——列表滚到半截字高时，顶边斜切出的「一小截残缺行」淡入页面底色，不再突兀
          // M2xx：常显——顶栏底沿与消息区之间始终一层 pageBg 渐变过渡（此前仅滚过首条后才出现，
          //       停在顶部时顶栏封边/半透明栏底直接接消息区，看起来是一条白条）
          Row()
            .width('100%')
            .constraintSize({ maxWidth: 640 })
            .height(46)
            .linearGradient({
              direction: GradientDirection.Bottom,
              colors: [[this.bgAlpha('FF'), 0], [this.bgAlpha('FF'), 0.3], [this.bgAlpha('00'), 1]]
            })
            .hitTestBehavior(HitTestMode.None)
          }
          }
          // 右下角悬浮「↓ 到底部」按钮
          if (this.showScrollBtn) {
            Stack() {
              if (this.unreadCount > 0) {
                Text(String(this.unreadCount))
                  .fontSize(10)
                  .fontColor('#FFFFFF')
                  .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                  .borderRadius(8)
                  .backgroundColor('#DC2626')
                  .offset({ x: 18, y: -14 })
              }
              SymbolGlyph($r('sys.symbol.arrow_down'))
                .fontSize(20)
                .fontColor([this.cMain()])
                .fontWeight(FontWeight.Medium)
            }
            .width(44)
            .height(44)
            .borderRadius(22)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .shadow({ radius: 6, color: this.dark ? '#00000055' : '#00000022', offsetY: 2 })
            .margin({ right: 14, bottom: 14 })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.followBottom = true;
              this.unreadCount = 0;
              this.showScrollBtn = false;
              this.scroller.scrollEdge(Edge.Bottom);
            })
          }
          }
          .width('100%')
          .layoutWeight(1)
        }

        // 审批卡（§8.1，白底蓝主钮——§1.8 不改玻璃风；批D 深色化）
        if (this.approval !== null) {
          ApprovalCard({
            approval: this.approval,
            dark: this.dark,
            fontScale: this.fontScale,
            onAnswer: (choice: string): void => {
              this.answerApproval(choice);
            }
          })
        }

        // 提问卡（M112：支持批量多题，逐题渲染；选中即时刷新可提交态）
        if (this.clarify !== null) {
          Column() {
            Row() {
              Text('助手提问')
                .fontSize(14 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                .layoutWeight(1)
              Button('关闭')
                .fontSize(12 * this.fontScale).height(26).padding({ left: 10, right: 10 })
                .backgroundColor(this.dark ? '#2E3340' : '#EEF1F5')
                .fontColor(this.dark ? '#B8BEC9' : '#55606E')
                .borderRadius(13)
                .onClick(() => {
                  if (this.clarify !== null) {
                    cardClarifySettled(this.clarify!.promptId.length > 0 ? this.clarify!.promptId : this.clarify!.legacyRequestId);
                  }
                  this.clarify = null;
                  this.clarifySelection = new Map();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            ForEach(this.clarify!.questions, (q: ClarifyQ, qi: number) => {
              Column() {
                if (qi > 0) {
                  Text('问题 ' + (qi + 1))
                    .fontSize(14 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                Text(q.question).fontSize(13 * this.fontScale)
                  .fontColor(this.dark ? '#D1D5DB' : '#374151').margin({ top: 4 })
                ForEach(q.choices, (c: string, i: number) => {
                  Row() {
                    Checkbox({ name: this.clarifyKey(q.qid, i) })
                      .select(this.clarifySelection.get(this.clarifyKey(q.qid, i)) === true)
                      .selectedColor(this.cAccent())
                      .unselectedColor(this.dark ? '#A9BCE3' : '#8497B5')
                      .mark(this.clarifySelection.get(this.clarifyKey(q.qid, i)) === true ? {
                        strokeColor: '#FFFFFF',
                        size: 14 * this.fontScale,
                        strokeWidth: 2.2
                      } : null)
                      .width(18 * this.fontScale)
                      .height(18 * this.fontScale)
                      .onChange((v: boolean) => {
                        const m: Map<string, boolean> = new Map(this.clarifySelection);
                        if (!q.multiSelect) {
                          for (let k = 0; k < q.choices.length; k++) {
                            m.set(this.clarifyKey(q.qid, k), false);
                          }
                        }
                        m.set(this.clarifyKey(q.qid, i), v);
                        this.clarifySelection = m;
                      })
                    Text(c).fontSize(13 * this.fontScale).fontColor(this.dark ? '#D1D5DB' : '#374151')
                      .lineHeight(18 * this.fontScale)
                      .layoutWeight(1)
                      .margin({ left: 6 })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)
                  .margin({ top: 6 })
                }, (c: string) => c)
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .margin({ top: qi === 0 ? 0 : 10 })
            }, (q: ClarifyQ) => q.qid)
            Button('提交')
              .fontSize(14 * this.fontScale).height(36).width('100%').margin({ top: 10 })
              .backgroundColor(this.cAccent())
              .fontColor(this.onAccentColor)
              .enabled(this.clarifyHasSelection())
              .opacity(this.clarifyHasSelection() ? 1 : 0.5)
              .onClick(() => {
                this.answerClarify();
              })
          }
          .padding(12)
          .borderRadius(12)
          .backgroundColor(VisualFx.barBg(this.cCard()))
          .border({ width: 1, color: this.cBorder() })
          .width('94%')
          .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())
          .margin({ bottom: 6 })
          .transition(TransitionEffect.OPACITY.animation({ duration: 300, curve: curves.springMotion(0.32, 0.85) }))
        }

        // 子智能体入口（从顶栏挪到这里，不再和标题/模型/审批 chip 重叠）：有子代理时在输入条上方显示一条细带
        if (this.subagents.length > 0) {
          Row() {
            Row({ space: 5 }) {
              if (activeSubagentCount(this.subagents) > 0) {
                LoadingProgress().width(12).height(12).color(this.cAccent())
                Text('智能体运行中 ' + activeSubagentCount(this.subagents))
                  .fontSize(12)
                  .fontColor(this.cAccent())
              } else {
                Text('智能体 ' + this.subagents.length + ' 个 · 已结束')
                  .fontSize(12)
                  .fontColor(this.cAccent())
              }
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(12)
                .fontColor([this.cAccent()])
            }
            .height(28)
            .padding({ left: 10, right: 6 })
            .borderRadius(14)
            .backgroundColor(this.cChipBg())
            .alignItems(VerticalAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.showAgents = true;
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
          .padding({ left: 14, right: 14, bottom: 6 })
        }
        // 上架合规：AI 生成内容显式标识已挪到输入条下方（M194，见 build 末尾），此处不再占位
        // 输入条
        // 实时转写（识别中，显示在输入条上方；M27 按住说话已有浮层，不再重复显示这行）
        if (this.voiceListening && !this.holdVoice) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.mic_fill'))
              .fontSize(14).fontColor([this.cAccent()])
            Text(this.voicePartial.length > 0 ? this.voicePartial : '正在聆听…')
              .fontSize(13)
              .fontColor(this.cAccent())
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
          .padding({ left: 14, right: 14, top: 4 })
        }
        // 待发图片缩略图（最多 3 张，发送前可移除）
        if (this.pendingImageUris.length > 0) {
          Row({ space: 8 }) {
            ForEach(this.pendingImageUris, (uri: string, idx: number) => {
              Stack() {
                Image(uri)
                  .width(60)
                  .height(60)
                  .borderRadius(8)
                  .objectFit(ImageFit.Cover)
                Text('×')
                  .fontSize(16)
                  .fontColor('#FFFFFF')
                  .width(28)
                  .height(28)
                  .textAlign(TextAlign.Center)
                  .borderRadius(18)
                  .backgroundColor('#DC2626')
                  .offset({ x: 26, y: -26 })
                  .onClick(() => {
                    const next: Array<string> = [];
                    for (let k = 0; k < this.pendingImageUris.length; k++) {
                      if (k !== idx) {
                        next.push(this.pendingImageUris[k]);
                      }
                    }
                    this.pendingImageUris = next;
                  })
              }
            }, (uri: string) => uri)
            Text(this.pendingImageUris.length >= 3 ? '3/3 张' : '图片将随下一条消息发送')
              .fontSize(12).fontColor(this.cSub())
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 6 })
          .transition(TransitionEffect.OPACITY.animation({ duration: 240, curve: curves.springMotion(0.3, 0.9) }))
        }
        // M19：/ 指令 与 @ 文件引用 补全面板（输入区上方）
        if (this.showSlash || this.showAt) {
          this.pickPanel(this.showAt ? this.atItems : this.slashItems)
        }
        // 输入区 + AI 生成提示 作为一个整体（M199）：提示文字居中于输入条与系统手势条之间
        Column() {
        Row({ space: 4 }) {
          // ＋ 菜单（点击开菜单；长按全屏编辑）：强调色圆形底，随主题色变
          Row() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(19)
              .fontColor([this.cSub()])
              .fontWeight(FontWeight.Medium)
          }
          .width(38)
          .height(38)
          .justifyContent(FlexAlign.Center)
          .borderRadius(19)
          .backgroundColor(this.cChipBg())
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .onClick(() => {
            this.showPlusMenu = true;
          })
          .gesture(LongPressGesture({ repeat: false, duration: 420 })
            .onAction(() => {
              this.showPlusMenu = false;
              this.fullEdit = true;
            }))
          // M28：微信式语音——输入框内右侧麦克风是切换键；切到语音态后，输入框中间是「按住 说话」大按钮
          Row() {
            if (this.voiceMode) {
              // 语音态：中间按住说话（按住开始 / 松手结束），右侧键盘图标切回文字
              Stack({ alignContent: Alignment.Center }) {
                Row() {
                  SymbolGlyph($r('sys.symbol.mic'))
                    .fontSize(19)
                    .fontColor([this.voiceListening ? this.cAccent() : this.cSub()])
                  Text(this.voiceListening ? (this.voicePartial.length > 0 ? this.voicePartial : '正在聆听…')
                    : (this.voiceDisabled ? '语音不可用' : '按住 说话'))
                    .fontSize(15 * this.fontScale)
                    .fontColor(this.voiceListening ? this.cAccent() : this.cMain())
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ left: 6 })
                    .layoutWeight(1)
                    .textAlign(TextAlign.Center)
                }
                .width('100%')
                .height(42)
                .padding({ left: 44, right: 40 })
                .justifyContent(FlexAlign.Center)
                .backgroundColor(this.voiceListening ? (this.dark ? '#1E3A5F' : '#DBEAFE') : Color.Transparent)
                .borderRadius(21)
                .opacity(this.voiceDisabled ? 0.6 : 1)
                .onTouch((event: TouchEvent) => {
                  if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                    this.voicePressed = false;
                    if (this.voiceListening) {
                      this.voiceStop();
                    }
                  } else if (event.type === TouchType.Down) {
                    this.voicePressed = true;
                    if (!this.voiceDisabled && !this.voiceListening) {
                      this.voiceStart();
                    }
                  }
                })
                Row() {
                  SymbolGlyph($r('sys.symbol.keyboard'))
                    .fontSize(20)
                    .fontColor([this.cSub()])
                }
                .width(38)
                .height(42)
                .position({ right: 0 })
                .justifyContent(FlexAlign.Center)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  this.voiceMode = false;
                  // 等文字输入框重建后再聚焦（立即调会 focus 失败不弹键盘）
                  setTimeout(() => {
                    focusControl.requestFocus('chatInput');
                  }, 250);
                })
              }
              .width('100%')
              .height(42)
            } else {
              Stack({ alignContent: Alignment.Start }) {
                // M27：按住说话期间卸载 TextInput → 系统键盘自动收起（否则会一直盖住浮层）
                if (!this.holdVoice) {
                  // M104：TextInput 单行改 TextArea：随内容自适应变高（1~4 行，超出内部滚动），不再固定 42
                  TextArea({ text: $$this.inputText, placeholder: '' })
                    .id('chatInput')
                    .onAreaChange((oldV: Area, newV: Area) => {
                      this.taW = Number(newV.width);
                    })
                    .fontSize(15 * this.fontScale)
                    .fontColor(this.cMain())
                    .width('100%')
                    // M105：不设 maxLines 上限（设了会把文字截在 4 行、无法上下滚动）；高度仍封顶在 4 行，超出由 TextArea 内部滚动
                    .height(this.inputTextH())
                    .backgroundColor(Color.Transparent)
                    .border({ width: 0 })
                    .caretColor(this.cAccent())
                    .padding({ left: 14, right: this.inputMicVisible() ? 44 : 14, top: 0, bottom: 0 })
                    .onChange((v: string) => {
                      this.onInputChanged(v);
                    })
                    // M106：触摸层原本是覆盖在输入框上的整行 Row，吞掉了 TextArea 的拖动手势 → 内容超过 4 行无法手指滑动；
                    // 改为直接在 TextArea 上挂 onTouch：原生滑动/光标照常，长按 450ms 仍触发语音
.onTouch((event: TouchEvent) => {
                      if (event.type === TouchType.Down) {
                        this.inputHoldFired = false;
                        if (event.touches.length > 0) {
                          this.holdDownX = event.touches[0].windowX;
                          this.holdDownY = event.touches[0].windowY;
                        }
                        if (this.inputHoldTimer > 0) {
                          clearTimeout(this.inputHoldTimer);
                        }
                        // M107/M111：空输入框长按 450ms 触发语音；已有文本时长按交还 TextArea 原生行为（文字选择菜单）
                        // 点进输入框（键盘已弹出、光标已就位）后长按不再抢去录音——那是选词/移动光标的手势；想说话用输入框内右侧麦克风
                        if (this.inputText.length === 0 && !this.inputFocused) {
                          this.inputHoldTimer = setTimeout(() => {
                            this.inputHoldTimer = -1;
                            this.inputHoldFired = true;
                            this.beginHoldVoice();
                          }, 450);
                        }
                      } else if (event.type === TouchType.Move) {
                        // M106：手指移动（拖动滚动/移动光标）→ 取消长按计时，避免滑动被误判成长按语音
                        if (this.inputHoldTimer > 0 && event.touches.length > 0) {
                          const mdx = Math.abs(event.touches[0].windowX - this.holdDownX);
                          const mdy = Math.abs(event.touches[0].windowY - this.holdDownY);
                          if (mdx > 10 || mdy > 10) {
                            clearTimeout(this.inputHoldTimer);
                            this.inputHoldTimer = -1;
                            this.inputHoldFired = true;
                          }
                        }
                        if (this.holdVoice && event.touches.length > 0) {
                          const dy = this.holdDownY - event.touches[0].windowY;
                          let nr = 0;
                          if (dy > 45) {
                            nr = event.touches[0].windowX < this.screenWVp() / 2 ? 1 : 2;
                          }
                          if (nr !== this.holdRegion) {
                            this.holdRegion = nr;
                          }
                        }
                      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                        if (this.inputHoldTimer > 0) {
                          clearTimeout(this.inputHoldTimer);
                          this.inputHoldTimer = -1;
                        }
                        if (this.holdVoice) {
                          this.finishHold();
                        } else if (!this.inputHoldFired && event.type === TouchType.Up) {
                          focusControl.requestFocus('chatInput');
                        }
                        this.inputHoldFired = false;
                      }
                    })
                    .onFocus(() => {
                      this.inputFocused = true;
                    })
                    .onBlur(() => {
                      this.inputFocused = false;
                    })
                }
                // M26：未聚焦且无内容时，输入框内居中提示
                if (this.inputText.length === 0 && !this.inputFocused && !this.holdVoice && !this.voiceListening) {
                  Text('长按可语音转文字')
                    .fontSize(15 * this.fontScale)
                    .fontColor(this.cSub())
                    .width('100%')
                    .textAlign(TextAlign.Center)
                    .hitTestBehavior(HitTestMode.None)
                }
                // M205：聚焦且空输入 → 输入框内最右麦克风，点按开始/结束语音转文字（有文字自动隐藏）
                if (this.inputMicVisible()) {
                  Row() {
                    Row() {
                      SymbolGlyph(this.voiceListening ? $r('sys.symbol.mic_fill') : $r('sys.symbol.mic'))
                        .fontSize(20)
                        .fontColor([this.voiceListening ? this.cAccent() : this.cSub()])
                    }
                    .width(36)
                    .height(40)
                    .justifyContent(FlexAlign.Center)
                    .alignItems(VerticalAlign.Center)
                    .borderRadius(18)
                    .backgroundColor(this.voiceListening ? (this.dark ? '#22333A' : '#E3F3F0') : Color.Transparent)
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
                    .onClick(() => {
                      this.toggleInlineVoice();
                    })
                  }
                  .width('100%')
                  .height(this.inputBoxH())
                  .justifyContent(FlexAlign.End)
                  .padding({ right: 4 })
                  .alignItems(VerticalAlign.Center)
                  .hitTestBehavior(HitTestMode.Transparent)
                }
              }
              .height(this.inputBoxH())
              .layoutWeight(1)
            }
          }
          // M104：胶囊高度随输入内容增长（原固定 42），最多 4 行
          .height(this.inputBoxH())
          .layoutWeight(1)
          .borderRadius(21)
          .backgroundColor(this.cInputBg())
          .border({ width: 1, color: this.cBorder() })
          if (this.running) {
            Button() {
              SymbolGlyph($r('sys.symbol.stop_circle_fill'))
                .fontSize(20)
                .fontColor(['#FFFFFF'])
            }
            .height(42).width(42)
            .type(ButtonType.Circle)
            .backgroundColor('#DC2626')
            .onClick(() => {
              this.stopGeneration();
            })
          } else {
            Stack({ alignContent: Alignment.Center }) {
              // 发送：保留圆形色块，但缩小到与左侧＋号同样的 38×42 视觉尺寸
              Button() {
                if (this.sendBusy) {
                  LoadingProgress().width(18).height(18).color(this.onAccentColor)
                } else {
                  SymbolGlyph($r('sys.symbol.paperplane_fill'))
                    .fontSize(17)
                    .fontColor([this.onAccentColor])
                }
              }
              .height(38).width(38)
              .type(ButtonType.Circle)
              .backgroundColor(this.cAccent())
              .enabled(!this.sendBusy && !this.loggedOut)
              .opacity(this.sendBusy || this.loggedOut ? 0.6 : 1)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
              .onClick(() => {
                this.sendMessage();
              })
            }
            // 固定 Stack 为按钮尺寸
            .width(38)
            .height(42)
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 640 })
        .padding({ left: 10, right: 10, bottom: this.kbOpen() ? 6 : 4, top: 6 })
        // M194：上架合规的 AI 生成显式标识——挪到输入条下方、系统手势条上方的空档
        // （键盘弹出时手势条不可见，这一段收起不占位）
        // M199：与输入条同属一个 Column 整体下移；上下留白对称，文字居中于输入条与小白条之间
        if (!this.kbOpen()) {
          Text('以上对话内容由 AI 生成，仅供参考')
            .fontSize(10)
            .fontColor(this.cSub())
            .opacity(0.75)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 4, bottom: Math.round(this.navInset() / 2) + 6 })
            .hitTestBehavior(HitTestMode.None)
            .constraintSize({ maxWidth: 640 })
        }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.pageBg)

      // M19：＋ 菜单（相册 / 拍照 / 文件）
      if (this.showPlusMenu) {
        Column() {
          Column() {
            Row() {
              Column().width(36).height(4).borderRadius(2)
                .backgroundColor(this.dark ? '#4B5563' : '#D1D5DB')
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: 8, bottom: 6 })
            this.plusRow('相册', '从相册选一张图片随消息发送', 'picture', (): void => {
              this.showPlusMenu = false;
              this.pickImage();
            })
            this.plusRow('拍照', '用相机拍一张照片发送', 'camera', (): void => {
              this.showPlusMenu = false;
              this.pickCamera();
            })
            this.plusRow('文件', '引用此设备上的文件（最多 8MB）', 'folder', (): void => {
              this.showPlusMenu = false;
              this.pickFile();
            })
            Text('长按 ＋ 可全屏编辑消息')
              .fontSize(11.5 * this.fontScale)
              .fontColor(this.cSub())
              .margin({ top: 6 })
          }
          .padding({ left: 12, right: 12, top: 2, bottom: this.navInset() + 14 })
          .borderRadius({ topLeft: 20, topRight: 20 })
          .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
          .systemMaterial(VisualFx.popupMaterial())
          .width('100%')
          .constraintSize({ maxWidth: 640 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#00000066')
        .justifyContent(FlexAlign.End)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.showPlusMenu = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      // M19：全屏编辑（长按 ＋ 进入）
      if (this.fullEdit) {
        Column() {
          Row() {
            Text('取消')
              .fontSize(14.5 * this.fontScale)
              .fontColor(this.cSub())
              .padding({ left: 4, right: 10, top: 10, bottom: 10 })
              .onClick(() => {
                this.fullEdit = false;
              })
            Text('编辑消息')
              .fontSize(16 * this.fontScale)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
            Text('完成')
              .fontSize(14.5 * this.fontScale)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.cAccent())
              .padding({ left: 10, right: 4, top: 10, bottom: 10 })
              .onClick(() => {
                this.fullEdit = false;
              })
          }
          .width('100%')
          .constraintSize({ maxWidth: 640 })
          TextArea({ text: $$this.inputText, placeholder: '给 Hermes 发消息…' })
            .fontSize(16 * this.fontScale)
            .fontColor(this.cMain())
            .placeholderColor(this.cSub())
            .caretColor(this.cAccent())
            .backgroundColor(this.cInputBg())
            .borderRadius(18)
            .border({ width: 1, color: this.cBorder() })
            .padding(12)
            .width('100%')
            .layoutWeight(1)
            .margin({ top: 8, bottom: 10 })
            .onChange((v: string) => {
              this.inputText = v;
            })
          Row() {
            Button('发送')
              .fontSize(15 * this.fontScale)
              .height(44)
              .layoutWeight(1)
              .backgroundColor(this.cAccent())
              .fontColor(this.onAccentColor)
              .enabled(!this.running && !this.sendBusy)
              .opacity(this.running || this.sendBusy ? 0.5 : 1)
              .onClick(() => {
                this.fullEdit = false;
                this.sendMessage();
              })
          }
          .width('100%')
          .constraintSize({ maxWidth: 640 })
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.pageBg)
        .padding({
          left: 14,
          right: 14,
          top: this.sysTop() + 6,
          bottom: this.navInset() + 10
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      // 模型选择浮层（M131：照桌面端 model-catalog-menu——搜索框 + 提供商筛选 + 按提供商分组 + 能力徽标 + 思考档展开 + 刷新模型）
      if (this.showModelPicker) {
        Column() {
          Column() {
            // 抓手
            Row() {
              Column().width(36).height(4).borderRadius(2)
                .backgroundColor(this.dark ? '#4B5563' : '#D1D5DB')
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: 8, bottom: 2 })
            Row({ space: 2 }) {
              Text(this.modelEditing ? '编辑模型' : '选择模型')
                .fontSize(16 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain()).layoutWeight(1)
              if (this.modelEditing) {
                Text('完成')
                  .fontSize(14 * this.fontScale)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.cAccent())
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                  .onClick(() => {
                    this.modelEditing = false;
                    this.modelQuery = '';
                  })
              } else {
                Row() {
                  SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(18).fontColor([this.cSub()])
                }
                .width(36).height(36).justifyContent(FlexAlign.Center)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  this.refreshModels();
                })
                Row() {
                  SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭').fontSize(18).fontColor([this.cSub()])
                }
                .width(36).height(36).justifyContent(FlexAlign.Center)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  this.showModelPicker = false;
                })
              }
            }
            .width('100%')
            .padding({ left: 4, right: 0, top: 2, bottom: 4 })
            // 搜索框（桌面：搜索模型）
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(15).fontColor([this.cSub()])
              TextInput({ text: $$this.modelQuery, placeholder: '搜索模型' })
                .fontSize(14 * this.fontScale)
                .fontColor(this.cMain())
                .placeholderColor(this.cSub())
                .backgroundColor(Color.Transparent)
                .padding({ left: 0, right: 0 })
                .height(36)
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12 })
            .borderRadius(12)
            .backgroundColor(this.dark ? '#232838' : '#F1F3F7')
            .border({ width: 1, color: this.dark ? '#2E3546' : '#E3E7EE' })
            .alignItems(VerticalAlign.Center)
            // 提供商筛选（桌面：所有提供商 下拉 → 手机用横向 chips）
            Scroll() {
              Row({ space: 8 }) {
                ForEach(this.modelProvChips(), (nm: string) => {
                  Text(nm.length === 0 ? '所有提供商' : nm)
                    .fontSize(12.5 * this.fontScale)
                    .fontWeight(this.modelProvFilter === nm ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.modelProvFilter === nm ? this.cAccent() : this.cSub())
                    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                    .borderRadius(18)
                    .backgroundColor(this.modelProvFilter === nm ? this.accentSoft : (this.dark ? '#232838' : '#F1F3F7'))
                    .onClick(() => {
                      this.modelProvFilter = nm;
                      this.modelExpand = '';
                    })
                }, (nm: string) => 'mpc-' + nm)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
            .align(Alignment.Start)
            .margin({ top: 8 })
            if (this.modelLoading) {
              LoadingProgress().width(32).height(32).margin({ top: 18, bottom: 18 })
            } else if ((this.modelEditing ? this.editRows() : this.modelRows()).length === 0) {
              Text(this.modelOptions.length === 0 ? '没有可用模型'
                : (this.modelEditing ? '没有可用模型' : '未找到模型'))
                .fontSize(13).fontColor(this.cSub()).margin({ top: 18, bottom: 18 })
            } else {
              List({ space: 0 }) {
                ForEach(this.modelEditing ? this.editRows() : this.modelRows(), (r: ModelRow) => {
                  ListItem() {
                    if (r.kind === 'ehead') {
                      Row({ space: 8 }) {
                        Text(r.label)
                          .fontSize(12 * this.fontScale)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.cSub())
                          .layoutWeight(1)
                        Text(r.isCur ? '全不选' : '全选')
                          .fontSize(12 * this.fontScale)
                          .fontColor(this.cAccent())
                          .padding({ left: 8, right: 6, top: 4, bottom: 4 })
                          .onClick(() => {
                            this.setProvVis(r.opt as ModelOption, !r.isCur);
                          })
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)
                      .padding({ left: 4, top: 12, bottom: 4 })
                    } else if (r.kind === 'eopt') {
                      Row({ space: 8 }) {
                        Text(r.label)
                          .fontSize(14 * this.fontScale)
                          .fontColor(r.disabled ? this.cSub() : this.cMain())
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        if (r.badge1.length > 0) {
                          Text(r.badge1)
                            .fontSize(10.5 * this.fontScale)
                            .fontColor(this.dark ? '#34D399' : '#1E7A52')
                            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                            .borderRadius(5)
                            .border({ width: 1, color: '#2F9E6E66' })
                        }
                        // M134：自定义开关（不用 Toggle：Toggle 挂载时会用默认 false 触发 onChange，把可见性整批翻掉）
                        Stack({ alignContent: Alignment.Start }) {
                          Row()
                            .width(42)
                            .height(24)
                            .borderRadius(12)
                            .backgroundColor(r.isEffCur ? this.cAccent() : (this.dark ? '#4B5563' : '#C9CED6'))
                          Circle()
                            .width(18)
                            .height(18)
                            .fill('#FFFFFF')
                            .margin({ left: 3, top: 3 })
                            .offset({ x: r.isEffCur ? 18 : 0 })
                        }
                        .width(42)
                        .height(24)
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                        .onClick(() => {
                          this.toggleModelVis(r.opt as ModelOption);
                        })
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)
                      .padding({ left: 10, right: 6, top: 6, bottom: 6 })
                    } else if (r.kind === 'head') {
                      Text(r.label)
                        .fontSize(12 * this.fontScale)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.cSub())
                        .width('100%')
                        .padding({ left: 4, top: 12, bottom: 4 })
                    } else if (r.kind === 'opt') {
                      Row({ space: 8 }) {
                        Text(r.label)
                          .fontSize(14.5 * this.fontScale)
                          .fontColor(r.disabled ? this.cSub() : this.cMain())
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        if (r.badge2.length > 0) {
                          Text(r.badge2)
                            .fontSize(10.5 * this.fontScale)
                            .fontColor(this.cSub())
                            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                            .borderRadius(5)
                            .border({ width: 1, color: this.cBorder() })
                        }
                        if (r.badge1.length > 0) {
                          Text(r.badge1)
                            .fontSize(10.5 * this.fontScale)
                            .fontColor(r.badgeWarn ? (this.dark ? '#F87171' : '#B42318') : (this.dark ? '#34D399' : '#1E7A52'))
                            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                            .borderRadius(5)
                            .border({ width: 1, color: r.badgeWarn ? '#E5484D66' : '#2F9E6E66' })
                        }
                        if (r.badge3.length > 0) {
                          Text(r.badge3)
                            .fontSize(10.5 * this.fontScale)
                            .fontColor(this.cSub())
                            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                            .borderRadius(5)
                            .border({ width: 1, color: this.cBorder() })
                        }
                        if (r.isCur) {
                          SymbolGlyph($r('sys.symbol.checkmark'))
                            .fontSize(15).fontColor([this.cAccent()])
                        }
                        if (r.expandable) {
                          Row() {
                            SymbolGlyph(r.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                              .fontSize(14).fontColor([this.cSub()])
                          }
                          .width(32).height(32).justifyContent(FlexAlign.Center)
                          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                          .onClick(() => {
                            const o = r.opt as ModelOption;
                            const mk = o.provider + '/' + o.model;
                            this.modelExpand = this.modelExpand === mk ? '' : mk;
                          })
                        }
                      }
                      .alignItems(VerticalAlign.Center)
                      .padding({ left: 10, right: 6, top: 11, bottom: 11 })
                      .borderRadius(10)
                      .backgroundColor(r.isCur ? this.accentSoft : Color.Transparent)
                      .width('100%')
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                      .onClick(() => {
                        if (r.disabled) {
                          promptAction.showToast({ message: r.badgeWarn ? '该模型已限额' : '该提供商未配置密钥', duration: 2000 });
                          return;
                        }
                        this.pickModel(r.opt as ModelOption);
                      })
                    } else {
                      Row({ space: 6 }) {
                        Text(r.label)
                          .fontSize(13.5 * this.fontScale)
                          .fontColor(r.isEffCur ? this.cAccent() : this.cMain())
                          .layoutWeight(1)
                        if (r.isEffCur) {
                          SymbolGlyph($r('sys.symbol.checkmark'))
                            .fontSize(14).fontColor([this.cAccent()])
                        }
                      }
                      .alignItems(VerticalAlign.Center)
                      .padding({ left: 32, right: 10, top: 9, bottom: 9 })
                      .borderRadius(10)
                      .backgroundColor(r.isEffCur ? this.accentSoft : Color.Transparent)
                      .width('100%')
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                      .onClick(() => {
                        this.pickModel(r.opt as ModelOption, r.eff);
                      })
                    }
                  }
                }, (r: ModelRow) => r.key)
              }
              .width('100%')
              .constraintSize({ maxHeight: '50%' })
              .margin({ top: 2 })
              .scrollBar(BarState.Off)
            }
            // 底部操作（M132：桌面 model-catalog-footer → 编辑模型… / 刷新模型；编辑态 → 恢复默认显示）
            if (this.modelEditing) {
              Row() {
                Text(this.modelHasPref ? '恢复默认显示' : '显示规则：默认（未自定义）')
                  .fontSize(13 * this.fontScale)
                  .fontColor(this.modelHasPref ? this.cAccent() : this.cSub())
              }
              .padding({ top: 10, bottom: 6 })
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                if (this.modelHasPref) {
                  this.resetModelVis();
                }
              })
            } else {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.gearshape')).fontSize(15).fontColor([this.cSub()])
                Text('编辑模型…').fontSize(13.5 * this.fontScale).fontColor(this.cSub())
              }
              .padding({ top: 10, bottom: 2 })
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.modelEditing = true;
                this.modelExpand = '';
              })
            }
          }
          .padding({ left: 14, right: 14, top: 2, bottom: this.navInset() + 12 })
          .borderRadius({ topLeft: 20, topRight: 20 })
          .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
          .systemMaterial(VisualFx.popupMaterial())
          .width('100%')
          .constraintSize({ maxWidth: 640 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#00000066')
        .justifyContent(FlexAlign.End)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.showModelPicker = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      // M133：模型切换确认（网关选择守卫 confirm_required：费用 / 数据策略 / 大上下文）
      if (this.modelConfirmVisible) {
        Column() {
          Column({ space: 10 }) {
            Text(this.modelConfirmTitle)
              .fontSize(16 * this.fontScale)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
              .width('100%')
            Text(this.modelConfirmMsg)
              .fontSize(13.5 * this.fontScale)
              .fontColor(this.cSub())
              .lineHeight(20 * this.fontScale)
              .width('100%')
            Row({ space: 10 }) {
              Text('保留当前模型')
                .fontSize(14 * this.fontScale)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.cMain())
                .textAlign(TextAlign.Center)
                .padding({ top: 11, bottom: 11 })
                .layoutWeight(1)
                .borderRadius(12)
                .backgroundColor(this.dark ? '#232838' : '#F1F3F7')
                .onClick(() => {
                  this.cancelModelSwitch();
                })
              Text('仍然切换')
                .fontSize(14 * this.fontScale)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.onAccentColor)
                .textAlign(TextAlign.Center)
                .padding({ top: 11, bottom: 11 })
                .layoutWeight(1)
                .borderRadius(12)
                .backgroundColor(this.cAccent())
                .onClick(() => {
                  this.confirmModelSwitch();
                })
            }
            .width('100%')
            .margin({ top: 6 })
          }
          .padding(18)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .systemMaterial(VisualFx.popupMaterial(true))
          .width('86%')
          .constraintSize({ maxWidth: 420 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#00000066')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.cancelModelSwitch();
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      // 思考深度选择浮层（底部抽屉，§8.5：会话级 reasoning 覆盖）
      if (this.showEffortPicker) {
        Column() {
          Column() {
            Row() {
              Column().width(36).height(4).borderRadius(2)
                .backgroundColor(this.dark ? '#4B5563' : '#D1D5DB')
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: 8, bottom: 2 })
            Row() {
              Text('思考深度').fontSize(16 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain()).layoutWeight(1)
              Row() {
                SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭')
                  .fontSize(18).fontColor([this.cSub()])
              }
              .width(36).height(36).justifyContent(FlexAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.showEffortPicker = false;
              })
            }
            .width('100%')
            .padding({ left: 4, right: 0, top: 2, bottom: 4 })
            List({ space: 2 }) {
              ForEach(EFFORT_LEVELS, (effort: string) => {
                ListItem() {
                  Row({ space: 6 }) {
                    Text(EFFORT_LABELS.get(effort))
                      .fontSize(14.5 * this.fontScale)
                      .fontColor(this.cMain())
                      .layoutWeight(1)
                    if (this.reasoningEffort === effort) {
                      SymbolGlyph($r('sys.symbol.checkmark'))
                        .fontSize(15).fontColor([this.cAccent()])
                    }
                  }
                  .alignItems(VerticalAlign.Center)
                  .padding({ left: 12, right: 12, top: 11, bottom: 11 })
                  .borderRadius(12)
                  .backgroundColor(this.reasoningEffort === effort ? this.accentSoft : Color.Transparent)
                  .width('100%')
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.pickEffort(effort);
                  })
                }
              }, (effort: string) => effort)
            }
            .width('100%')
            .constraintSize({ maxHeight: 420 })
            .margin({ top: 4 })
            .scrollBar(BarState.Off)
          }
          .padding({ left: 14, right: 14, top: 2, bottom: this.navInset() + 12 })
          .borderRadius({ topLeft: 20, topRight: 20 })
          .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
          .systemMaterial(VisualFx.popupMaterial())
          .width('100%')
          .constraintSize({ maxWidth: 640 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#00000066')
        .justifyContent(FlexAlign.End)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.showEffortPicker = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      // M137：审批模式浮层（手动 / 智能 / 关闭）
      if (this.showApprovalPicker) {
        Column() {
          Column() {
            Row() {
              Column().width(36).height(4).borderRadius(2)
                .backgroundColor(this.dark ? '#4B5563' : '#D1D5DB')
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: 8, bottom: 2 })
            Row() {
              Text('审批模式').fontSize(16 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain()).layoutWeight(1)
              Row() {
                SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭')
                  .fontSize(18).fontColor([this.cSub()])
              }
              .width(36).height(36).justifyContent(FlexAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.showApprovalPicker = false;
              })
            }
            .width('100%')
            .padding({ left: 4, right: 0, top: 2, bottom: 4 })
            Text('审批提示作用于当前账号的配置档案（所有会话共用）')
              .fontSize(11.5 * this.fontScale).fontColor(this.cSub())
              .width('100%').padding({ left: 4, bottom: 4 })
            ForEach(['manual', 'smart', 'off'], (mode: string) => {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(this.approvalLabelOf(mode))
                    .fontSize(14.5 * this.fontScale)
                    .fontColor(this.cMain())
                    .fontWeight(this.approvalMode === mode ? FontWeight.Medium : FontWeight.Normal)
                  Text(this.approvalDesc(mode))
                    .fontSize(11.5 * this.fontScale)
                    .fontColor(this.cSub())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                if (this.approvalMode === mode) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(15).fontColor([this.cAccent()])
                }
              }
              .alignItems(VerticalAlign.Center)
              .padding({ left: 12, right: 12, top: 11, bottom: 11 })
              .borderRadius(12)
              .backgroundColor(this.approvalMode === mode ? this.accentSoft : Color.Transparent)
              .width('100%')
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.pickApproval(mode);
              })
            }, (mode: string) => mode)
          }
          .padding({ left: 14, right: 14, top: 2, bottom: this.navInset() + 12 })
          .borderRadius({ topLeft: 20, topRight: 20 })
          .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
          .systemMaterial(VisualFx.popupMaterial())
          .width('100%')
          .constraintSize({ maxWidth: 640 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#00000066')
        .justifyContent(FlexAlign.End)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.showApprovalPicker = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      // M142：智能体面板（子代理派生树）
      if (this.showAgents) {
        this.agentsSheet()
      }

      // M27：微信式按住说话浮层（实时转写 + 取消 / 转文字编辑）
      if (this.holdVoice) {
        Column() {
          Column({ space: 12 }) {
            Text(this.holdText.length > 0 ? this.holdText : '正在聆听…')
              .fontSize(15 * this.fontScale)
              .fontColor(this.holdText.length > 0 ? this.cMain() : this.cSub())
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
              .width('100%')
            // M27d：取消/编辑改成长条胶囊按钮（各占一半宽度，左右操作区更大）
            Row({ space: 10 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭').fontSize(17)
                  .fontColor([this.holdRegion === 1 ? '#FFFFFF' : this.cSub()])
                Text('取消').fontSize(14 * this.fontScale).fontWeight(FontWeight.Medium)
                  .fontColor(this.holdRegion === 1 ? '#FFFFFF' : this.cMain())
              }
              .layoutWeight(1)
              .height(46)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .borderRadius(23)
              .backgroundColor(this.holdRegion === 1 ? '#DC2626' : this.cChipBg())
              .border({ width: 1, color: this.holdRegion === 1 ? '#DC2626' : this.cBorder() })
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.square_and_pencil')).fontSize(17)
                  .fontColor([this.holdRegion === 2 ? '#FFFFFF' : this.cSub()])
                Text('转文字编辑').fontSize(14 * this.fontScale).fontWeight(FontWeight.Medium)
                  .fontColor(this.holdRegion === 2 ? '#FFFFFF' : this.cMain())
              }
              .layoutWeight(1)
              .height(46)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .borderRadius(23)
              .backgroundColor(this.holdRegion === 2 ? this.cAccent() : this.cChipBg())
              .border({ width: 1, color: this.holdRegion === 2 ? this.cAccent() : this.cBorder() })
            }
            .width('100%')
          }
          .width('86%')
          .constraintSize({ maxWidth: 420 })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .systemMaterial(VisualFx.popupMaterial(true))
          .border({ width: 1, color: this.cBorder() })
          .shadow({ radius: 16, color: this.dark ? '#99000000' : '#33000000', offsetY: 6 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .padding({ bottom: 110 })
        .backgroundColor('#00000066')
        .hitTestBehavior(HitTestMode.None)
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      // M28/M30：右侧消息时间线（仅用户滑动时淡入显示，松手 1.2s 后淡出隐藏；点/拖快速定位）
      if (this.rows.length > 1 && this.cachedGroups.length > 2 && !this.showPlusMenu && !this.showModelPicker
        && !this.showEffortPicker && !this.showApprovalPicker && !this.fullEdit && !this.holdVoice && !this.searchOpen
        && !this.showAgents) {
        Row() {
          this.timelineBar()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Center)
        // M99：键盘弹出时页面自身已收缩（输入栏随键盘上移），minimap 跟随处于可见消息区内；
        // 底部留白从 80 收到 8，让刻度在可见区域内垂直居中而非偏上
        .padding({ bottom: this.kbOpen() ? 8 : 80, right: 4 })
        .opacity(this.tlVisible ? 1 : 0)
        .animation({ duration: 220, curve: Curve.EaseInOut })
        .onAreaChange((oldV: Area, newV: Area) => {
          const h = Number(newV.height);
          if (h > 0 && Math.abs(h - this.tlAreaH) > 1) {
            this.tlAreaH = h;
          }
        })
        .hitTestBehavior(this.tlVisible ? HitTestMode.Transparent : HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.pageBg)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

/** M28：时间线刻度（M125：只画用户消息，位置按段均匀） */
interface TimelineTick {
  key: string;
  y: number;
  w: number;
  active: boolean;
}

interface ChatParams {
  sessionId: string;
  title: string;
}

/** M19：补全面板项（complete.slash / complete.path 的 items） */
interface PickItem {
  text: string;
  display: string;
  meta: string;
}
