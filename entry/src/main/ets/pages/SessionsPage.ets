import { VisualFx } from '../common/VisualFx';
import { BottomTabs } from '../components/BottomTabs';
import router from '@ohos.router';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp, replaceWithFade, PageNavParams } from '../common/PageNav';
import common from '@ohos.app.ability.common';
import promptAction from '@ohos.promptAction';
import { getServer, getCookie, getUsername, clearSession, getSeenCounts, setSeenCount,
  getArchivedList, setArchivedList, getSidebarView, getFootprint, setFootprint,
  getFolders, setFolders, getDefaultEffort } from '../common/Prefs';
import { ApiClient, FsEntry } from '../net/HttpClient';
import { pasteboard } from '@kit.BasicServicesKit';
import { Gateway } from '../net/Gateway';
import { ensureGateway, getGateway, getLastPick, resetGateway, getCachedSessions, setCachedSessions, clearCachedSessions } from '../store/AppSession';
import { SessionInfo } from '../model/Types';
import { AppTheme } from '../common/AppTheme';
import { takePendingJump } from '../../entryability/EntryAbility';
import { setUnreadBadge } from '../common/Notifier';
import { setCardUnread, syncCardStats, noteCardLink } from '../common/CardStats';
import { curves } from '@kit.ArkUI';

/** M7批C 第 7 项：超 N 天归入「更早的会话」折叠行（纯客户端分组，不改服务端数据） */
const FOLDER_DAYS = 5;

/** M98：内存缓存里是否有运行中会话（首帧决定呼吸点是否显示） */
function cachedHasRunning(): boolean {
  const c = getCachedSessions();
  for (const s of c) {
    if (s.running) {
      return true;
    }
  }
  return false;
}

@Entry
@Component
struct SessionsPage {
  // M96：直接用内存缓存做首帧（切回来立即是上次的列表与运行中状态，不出现「加载会话…」转圈）
  @State sessions: Array<SessionInfo> = getCachedSessions().slice();
  @State loading: boolean = getCachedSessions().length === 0;
  @State errorText: string = '';
  @State serverLabel: string = '';
  // M58：运行中圆点呼吸态；M59：显隐延迟（防抖）
  @State runBreath: number = 1;
  // M98：从缓存恢复运行中状态 → 首帧直接显示呼吸点，不再等 600ms 显示延迟（切页回来不再短暂消失）
  @State showRunDot: boolean = cachedHasRunning();
  // M161：未登录/已退出登录 → 清列表缓存、停呼吸灯、不出轮询，显示「登录已退出 + 去登录」
  @State loggedOut: boolean = false;
  // M43：连接状态灯（ok 绿 / warn 黄=正在连接或断断续续 / off 灰）
  // M95：记住上次连接状态（AppStorage 全局，页面模块重建也不会丢），切页回来首帧直接沿用上次颜色
  @State link: string = (AppStorage.Get<string>('hermes.linkState') ?? 'connecting');
  @State account: string = '';
  @State refreshing: boolean = false;
  @State pendingDeleteId: string = '';   // 删除确认弹窗目标（''=未显示）
  @State multiDeleteConfirm: boolean = false;  // M217：多选批量删除二次确认弹窗
  @State pendingDeleteTitle: string = '';
  // M7批C 第 1 项：顶部搜索（覆盖文件夹内；有词时结果平铺）
  @State searchText: string = '';
  // M18：筛选（对齐 dsh-go：全部 / 运行中 / 未读）
  @State filter: string = 'all';
  // M206：空白区域左右滑动循环筛选（全部 → 运行中 → 未读 → 全部；反向逆序）
  /** 最近一次触摸落在会话行（/文件夹行/归档行）上的时刻——行起手的手势（左滑行操作等）不触发筛选切换 */
  private rowTouchMs: number = 0;
  private panFromRow: boolean = false;
  // M216：对话主页右上角文件树面板（网关 /api/fs/list + /api/fs/default-cwd，同桌面端文件树数据源）
  @State showFiles: boolean = false;
  @State fileRoot: string = '';
  @State fileLoading: boolean = false;
  @State fileError: string = '';
  @State fsRows: Array<FsRow> = [];
  private fsCache: Map<string, Array<FsEntry>> = new Map();
  private fsExpanded: Set<string> = new Set();
  // M225：文件树内可预览文件点击后直接预览（文本走 /api/fs/read-text、图片走 /api/fs/read-data-url）
  @State pvOpen: boolean = false;
  @State pvName: string = '';
  @State pvPath: string = '';
  @State pvKind: string = 'text';
  @State pvLoading: boolean = false;
  @State pvError: string = '';
  @State pvText: string = '';
  @State pvDataUrl: string = '';
  @State pvTruncated: boolean = false;
  @State pvBinary: boolean = false;
  // M7批C 第 3 项：未读 map（sessionId → +N）
  @State unread: Record<string, number> = {} as Record<string, number>;
  // M7批C 第 7 项：文件夹展开态（内存态）
  @State folderOpen: boolean = false;
  // 批D：深色/字号
  // M94：首帧就用 AppTheme 已解析的深浅色（原来固定 false，深色模式下切页首帧是浅色 → 闪烁）
  @State dark: boolean = AppTheme.isDark();
  /** M190：输入法高度（>0 时隐藏底部悬浮三键，避免搜索/重命名弹键盘把三键顶到键盘上方，同 M175 连接页） */
  @StorageProp('kbHeight') kbHeight: number = 0;
  // M148：侧边栏视图（外观页选：cards 默认 / slim 紧凑 / rows 超紧凑）→ 列表行距密度
  @State viewDensity: string = 'cards';
  @State fontScale: number = 1.0;
  // M19：长按菜单 / 重命名 / 归档 / 多选 / 足迹
  @State menuSid: string = '';
  @State menuTitle: string = '';
  // M39：长按菜单光感交互（滑动跟随高亮 + 点击闪光）
  @State menuHover: number = -1;
  @State menuFlash: number = -1;
  @State renameId: string = '';
  @State renameText: string = '';
  @State archived: Array<ArchItem> = [];
  @State archivedOpen: boolean = false;
  // 自建对话文件夹（本地）：新建 / 移动对话到文件夹
  @State folders: Array<UserFolder> = [];
  @State folderOpenIds: Array<string> = [];
  @State moveFoldersOpen: boolean = false;
  @State moveSids: Array<string> = [];
  @State newFolderName: string = '';
  @State selectMode: boolean = false;
  @State selectedIds: Array<string> = [];
  @State heatOpen: boolean = false;
  @State heatLoading: boolean = false;
  @State heatCounts: Record<string, number> = {} as Record<string, number>;
  @State heatDays: number = 0;
  /** M226：来过足迹（本地累计，不随归档/删除会话缩水）：key='v:'+日号 或 's:'+会话id → 日号 */
  private footprint: Record<string, string> = {} as Record<string, string>;
  @State footDays: number = 0;
  private client: ApiClient | null = null;
  private ctx: common.Context | null = null;
  // 系统深浅色切换（EntryAbility 配置更新）→ 跟随系统时即时重刷
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;
  /** 通知点击（热启动）时间戳：EntryAbility 写入，本页收到即跳转对应会话 */
  @StorageProp('hermes.jumpTick') @Watch('onJumpTick') jumpTick: number = 0;
  private jumpTimer: number = -1;

  async onThemeTick(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    await AppTheme.load(this.ctx!);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
  }

  async aboutToAppear(): Promise<void> {
    this.ctx = getContext(this) as common.Context;
    syncCardStats();
    const server = await getServer(this.ctx);
    let cookie = await getCookie(this.ctx);
    if (cookie.length === 0) {
      // M201：切页瞬间系统资产存储偶发读空 → 200ms 后重读一次，避免误判已登出（灰灯 + 「已断开」闪现）
      await new Promise<void>((resolve) => {
        setTimeout(() => {
          resolve();
        }, 200);
      });
      cookie = await getCookie(this.ctx);
    }
    this.account = await getUsername(this.ctx);
    this.serverLabel = server.replace('http://', '');
    this.client = new ApiClient(server, cookie);
    await AppTheme.load(this.ctx!);
    this.viewDensity = await getSidebarView(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    if (cookie.length === 0) {
      // M161：已退出登录（无 cookie）→ 不显示旧缓存列表、呼吸灯停掉、不轮询
      this.loggedOut = true;
      this.link = 'off';
      AppStorage.SetOrCreate('hermes.linkState', 'off');
      this.sessions = [];
      clearCachedSessions();
      this.showRunDot = false;
      this.stopBreath();
      this.loading = false;
      this.errorText = '';
      return;
    }
    await this.loadArchived();
    await this.loadFootprint();
    await this.loadFolders();
    this.failStreak = 0;
    this.failSince = 0;
    // M201：切页重建时 AppStorage 里可能残留上次的 'off'（旧页面失败/登出遗留）——
    // 未确认真断网前先回到中间态「connecting」，由本页首次探测结果再定绿/灰
    if (this.link === 'off' || this.link === 'connecting') {
      this.link = 'connecting';
      AppStorage.SetOrCreate('hermes.linkState', 'connecting');
    }
    // 连接页已检出网关未运行 → 不装「connecting」中间态，直接灰灯
    this.noteGwDown();
    this.bootStarted = true;
    // M73：上电先用内存缓存渲染（切换底部页签回到对话时不再出现加载空白），随后静默刷新
    if (this.sessions.length === 0) {
      const cached = getCachedSessions();
      if (cached.length > 0) {
        this.sessions = cached.slice();
      }
    }
    // M96：有缓存时进页不再立刻重抓（网关状态行与运行中呼吸点保持切出前画面），交给 5s 轮询慢慢刷新
    if (this.sessions.length === 0) {
      await this.load(true);
      await this.refreshLive();
    } else {
      this.syncBreath();
    }
    this.startPolling();
    // 批D：通知点击跳转（EntryAbility 从 want.parameters 取 session_id 存全局）
    // 延迟 720ms：ConnectPage 用 replaceWithFade 进来时 520ms 后会 router.clear() 收敛栈，
    // 若在此之前就 push 会话页，clear 会把会话页之下的会话列表一起清掉 → 返回键直接退出 App
    this.scheduleJump(720);
  }

  /** 热启动（App 已在前台/后台）点通知：EntryAbility 写 jumpTick，本页立即跳转 */
  onJumpTick(): void {
    this.scheduleJump(0);
  }

  private scheduleJump(delay: number): void {
    const jump = takePendingJump();
    if (jump.length === 0) {
      return;
    }
    if (this.jumpTimer >= 0) {
      clearTimeout(this.jumpTimer);
      this.jumpTimer = -1;
    }
    this.jumpTimer = setTimeout(() => {
      this.jumpTimer = -1;
      router.pushUrl({ url: 'pages/ChatPage', params: { sessionId: jump, title: '会话' } as ChatParams });
    }, delay);
  }

  /** 批D：设置页改完外观/字号切回本页即时生效 */
  async onPageShow(): Promise<void> {
    if (this.ctx === null || this.loggedOut) {
      return;
    }
    await AppTheme.load(this.ctx!);
    this.viewDensity = await getSidebarView(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    // M96：从其他页面切回不立即刷新（不再重抓网关状态、不重置运行中呼吸灯），沿用切出前状态；
    // M115：但列表本身静默重抓一次——否则在有会话运行中时（轮询只刷 running 不拉列表），
    //       ChatPage 新建的会话 / 别的端新建的会话要等下拉刷新才出现
    this.forceUnread = true;
    // M201：首次进入页面时 aboutToAppear 还没装配完（异步），onPageShow 先到不要抢着拉取/起轮询
    if (!this.bootStarted) {
      return;
    }
    // M206：从对话页返回——先把刚读的会话水位按最新消息补齐并本刻清零，
    // 再拉列表/算未读（防止回合结束消息落库延迟导致水位落后一条，退出就冒 +1）
    if (this.lastOpenedSid.length > 0) {
      await this.markSeenByPage(this.lastOpenedSid);
      if (this.unread[this.lastOpenedSid] !== undefined && this.unread[this.lastOpenedSid] > 0) {
        const nextU: Record<string, number> = {} as Record<string, number>;
        for (const k of Object.keys(this.unread)) {
          nextU[k] = this.unread[k];
        }
        nextU[this.lastOpenedSid] = 0;
        this.unread = nextU;
        this.syncBadge();
      }
      this.lastOpenedSid = '';
    }
    if (this.sessions.length === 0) {
      await this.load(true);
      await this.refreshLive();
    } else {
      await this.load(true);
      this.refreshLive();
    }
    this.startPolling();
  }

  onPageHide(): void {
    this.stopPolling();
  }

  aboutToDisappear(): void {
    this.stopPolling();
  }

  /**
   * M24：REST /api/sessions 不返回 running 字段（恒 false），「运行中」筛选与计数永远为 0。
   * 这里用网关 session.list(scope=live) 的 running 回填到列表会话上。
   */
  private async refreshLive(): Promise<void> {
    try {
      if (this.ctx === null || this.sessions.length === 0) {
        return;
      }
      // 统一出口：连接页已检出网关未运行 → 不再自动探网，指示灯落灰
      if (AppStorage.Get<boolean>('hermes.gwDown') === true) {
        this.noteGwDown();
        return;
      }
      const server = await getServer(this.ctx);
      const cookie = await getCookie(this.ctx);
      const g = ensureGateway(server, cookie);
      await g.ensureConnected();
      const p: Record<string, Object> = {};
      p['limit'] = 200;
      p['scope'] = 'live';
      p['include_hidden'] = false;
      const res = await g.call('session.list', p, 8000);
      const arr = res['sessions'] as Array<Object>;
      const run: Record<string, boolean> = {} as Record<string, boolean>;
      if (arr !== undefined && arr !== null) {
        for (const it of arr) {
          const o = it as Record<string, Object>;
          if (o['running'] === true) {
            const sidRaw = o['session_id'];
            const sid = typeof sidRaw === 'string' ? sidRaw as string : (typeof o['id'] === 'string' ? o['id'] as string : '');
            if (sid.length > 0) {
              run[sid] = true;
            }
          }
        }
      }
      let changed = false;
      const next: Array<SessionInfo> = [];
      for (const s of this.sessions) {
        // M62：粘性运行态——网关在思考/工具轮次间会短暂报 running=false，
        // 连续两次轮询（约 10s）都没看到 running 才退出运行中，避免列表/顶栏闪烁
        const live = run[s.sessionId] === true;
        let r = false;
        if (live) {
          this.runMiss[s.sessionId] = 0;
          r = true;
        } else if (s.running) {
          const miss = (this.runMiss[s.sessionId] !== undefined ? this.runMiss[s.sessionId] : 0) + 1;
          this.runMiss[s.sessionId] = miss;
          r = miss < 2;
        } else {
          this.runMiss[s.sessionId] = 0;
          r = false;
        }
        if (r !== s.running) {
          changed = true;
        }
        next.push({
          sessionId: s.sessionId, title: s.title, preview: s.preview, running: r,
          lastActiveAt: s.lastActiveAt, messageCount: s.messageCount, pinned: s.pinned
        } as SessionInfo);
      }
      if (changed) {
        this.sessions = next;
        setCachedSessions(this.sessions);
      }
      this.liveFail = 0;
      this.syncBreath();
    } catch (e) {
      // M199：断网/网关不可达——原来直接保留 running，呼吸灯常亮不灭；
      // 连续 2 次查不到 live 状态就按「已停止」收态（重连后 refreshLive 会按网关快照校准回来）
      this.liveFail++;
      if (this.liveFail >= 2) {
        let changed = false;
        const next: Array<SessionInfo> = [];
        for (const s of this.sessions) {
          if (s.running) {
            changed = true;
          }
          next.push({
            sessionId: s.sessionId, title: s.title, preview: s.preview, running: false,
            lastActiveAt: s.lastActiveAt, messageCount: s.messageCount, pinned: s.pinned
          } as SessionInfo);
        }
        this.runMiss = {} as Record<string, number>;
        if (changed) {
          this.sessions = next;
          setCachedSessions(this.sessions);
        }
        this.syncBreath();
      }
    }
  }

  /** M103：有会话运行中时 1.5s 快轮询 live（两次 miss 约 3s 即退出运行中，不再拖到 ~10s），空闲时 5s 全量静默刷新 */
  private startPolling(): void {
    this.stopPolling();
    this.polling = true;
    const gen = this.pollGen;
    this.pollLoop(gen);
  }

  private async pollLoop(gen: number): Promise<void> {
    if (!this.polling || gen !== this.pollGen) {
      return;
    }
    if (AppStorage.Get<boolean>('hermes.gwDown') === true) {
      this.noteGwDown();
      // M203：灰灯自恢复——每轮先做轻量探测，网关回来了就解除 gwDown，
      // 本轮即走下方正常刷新（此前停在灰灯只能手动去连接页重连）
      if (this.client !== null) {
        try {
          await this.client.sessions(1);
          AppStorage.SetOrCreate('hermes.gwDown', false);
        } catch (e) {
          // 仍不可达：保持灰灯，下一轮继续探测
        }
      }
    }
    if (!this.heatOpen && !this.selectMode && this.serverLabel.length > 0
      && AppStorage.Get<boolean>('hermes.gwDown') !== true) {
      if (this.anyRunning()) {
        // M115：运行中 1.5s 快轮询只补 running；列表每 ~6s 也静默重抓一次，
        // 否则有会话在跑时新会话（本机新建/其他端新建）一直不进列表
        if (Date.now() - this.lastListAt >= 6000) {
          this.lastListAt = Date.now();
          await this.load(true);
        }
        await this.refreshLive();
      } else {
        this.lastListAt = Date.now();
        await this.load(true);
        await this.refreshLive();
      }
    }
    if (!this.polling || gen !== this.pollGen) {
      return;
    }
    const delay = this.anyRunning() ? 1500 : 5000;
    this.pollTimer = setTimeout(() => {
      this.pollTimer = -1;
      this.pollLoop(gen);
    }, delay);
  }

  private anyRunning(): boolean {
    for (const s of this.sessions) {
      if (s.running) {
        return true;
      }
    }
    return false;
  }

  private stopPolling(): void {
    this.polling = false;
    this.pollGen++;
    if (this.pollTimer >= 0) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  // 批D 语义色快捷
  /** M148：侧边栏视图密度——行上下留白 / 卡片间距 / 是否显示预览行 */
  private rowPadV(): number {
    if (this.viewDensity === 'rows') {
      return 5;
    }
    return this.viewDensity === 'slim' ? 7 : 10;
  }

  private rowGapV(): number {
    return this.viewDensity === 'cards' ? 3 : 2;
  }

  private showRowPreview(): boolean {
    return this.viewDensity !== 'rows';
  }

  private cMain(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private cSub(): string {
    return this.dark ? '#99EBEEF5' : '#55606E';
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

  private cOnAccent(): string {
    return AppTheme.onAccent();
  }

  private cChipBg(): string {
    return this.dark ? '#232936' : '#ECEFF3';
  }

  private cChipText(): string {
    return this.dark ? '#B8BEC9' : '#4B5563';
  }

  /** 筛选胶囊数据（含计数） */
  /** M206：按方向循环筛选 key（复用现有 filter 状态与过滤逻辑；dir=+1 下一项 / -1 上一项） */
  private cycleFilter(dir: number): void {
    const order: Array<string> = ['all', 'running', 'unread'];
    const cur = order.indexOf(this.filter);
    const base = cur < 0 ? 0 : cur;
    const next = ((base + dir) % order.length + order.length) % order.length;
    if (order[next] !== this.filter) {
      this.filter = order[next];
    }
  }

  /** M206：空白区横滑手势结束判定——阈值 60vp、明显偏水平才切，且排除行上起手的滑动 */
  private onBlankSwipeEnd(e: GestureEvent): void {
    if (this.panFromRow) {
      this.panFromRow = false;
      return;
    }
    const dx = e.offsetX;
    const dy = e.offsetY;
    if (Math.abs(dx) < 60) {
      return;
    }
    if (Math.abs(dx) < Math.abs(dy) * 1.5) {
      return;
    }
    this.cycleFilter(dx < 0 ? 1 : -1);
  }

  private filterChips(): Array<FilterChip> {
    let run = 0;
    let unreadSum = 0;
    let total = 0;
    // M217：计数跟随搜索词（原来搜索过滤后胶囊仍显示全量数字）
    const q = this.searchText.trim().toLowerCase();
    for (const s of this.sessions) {
      if (this.isArchivedId(s.sessionId)) {
        continue;
      }
      if (s.messageCount <= 0) {
        continue;
      }
      if (q.length > 0 && !this.matchesSearch(s, q)) {
        continue;
      }
      total++;
      if (s.running) {
        run++;
      }
      if (this.unreadOf(s) > 0) {
        unreadSum++;
      }
    }
    return [
      { key: 'all', label: '全部 ' + total } as FilterChip,
      { key: 'running', label: '运行中 ' + run } as FilterChip,
      { key: 'unread', label: '未读 ' + unreadSum } as FilterChip
    ];
  }

  /** M41：是否已归档（本地归档清单为准，列表实时过滤用） */
  private isArchivedId(sid: string): boolean {
    for (const a of this.archived) {
      if (a.id === sid) {
        return true;
      }
    }
    return false;
  }

  private passFilter(s: SessionInfo): boolean {
    if (this.filter === 'running') {
      return s.running;
    }
    if (this.filter === 'unread') {
      return this.unreadOf(s) > 0;
    }
    return true;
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

  /** M217：系统返回键先关本页自绘弹层/退出多选（原来直接退出 App 到桌面） */
  onBackPress(): boolean {
    if (this.moveFoldersOpen) {
      this.moveFoldersOpen = false;
      return true;
    }
    if (this.pvOpen) {
      this.pvOpen = false;
      return true;
    }
    if (this.multiDeleteConfirm) {
      this.multiDeleteConfirm = false;
      return true;
    }
    if (this.showFiles) {
      this.showFiles = false;
      return true;
    }
    if (this.menuSid.length > 0) {
      this.menuSid = '';
      return true;
    }
    if (this.pendingDeleteId.length > 0) {
      this.pendingDeleteId = '';
      return true;
    }
    if (this.renameId.length > 0) {
      this.renameId = '';
      return true;
    }
    if (this.selectMode) {
      this.selectMode = false;
      this.selectedIds = [];
      return true;
    }
    if (this.heatOpen) {
      this.heatOpen = false;
      return true;
    }
    if (this.searchText.length > 0) {
      this.searchText = '';
      return true;
    }
    return false;
  }

  build() {
    Stack() {
    Column() {
      // 顶栏：标题 + 服务器小字（左）/ 新对话（右）——设置入口已收归底部三键导航
      Row() {
        Column({ space: 2 }) {
          Text('对话')
            .fontSize(24 * this.fontScale)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
          Row({ space: 6 }) {
            Circle({ width: 7, height: 7 })
              .fill(this.linkColor())
              .shadow({ radius: 4, color: this.linkGlow(), offsetY: 0 })
              .animation({ duration: 200, curve: Curve.EaseOut })
            Text(this.serverLabel)
              .fontSize(11 * this.fontScale)
              .fontColor(this.cSub())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.link === 'off') {
              Text('已断开')
                .fontSize(11 * this.fontScale)
                .fontColor(this.dark ? '#F87171' : '#B42318')
            }
            if (this.daysCount() > 0) {
              Text('来过 ' + this.daysCount() + ' 天 · 足迹')
                .fontSize(11 * this.fontScale)
                .fontColor(this.cAccent())
                .maxLines(1)
                .onClick(() => {
                  this.openHeatmap();
                })
            }
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .padding({ left: 4 })
        Row({ space: 8 }) {
          // M216：展开文件树面板（只读浏览网关工作目录）
          Button() {
            SymbolGlyph($r('sys.symbol.folder'))
              .fontSize(22)
              .fontColor([this.cAccent()])
          }
          .height(40)
          .width(40)
          .type(ButtonType.Circle)
          .backgroundColor(this.cChipBg())
          .opacity(this.loggedOut ? 0.4 : 1)
          .onClick(() => {
            if (this.loggedOut) {
              promptAction.showToast({ message: '需要登录后使用', duration: 1800 });
              return;
            }
            this.openFiles();
          })
        }
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .constraintSize({ maxWidth: 640 })
      .padding({ left: 14, right: 14, top: this.sysTop() + 8, bottom: 8 })
      // M148：窗口透明——顶栏底色叠 alpha + 玻璃材质
      .backgroundColor(VisualFx.barBg(this.cCard()))
      .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())

      // M217：搜索框缩短 + 新建对话「＋」移到搜索框右侧（原顶栏右侧）
      Row({ space: 8 }) {
        TextInput({ text: this.searchText, placeholder: '搜索对话…' })
          .layoutWeight(1)
          .height(38)
          .fontSize(14 * this.fontScale)
          .backgroundColor(this.cCard())
          .fontColor(this.cMain())
          .placeholderColor(this.cSub())
          .caretColor(this.cAccent())
          .border({ width: 1, color: this.cBorder() })
          .borderRadius(12)
          .onChange((v: string) => {
            this.searchText = v;
          })
        // M217：有搜索词时给一个清空按钮（原来只能手工删字）
        if (this.searchText.length > 0) {
          Button() {
            SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭')
              .fontSize(20)
              .fontColor([this.cMain()])
          }
          .height(38)
          .width(38)
          .type(ButtonType.Circle)
          // M223b：底色比 cChipBg 加深一档（浅色 #D2D8E2 / 深色 #343E4E），在浅底上与页面对比更清楚
          .backgroundColor(this.dark ? '#343E4E' : '#D2D8E2')
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            this.searchText = '';
          })
        }
        Button() {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(20)
            .fontColor([this.cOnAccent()])
            .fontWeight(FontWeight.Medium)
        }
        .height(38)
        .width(38)
        .type(ButtonType.Circle)
        .backgroundColor(this.cAccent())
        .opacity(this.loggedOut ? 0.4 : 1)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .onClick(() => {
          if (this.loggedOut) {
            promptAction.showToast({ message: '需要登录后使用', duration: 1800 });
            return;
          }
          this.newSession();
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: 640 })
      .padding({ left: 14, right: 14, top: 8, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      // 筛选胶囊：全部 / 运行中 / 未读
      Row({ space: 8 }) {
        ForEach(this.filterChips(), (f: FilterChip) => {
          Text(f.label)
            .fontSize(12.5 * this.fontScale)
            .fontWeight(this.filter === f.key ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.filter === f.key ? this.cOnAccent() : this.cChipText())
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(18)
            .backgroundColor(this.filter === f.key ? this.cAccent() : this.cChipBg())
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick(() => {
              this.filter = f.key;
            })
        }, (f: FilterChip) => f.key + '-' + f.label)
        // 新建文件夹入口（空文件夹也能先建好，稍后把对话移进去）
        Text('＋ 文件夹')
          .fontSize(12.5 * this.fontScale)
          .fontColor(this.cAccent())
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(18)
          .backgroundColor(this.cChipBg())
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            this.openMovePicker([]);
          })
      }
      .width('100%')
      .constraintSize({ maxWidth: 640 })
      .padding({ left: 14, right: 14, top: 4, bottom: 4 })

      // M222：内容区包一层容器承载左右滑切筛选手势——原来挂在 List/空态 Column 上，
      // 列表内容不满一屏（如「运行中」只有 1 条）时 List 不滚动、手势收不到，卡在「运行中」切不动
      Column() {
      if (this.loggedOut) {
        Column() {
          SymbolGlyph($r('sys.symbol.ellipsis_bubble'))
            .fontSize(40)
            .fontColor([this.dark ? '#8B93A3' : '#6B7280'])
          Text('登录已退出').fontSize(16 * this.fontScale).fontColor(this.cMain()).margin({ top: 12 })
          Text('连接已断开，重新登录后继续对话').fontSize(13 * this.fontScale).fontColor(this.cSub()).margin({ top: 6 })
          Button('去登录')
            .fontSize(14.5 * this.fontScale)
            .fontColor(this.cOnAccent())
            .backgroundColor(this.cAccent())
            .height(42)
            .borderRadius(21)
            .padding({ left: 26, right: 26 })
            .margin({ top: 16 })
            .onClick(() => {
              replaceWithFade('pages/ConnectPage', { manual: true } as PageNavParams);
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.loading) {
        Column() {
          LoadingProgress().width(44).height(44)
          Text('加载会话…').fontSize(14 * this.fontScale).fontColor(this.cSub()).margin({ top: 10 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.errorText.length > 0) {
        Column() {
          Text(this.errorText)
            .fontSize(14 * this.fontScale)
            .fontColor(this.dark ? '#F87171' : '#B42318')
            .textAlign(TextAlign.Center)
            .width('80%')
          // C5：这里只会因 load() 失败进入错误视图（newSession 失败已改为 toast），
          // 重试逻辑与错误源匹配
          Button('重试')
            .margin({ top: 16 })
            .fontColor(this.cOnAccent())
            .backgroundColor(this.cAccent())
            .onClick(() => {
              this.load();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.sessions.length === 0) {
        Column() {
          SymbolGlyph($r('sys.symbol.ellipsis_bubble'))
            .fontSize(40)
            .fontColor([this.dark ? '#8B93A3' : '#6B7280'])
          Text('还没有对话').fontSize(16 * this.fontScale).fontColor(this.cMain()).margin({ top: 12 })
          Text('点右上角 ＋ 开始第一段对话').fontSize(13 * this.fontScale).fontColor(this.cSub()).margin({ top: 6 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.searchText.trim().length > 0 && this.displayRows().length === 0) {
        // C6：搜索无命中的空态（保留列表上下文，提示 + 清除搜索）
        Column() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(40)
            .fontColor([this.cSub()])
          Text('无匹配会话')
            .fontSize(16 * this.fontScale)
            .fontColor(this.cMain())
            .margin({ top: 12 })
          Text('试试其他关键词，或清除搜索查看全部')
            .fontSize(13 * this.fontScale)
            .fontColor(this.cSub())
            .margin({ top: 6 })
          Text('清除搜索')
            .fontSize(14 * this.fontScale)
            .fontColor(this.cAccent())
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .margin({ top: 8 })
            .onClick(() => {
              this.searchText = '';
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)

      } else if (this.displayRows().length === 0) {
        // 筛选后无结果（搜索已清空或仅按胶囊筛）
        Column() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(36)
            .fontColor([this.cSub()])
          Text('没有符合条件的对话')
            .fontSize(15 * this.fontScale)
            .fontColor(this.cMain())
            .margin({ top: 12 })
          Text('清除筛选')
            .fontSize(14 * this.fontScale)
            .fontColor(this.cAccent())
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .margin({ top: 8 })
            .onClick(() => {
              this.filter = 'all';
              this.searchText = '';
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)

      } else {
        Refresh({ refreshing: this.refreshing }) {
          List() {
            // 搜索词非空 → 平铺全部命中（覆盖文件夹内）；否则 近期行 + 底部折叠文件夹
            ForEach(this.displayRows(), (item: DisplayItem) => {
              ListItem() {
                Row() {
                  if (item.archivedItem !== undefined) {
                    this.archivedItemRow(item.archivedItem)
                  } else if (item.isArchiveRow) {
                    this.archivedRow()
                  } else if (item.isUserFolder) {
                    this.userFolderRow(item.userFolder!, item.folderCount, item.folderUnread)
                  } else if (item.isFolder) {
                    this.folderRow(item.folderCount, item.folderUnread)
                  } else if (item.isChild) {
                    this.folderChildRow(item.session!, item.childLast === true)
                  } else {
                    this.sessionRow(item.session!)
                  }
                }
                .width('100%')
                // M206：记录触摸起于会话行——行上的横滑（左滑操作）不参与空白区滑动切筛选
                .onTouch((ev: TouchEvent) => {
                  if (ev.type === TouchType.Down) {
                    this.rowTouchMs = Date.now();
                  }
                })
              }
              // M7批C 第 2 项：左滑删除（文件夹行不给滑动）；M40：归档子行左滑给「恢复」
              // 真机修复：end 必须传 builder 引用（SwipeActionItem.builder），
              // 之前 `end: this.deleteButton(...)` 是立即调用 @Builder → 每行无条件内联渲染红色删除钮
              // M40：文件夹容器子行（含归档子行）= isChild
              .swipeAction(item.isFolder || item.isUserFolder || item.isArchiveRow || this.selectMode
                || (item.session === null && item.archivedItem === undefined)
                ? { } as SwipeActionOptions
                : {
                  end: {
                    builder: (): void => {
                      if (item.archivedItem !== undefined) {
                        this.swipeRestore(item.archivedItem);
                      } else {
                        this.swipeActions(item.session!);
                      }
                    }
                  } as SwipeActionItem
                } as SwipeActionOptions)
              // 文件夹子行：ListItem 铺芯片底色保持文件夹容器连续（内层白色圆角卡片留出间隙）
              .backgroundColor(item.isChild === true ? this.cChipBg() : Color.Transparent)
              .borderRadius(item.isChild === true && item.childLast === true
                ? { bottomLeft: 14, bottomRight: 14 } : 0)
              // 子行容器内边距做留白（width('100%') 配 margin 会向右溢出压到文件夹边框）
              .padding(item.isChild === true ? { left: 4, right: 4, top: 4, bottom: 4 } : 0)
            }, (item: DisplayItem) => item.key + '-' + (this.dark ? 'D' : 'L') + this.fontScale)
          }
          // A3：列表容器与搜索框同一容器（左右 14、宽屏 640 居中），底部署名手势条避让
          .width('100%')
          .constraintSize({ maxWidth: 640 })
          .padding({ left: 14, right: 14, top: 2 })
          .layoutWeight(1)
          .contentEndOffset(this.sysBottom() + 86)
          .edgeEffect(EdgeEffect.Spring)
          .scrollBar(BarState.Off)
        }
        .onRefreshing(async () => {
          this.refreshing = true;
          await this.load();
          this.refreshing = false;
        })
        .layoutWeight(1)
      }
      }
      .width('100%')
      .layoutWeight(1)
      .parallelGesture(
        PanGesture({ direction: PanDirection.Horizontal, distance: 60 })
          .onActionStart(() => {
            this.panFromRow = Date.now() - this.rowTouchMs < 800;
          })
          .onActionEnd((e: GestureEvent) => {
            this.onBlankSwipeEnd(e);
          })
      )
      // M19：多选操作栏
      if (this.selectMode) {
        Row({ space: 10 }) {
          Text('已选 ' + this.selectedIds.length + ' 项')
            .fontSize(13.5 * this.fontScale)
            .fontColor(this.cSub())
            .layoutWeight(1)
          Button('取消')
            .fontSize(14)
            .height(38)
            .fontColor(this.dark ? '#D1D5DB' : '#374151')
            .backgroundColor(this.cChipBg())
            .borderRadius(12)
            .onClick(() => {
              this.selectMode = false;
              this.selectedIds = [];
            })
          Button('移动到文件夹')
            .fontSize(14)
            .height(38)
            .fontColor(this.cAccent())
            .backgroundColor(this.cChipBg())
            .borderRadius(12)
            .enabled(this.selectedIds.length > 0)
            .opacity(this.selectedIds.length > 0 ? 1 : 0.5)
            .onClick(() => {
              this.openMovePicker(this.selectedIds);
            })
          Button('删除')
            .fontSize(14)
            .height(38)
            .fontColor('#FFFFFF')
            .backgroundColor('#DC2626')
            .borderRadius(12)
            .enabled(this.selectedIds.length > 0)
            .opacity(this.selectedIds.length > 0 ? 1 : 0.5)
            .onClick(() => {
              // M217：批量删除先弹二次确认（原来点了立即删，不可恢复）
              this.multiDeleteConfirm = true;
            })
        }
        .width('100%')
        .constraintSize({ maxWidth: 640 })
        .padding({ left: 16, right: 16, top: 8, bottom: 8 + this.sysBottom() })
        .backgroundColor(this.cCard())
        .border({ width: { top: 1 }, color: this.cBorder() })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])

    // M19：重命名弹窗
    if (this.renameId.length > 0) {
      Column() {
        Column({ space: 10 }) {
          Text('重命名对话')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
          TextInput({ text: this.renameText, placeholder: '输入新标题' })
            .fontSize(15 * this.fontScale)
            .fontColor(this.cMain())
            .placeholderColor(this.cSub())
            .caretColor(this.cAccent())
            .backgroundColor(this.cChipBg())
            .borderRadius(12)
            .height(42)
            .onChange((v: string) => {
              this.renameText = v;
            })
          Row({ space: 10 }) {
            Button('取消')
              .fontSize(15)
              .fontColor(this.dark ? '#D1D5DB' : '#374151')
              .backgroundColor(this.dark ? '#2A3142' : '#EEF0F3')
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .onClick(() => {
                this.renameId = '';
              })
            Button('保存')
              .fontSize(15)
              .fontColor(this.cOnAccent())
              .backgroundColor(this.cAccent())
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .enabled(this.renameText.trim().length > 0)
              .opacity(this.renameText.trim().length > 0 ? 1 : 0.5)
              .onClick(() => {
                this.doRename();
              })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .padding(20)
        .width('84%')
        .constraintSize({ maxWidth: 420 })
        .borderRadius(18)
        .backgroundColor(this.cCard())
        .border({ width: 1, color: this.cBorder() })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.dark ? '#88000000' : '#66000000')
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.renameId = '';
      })
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }

    // M19：来过 N 天 · 足迹
    if (this.heatOpen) {
      Column() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('足迹').fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.cMain())
            Text('来过 ' + (this.heatDays > 0 ? this.heatDays : this.daysCount()) + ' 天')
              .fontSize(13 * this.fontScale)
              .fontColor(this.cSub())
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭').fontSize(18).fontColor([this.cSub()])
              .width(36).height(36)
              .onClick(() => {
                this.heatOpen = false;
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          if (this.heatLoading) {
            LoadingProgress().width(30).height(30).margin({ top: 8, bottom: 8 })
          } else {
            Scroll() {
              // M23：格子 9 + 间距 2 → 26 列共 284vp，卡片内宽放得下，最近有颜色的列不再被裁掉
              Row({ space: 2 }) {
                ForEach(this.weeks(), (wk: number) => {
                  Column({ space: 2 }) {
                    ForEach([0, 1, 2, 3, 4, 5, 6], (row: number) => {
                      Column()
                        .width(9)
                        .height(9)
                        .borderRadius(2)
                        .backgroundColor(this.heatColor(wk, row))
                    }, (row: number) => wk + '-' + row)
                  }
                }, (wk: number) => 'w' + wk)
              }
              .padding({ top: 2, bottom: 2 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
            Text('每一格是一天，颜色越深对话越多（最近 26 周）')
              .fontSize(11.5 * this.fontScale)
              .fontColor(this.cSub())
              .width('100%')
          }
        }
        .padding(18)
        .width('90%')
        .constraintSize({ maxWidth: 460 })
        .borderRadius(18)
        .backgroundColor(this.cCard())
        .border({ width: 1, color: this.cBorder() })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.dark ? '#88000000' : '#66000000')
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.heatOpen = false;
      })
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }

    // 删除确认弹窗（自绘，跟随 App 外观设置，不再用系统 AlertDialog 以免跟随系统深浅变味）
    if (this.pendingDeleteId.length > 0) {
      Column() {
        Column({ space: 8 }) {
          Text('删除会话')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
          Text('确定删除「' + this.pendingDeleteTitle + '」吗？删除后不可恢复。')
            .fontSize(14 * this.fontScale)
            .fontColor(this.cSub())
            .lineHeight(20)
          Row({ space: 10 }) {
            Button('取消')
              .fontSize(15)
              .fontColor(this.dark ? '#D1D5DB' : '#374151')
              .backgroundColor(this.dark ? '#2A3142' : '#EEF0F3')
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .onClick(() => {
                this.pendingDeleteId = '';
              })
            Button('删除')
              .fontSize(15)
              .fontColor('#FFFFFF')
              .backgroundColor('#DC2626')
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .onClick(() => {
                this.confirmDeleteYes();
              })
          }
          .width('100%')
          .margin({ top: 8 })
        }
        .padding(20)
        .width('84%')
        .constraintSize({ maxWidth: 420 })
        .borderRadius(18)
        .backgroundColor(this.cCard())
        .border({ width: 1, color: this.cBorder() })
        .shadow({ radius: 16, color: this.dark ? '#00000066' : '#00000026', offsetY: 4 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          // 拦截冒泡：点卡片内部不关闭
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.dark ? '#88000000' : '#66000000')
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.pendingDeleteId = '';
      })
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }

    // M217：多选批量删除二次确认弹窗（样式同单条删除确认）
    if (this.multiDeleteConfirm) {
      Column() {
        Column({ space: 8 }) {
          Text('删除会话')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
          Text('确定删除选中的 ' + this.selectedIds.length + ' 个会话吗？删除后不可恢复。')
            .fontSize(14 * this.fontScale)
            .fontColor(this.cSub())
            .lineHeight(20)
          Row({ space: 10 }) {
            Button('取消')
              .fontSize(15)
              .fontColor(this.dark ? '#D1D5DB' : '#374151')
              .backgroundColor(this.dark ? '#2A3142' : '#EEF0F3')
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .onClick(() => {
                this.multiDeleteConfirm = false;
              })
            Button('删除')
              .fontSize(15)
              .fontColor('#FFFFFF')
              .backgroundColor('#DC2626')
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .onClick(() => {
                this.multiDeleteConfirm = false;
                this.deleteSelected();
              })
          }
          .width('100%')
          .margin({ top: 8 })
        }
        .padding(20)
        .width('84%')
        .constraintSize({ maxWidth: 420 })
        .borderRadius(18)
        .backgroundColor(this.cCard())
        .border({ width: 1, color: this.cBorder() })
        .shadow({ radius: 16, color: this.dark ? '#00000066' : '#00000026', offsetY: 4 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          // 拦截冒泡：点卡片内部不关闭
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.dark ? '#88000000' : '#66000000')
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.multiDeleteConfirm = false;
      })
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }

    // M35：底部悬浮三键（覆盖在内容之上，玻璃透出列表）；M39：多选模式下让位给底部批量操作栏
    // M190：键盘弹出（搜索/重命名）时隐藏三键，避免被顶到输入法上方（同 M175 连接页）
    if (!this.selectMode && this.kbHeight <= 0) {
      Column() {
        BottomTabs({ active: 'chat', dark: this.dark })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.Transparent)
    }

    // M38：长按菜单底部抽屉——放在最上层（BottomTabs 之后），避免被悬浮导航遮挡；
    //      置顶/删除已由左滑承担，此处只保留重命名/归档/多选
    // M39：上边界明确（顶部把手条+顶部描边+上向投影）；手指滑过选项跟随光感高亮，松手瞬间闪光后执行
    if (this.menuSid.length > 0) {
      Column() {
        Column({ space: 2 }) {
          Row()
            .width(36)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.dark ? '#3DFFFFFF' : '#26000000')
            .margin({ top: 8, bottom: 4 })
          Text(this.menuTitle)
            .fontSize(12.5 * this.fontScale)
            .fontColor(this.cSub())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .padding({ left: 14, top: 6, bottom: 8 })
          this.menuItem(0, '重命名')
          this.menuItem(1, '归档')
          this.menuItem(2, '多选')
          this.menuItem(3, '移动到文件夹')
          Text('取消')
            .fontSize(15 * this.fontScale)
            .fontColor(this.cSub())
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 12, bottom: 12 })
            .margin({ top: 4 })
            .onClick(() => {
              this.menuSid = '';
            })
        }
        .padding({ left: 10, right: 10, bottom: this.sysBottom() + 10 })
        .borderRadius({ topLeft: 22, topRight: 22 })
        .backgroundColor(this.cCard())
        // M209：长按菜单半模态大面板 → ULTRA_THICK（不支持设备自动回退普通卡片底色）
        .systemMaterial(VisualFx.popupMaterial(true))
        .border({ width: { top: 1, left: 1, right: 1 }, color: this.cBorder() })
        .shadow({ radius: 24, color: this.dark ? '#B3000000' : '#33000000', offsetY: -4 })
        .width('100%')
        .constraintSize({ maxWidth: 640 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
        })
        .onTouch((ev: TouchEvent) => {
          this.onMenuTouch(ev);
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .backgroundColor('#00000080')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.menuSid = '';
      })
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }
    // 自建文件夹：移动到文件夹 / 新建文件夹 底部面板
    if (this.moveFoldersOpen) {
      Column() {
        Column({ space: 2 }) {
          Row()
            .width(36)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.dark ? '#3DFFFFFF' : '#26000000')
            .margin({ top: 8, bottom: 4 })
          Text(this.moveSids.length > 0 ? ('移动 ' + this.moveSids.length + ' 个对话到文件夹') : '新建文件夹')
            .fontSize(12.5 * this.fontScale)
            .fontColor(this.cSub())
            .width('100%')
            .padding({ left: 14, top: 6, bottom: 8 })
          if (this.moveSids.length > 0) {
            if (this.folders.length === 0) {
              Text('还没有文件夹，先在下面新建一个')
                .fontSize(13 * this.fontScale)
                .fontColor(this.cSub())
                .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            }
            ForEach(this.folders, (f: UserFolder) => {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.folder'))
                  .fontSize(16).fontColor([this.cAccent()])
                Text(f.name)
                  .fontSize(15 * this.fontScale)
                  .fontColor(this.cMain())
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text((f.sids !== undefined ? f.sids.length : 0) + ' 个')
                  .fontSize(12 * this.fontScale)
                  .fontColor(this.cSub())
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .onClick(() => {
                this.moveToFolder(f.id);
              })
            }, (f: UserFolder) => f.id + '-' + f.name + '-' + (f.sids !== undefined ? f.sids.length : 0))
          }
          Row({ space: 8 }) {
            TextInput({ text: this.newFolderName, placeholder: '新建文件夹名称' })
              .layoutWeight(1)
              .height(40)
              .fontSize(14 * this.fontScale)
              .fontColor(this.cMain())
              .placeholderColor(this.cSub())
              .caretColor(this.cAccent())
              .backgroundColor(this.cChipBg())
              .borderRadius(12)
              .onChange((v: string) => {
                this.newFolderName = v;
              })
            Button(this.moveSids.length > 0 ? '新建并移入' : '新建')
              .fontSize(14)
              .height(40)
              .fontColor(this.cOnAccent())
              .backgroundColor(this.cAccent())
              .borderRadius(12)
              .enabled(this.newFolderName.trim().length > 0)
              .opacity(this.newFolderName.trim().length > 0 ? 1 : 0.5)
              .onClick(() => {
                this.createFolderAndMove();
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 6 })
          .alignItems(VerticalAlign.Center)
          Text('取消')
            .fontSize(15 * this.fontScale)
            .fontColor(this.cSub())
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 12, bottom: 12 })
            .margin({ top: 2 })
            .onClick(() => {
              this.moveFoldersOpen = false;
            })
        }
        .padding({ left: 10, right: 10, bottom: this.sysBottom() + 10 })
        .borderRadius({ topLeft: 22, topRight: 22 })
        .backgroundColor(this.cCard())
        .systemMaterial(VisualFx.popupMaterial(true))
        .border({ width: { top: 1, left: 1, right: 1 }, color: this.cBorder() })
        .shadow({ radius: 24, color: this.dark ? '#B3000000' : '#33000000', offsetY: -4 })
        .width('100%')
        .constraintSize({ maxWidth: 640 })
        .onClick(() => {
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .backgroundColor('#00000080')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .onClick(() => {
        this.moveFoldersOpen = false;
      })
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }

    // M216：文件树侧滑面板（右侧抽屉 + 暗色遮罩）
    if (this.showFiles) {
      Row() {
        Column() {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.folder'))
              .fontSize(18)
              .fontColor([this.cAccent()])
            Column({ space: 2 }) {
              Text('文件')
                .fontSize(16 * this.fontScale)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.cMain())
              Text(this.fileRoot.length > 0 ? this.fileRoot : '网关工作目录')
                .fontSize(11 * this.fontScale)
                .fontColor(this.cSub())
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Row() {
              SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭')
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width(36)
            .height(36)
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .borderRadius(18)
            .backgroundColor(this.cChipBg())
            .onClick(() => {
              this.showFiles = false;
            })
          }
          .width('100%')
          .padding({ left: 14, right: 12, top: this.sysTop() + 10, bottom: 10 })
          .alignItems(VerticalAlign.Center)

          if (this.fileLoading) {
            Column() {
              LoadingProgress().width(30).height(30)
              Text('读取目录…').fontSize(13 * this.fontScale).fontColor(this.cSub()).margin({ top: 8 })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else if (this.fileError.length > 0) {
            Column({ space: 10 }) {
              Text(this.fileError)
                .fontSize(13 * this.fontScale)
                .fontColor(this.dark ? '#F87171' : '#B42318')
                .textAlign(TextAlign.Center)
                .width('86%')
              Text('重试')
                .fontSize(14 * this.fontScale)
                .fontColor(this.cAccent())
                .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor(this.cChipBg())
                .onClick(() => {
                  this.openFiles();
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else if (this.fsRows.length === 0) {
            Column() {
              Text('目录为空').fontSize(13 * this.fontScale).fontColor(this.cSub())
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            List() {
              ForEach(this.fsRows, (row: FsRow) => {
                ListItem() {
                  Row({ space: 6 }) {
                    if (row.isDir) {
                      SymbolGlyph(row.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                        .fontSize(13)
                        .fontColor([this.cSub()])
                    } else {
                      Text('')
                        .width(13)
                    }
                    SymbolGlyph(row.isDir ? $r('sys.symbol.folder') : $r('sys.symbol.doc_text_on_doc_text'))
                      .fontSize(16)
                      .fontColor([row.isDir ? this.cAccent() : this.cSub()])
                    Text(row.name)
                      .fontSize(13.5 * this.fontScale)
                      .fontColor(this.cMain())
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (!row.isDir) {
                      Text(this.previewKind(row.name).length > 0 ? '预览' : '复制路径')
                        .fontSize(10 * this.fontScale)
                        .fontColor(this.previewKind(row.name).length > 0 ? this.cAccent() : this.cSub())
                    }
                  }
                  .width('100%')
                  .height(40)
                  .padding({ left: 14 + row.depth * 16, right: 12 })
                  .alignItems(VerticalAlign.Center)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                  .onClick(() => {
                    this.onFsRowClick(row);
                  })
                }
              }, (row: FsRow) => row.key + '-' + (row.expanded ? 'e' : 'c') + '-' + (this.dark ? 'D' : 'L'))
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ bottom: this.sysBottom() + 12 })
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
          }
        }
        .width('82%')
        .constraintSize({ maxWidth: 380 })
        .height('100%')
        .backgroundColor(this.cCard())
        .borderRadius({ topLeft: 18, bottomLeft: 18 })
        .shadow({ radius: 20, color: this.dark ? '#B3000000' : '#33000000', offsetX: -4 })
        .onClick(() => {
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .backgroundColor('#00000066')
      .onClick(() => {
        this.showFiles = false;
      })
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }
    // M225：文件预览覆盖层（全屏，盖在文件树面板之上；文本/代码可长按选择复制）
    if (this.pvOpen) {
      Column() {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
            .fontSize(18)
            .fontColor([this.cAccent()])
          Column({ space: 2 }) {
            Text(this.pvName)
              .fontSize(16 * this.fontScale)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.cMain())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(this.pvPath)
              .fontSize(10.5 * this.fontScale)
              .fontColor(this.cSub())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Row() {
            SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
              .fontSize(15)
              .fontColor([this.cSub()])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(17)
          .backgroundColor(this.cChipBg())
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .onClick(() => {
            this.copyPath(this.pvPath);
          })

          Row() {
            SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭')
              .fontSize(16)
              .fontColor([this.cSub()])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(17)
          .backgroundColor(this.cChipBg())
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .onClick(() => {
            this.pvOpen = false;
          })
        }
        .width('100%')
        .padding({ left: 14, right: 12, top: this.sysTop() + 10, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        if (this.pvLoading) {
          Column() {
            LoadingProgress().width(30).height(30)
            Text('读取中…').fontSize(13 * this.fontScale).fontColor(this.cSub()).margin({ top: 8 })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.pvError.length > 0) {
          Column({ space: 10 }) {
            Text(this.pvError)
              .fontSize(13 * this.fontScale)
              .fontColor(this.dark ? '#F87171' : '#B42318')
              .textAlign(TextAlign.Center)
              .width('86%')
            Text('重试')
              .fontSize(14 * this.fontScale)
              .fontColor(this.cAccent())
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .borderRadius(12)
              .backgroundColor(this.cChipBg())
              .onClick(() => {
                const row: FsRow = {
                  key: this.pvPath, name: this.pvName, path: this.pvPath, isDir: false, depth: 0, expanded: false
                } as FsRow;
                this.openFsPreview(row);
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.pvKind === 'image') {
          Scroll() {
            Image(this.pvDataUrl)
              .width('100%')
              .objectFit(ImageFit.Contain)
              .borderRadius(12)
              .alt($r('app.media.app_icon'))
          }
          .width('100%')
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        } else if (this.pvBinary) {
          Column({ space: 10 }) {
            Text('这是二进制文件，暂不支持预览')
              .fontSize(13 * this.fontScale)
              .fontColor(this.cSub())
            Text('复制路径')
              .fontSize(14 * this.fontScale)
              .fontColor(this.cAccent())
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .borderRadius(12)
              .backgroundColor(this.cChipBg())
              .onClick(() => {
                this.copyPath(this.pvPath);
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 8 }) {
              Text(this.pvText.length > 0 ? this.pvText : '(空文件)')
                .fontSize(13 * this.fontScale)
                .fontFamily('JetBrainsMono')
                .fontColor(this.cMain())
                .lineHeight(20 * this.fontScale)
                .copyOption(CopyOptions.LocalDevice)
                .width('100%')
              if (this.pvTruncated) {
                Text('文件较大，仅预览开头部分')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .width('100%')
              }
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 14, right: 14, bottom: this.sysBottom() + 12 })
      .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }
    }
    .width('100%')
    .height('100%')
  
  }

  /** M216：打开文件树面板——先取默认工作目录，再列其直接子项 */
  private async openFiles(): Promise<void> {
    if (this.client === null) {
      return;
    }
    this.showFiles = true;
    this.fileLoading = true;
    this.fileError = '';
    this.fsRows = [];
    this.fsCache.clear();
    this.fsExpanded.clear();
    try {
      const root = await this.client.fsDefaultCwd();
      if (root.length === 0) {
        this.fileError = '无法获取网关工作目录';
        return;
      }
      this.fileRoot = root;
      const res = await this.client.fsList(root);
      if (res.error.length > 0) {
        this.fileError = '读取目录失败：' + res.error;
        return;
      }
      this.fsCache.set(root, res.entries);
      this.rebuildFsRows(root);
    } catch (e) {
      const err = e as Error;
      this.fileError = err.message.length > 0 ? err.message : '读取目录失败';
    } finally {
      this.fileLoading = false;
    }
  }

  /** M216：把已加载的目录缓存按展开状态压平成可见行列表 */
  private rebuildFsRows(root: string): void {
    const out: Array<FsRow> = [];
    const walk = (dir: string, depth: number): void => {
      const entries = this.fsCache.get(dir);
      if (entries === undefined) {
        return;
      }
      for (const e of entries) {
        const exp = this.fsExpanded.has(e.path);
        out.push({ key: e.path, name: e.name, path: e.path, isDir: e.isDirectory, depth: depth, expanded: exp } as FsRow);
        if (e.isDirectory && exp) {
          walk(e.path, depth + 1);
        }
      }
    };
    walk(root, 0);
    this.fsRows = out;
  }

  /** M225：按扩展名判断文件能否预览（'text' 文本/代码 / 'image' 图片 / '' 不支持预览） */
  private previewKind(name: string): string {
    const dot = name.lastIndexOf('.');
    if (dot < 0) {
      return '';
    }
    const ext = name.substring(dot).toLowerCase();
    const textExts: Array<string> = [
      '.txt', '.md', '.markdown', '.json', '.jsonc', '.js', '.mjs', '.cjs', '.jsx', '.ts', '.tsx',
      '.ets', '.py', '.sh', '.zsh', '.bash', '.yaml', '.yml', '.toml', '.ini', '.conf', '.cfg',
      '.xml', '.html', '.htm', '.css', '.scss', '.less', '.csv', '.tsv', '.log', '.sql',
      '.java', '.kt', '.go', '.rs', '.c', '.h', '.cpp', '.hpp', '.cs', '.php', '.rb', '.lua',
      '.vue', '.svelte', '.dart', '.swift', '.gradle', '.env', '.gitignore', '.dockerfile',
      '.bat', '.ps1', '.txt', '.properties', '.rst', '.tex'
    ];
    const imgExts: Array<string> = ['.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg'];
    if (imgExts.indexOf(ext) >= 0) {
      return 'image';
    }
    if (textExts.indexOf(ext) >= 0) {
      return 'text';
    }
    if (name.toLowerCase() === 'dockerfile' || name.toLowerCase() === 'makefile') {
      return 'text';
    }
    return '';
  }

  /** M225：打开文件预览（文本/代码 → read-text；图片 → read-data-url） */
  private async openFsPreview(row: FsRow): Promise<void> {
    if (this.client === null) {
      return;
    }
    const kind = this.previewKind(row.name);
    this.pvOpen = true;
    this.pvName = row.name;
    this.pvPath = row.path;
    this.pvKind = kind;
    this.pvLoading = true;
    this.pvError = '';
    this.pvText = '';
    this.pvDataUrl = '';
    this.pvTruncated = false;
    this.pvBinary = false;
    try {
      if (kind === 'image') {
        const url = await this.client.fsReadDataUrl(row.path);
        if (url.length === 0) {
          this.pvError = '无法读取图片内容';
        } else {
          this.pvDataUrl = url;
        }
      } else {
        const res = await this.client.fsReadText(row.path);
        this.pvBinary = res.binary;
        this.pvTruncated = res.truncated;
        this.pvText = res.text;
      }
    } catch (e) {
      const err = e as Error;
      this.pvError = err.message.length > 0 ? err.message : '读取文件失败';
    } finally {
      this.pvLoading = false;
    }
  }

  /** 复制文件路径（预览页/不可预览文件共用） */
  private copyPath(path: string): void {
    try {
      const data = pasteboard.createPlainTextData(path);
      pasteboard.getSystemPasteboard().setData(data, () => {
      });
      promptAction.showToast({ message: '已复制路径', duration: 1500 });
    } catch (e) {
      promptAction.showToast({ message: '复制失败', duration: 1500 });
    }
  }

  /** M216/M225：目录点击 = 展开/折叠（首次展开懒加载子项）；可预览文件点击 = 预览；其他文件 = 复制完整路径 */
  private async onFsRowClick(row: FsRow): Promise<void> {
    if (!row.isDir) {
      if (this.previewKind(row.name).length > 0) {
        this.openFsPreview(row);
      } else {
        this.copyPath(row.path);
      }
      return;
    }
    if (this.fsExpanded.has(row.path)) {
      this.fsExpanded.delete(row.path);
      this.rebuildFsRows(this.fileRoot);
      return;
    }
    if (!this.fsCache.has(row.path)) {
      if (this.client === null) {
        return;
      }
      try {
        const res = await this.client.fsList(row.path);
        if (res.error.length > 0) {
          promptAction.showToast({ message: '读取目录失败：' + res.error, duration: 2000 });
          return;
        }
        this.fsCache.set(row.path, res.entries);
      } catch (e) {
        const err = e as Error;
        promptAction.showToast({ message: err.message.length > 0 ? err.message : '读取目录失败', duration: 2000 });
        return;
      }
    }
    this.fsExpanded.add(row.path);
    this.rebuildFsRows(this.fileRoot);
  }

  /** 全屏沉浸：状态栏避让（vp） */
  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  /** 全屏沉浸：手势条避让（vp） */
  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }

  /** M19：足迹热力格（26 周 × 7 天，今天在最后一格） */
  private weeks(): Array<number> {
    const arr: Array<number> = [];
    for (let i = 0; i < 26; i++) {
      arr.push(i);
    }
    return arr;
  }

  private heatColor(wk: number, row: number): string {
    const idx = wk * 7 + row;
    const now = new Date();
    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    const d = new Date(today - (181 - idx) * 86400000);
    const k = this.dayKey(d);
    const cnt = this.heatCounts[k] !== undefined ? this.heatCounts[k] : 0;
    if (cnt <= 0) {
      return this.cChipBg();
    }
    const acc = this.cAccent();
    if (cnt === 1) {
      return '#99' + acc.substring(1);
    }
    if (cnt === 2) {
      return '#CC' + acc.substring(1);
    }
    return acc;
  }

  /** M19：长按菜单项；M39：滑过/按下时主题柔光跟随，松手闪光（光感） */
  @Builder
  menuItem(idx: number, label: string) {
    Text(label)
      .fontSize(16 * this.fontScale)
      .fontWeight((this.menuHover === idx || this.menuFlash === idx) ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.menuFlash === idx ? this.cOnAccent()
        : (this.menuHover === idx ? this.cAccent() : this.cMain()))
      .width('100%')
      .textAlign(TextAlign.Center)
      .padding({ top: 13, bottom: 13 })
      .borderRadius(18)
      .backgroundColor(this.menuFlash === idx ? this.cAccent()
        : (this.menuHover === idx ? '#1F' + this.cAccent().substring(1) : Color.Transparent))
      .shadow(this.menuFlash === idx
        ? { radius: 26, color: '#99' + this.cAccent().substring(1), offsetY: 0 }
        : (this.menuHover === idx
          ? { radius: 16, color: '#66' + this.cAccent().substring(1), offsetY: 0 }
          : { radius: 0, color: Color.Transparent, offsetY: 0 }))
      .animation({ duration: 150, curve: Curve.EaseOut })
      .onAreaChange((_o: Area, n: Area) => {
        this.menuRowRect[idx] = [Number(n.globalPosition.x), Number(n.globalPosition.y),
          Number(n.width), Number(n.height)];
      })
  }

  /** M39：长按菜单触摸——跟随手指高亮；松手在某一项上则闪光后执行 */
  private onMenuTouch(ev: TouchEvent): void {
    if (ev.touches.length === 0) {
      return;
    }
    const x = ev.touches[0].windowX;
    const y = ev.touches[0].windowY;
    const hit = this.menuHit(x, y);
    if (ev.type === TouchType.Down) {
      if (this.menuFlashTimer > 0) {
        clearTimeout(this.menuFlashTimer);
        this.menuFlashTimer = -1;
        this.menuFlash = -1;
      }
      if (this.menuHover !== hit) {
        this.menuHover = hit;
      }
    } else if (ev.type === TouchType.Move) {
      if (this.menuHover !== hit) {
        this.menuHover = hit;
      }
    } else if (ev.type === TouchType.Up) {
      this.menuHover = -1;
      if (hit >= 0) {
        this.flashAndRunMenu(hit);
      }
    } else {
      this.menuHover = -1;
    }
  }

  /** M39：触点命中的菜单项（-1=不在任何项上） */
  private menuHit(x: number, y: number): number {
    for (let i = 0; i < 4; i++) {
      const r = this.menuRowRect[i];
      if (r !== undefined && r.length === 4 && x >= r[0] && x <= r[0] + r[2] && y >= r[1] && y <= r[1] + r[3]) {
        return i;
      }
    }
    return -1;
  }

  /** M39：点击光感——先闪 170ms 主题光，再执行动作 */
  private flashAndRunMenu(idx: number): void {
    if (this.menuFlashTimer > 0) {
      clearTimeout(this.menuFlashTimer);
    }
    this.menuFlash = idx;
    this.menuFlashTimer = setTimeout(() => {
      this.menuFlashTimer = -1;
      this.menuFlash = -1;
      this.runMenuItem(idx);
    }, 170);
  }

  /** M39：执行长按菜单动作（0 重命名 / 1 归档 / 2 多选） */
  private runMenuItem(idx: number): void {
    if (idx === 0) {
      this.renameId = this.menuSid;
      this.renameText = this.menuTitle === '(未命名对话)' ? '' : this.menuTitle;
      this.menuSid = '';
    } else if (idx === 1) {
      const sid = this.menuSid;
      const t = this.menuTitle;
      const s = this.findSession(sid);
      this.menuSid = '';
      this.archiveSession(sid, t === '(未命名对话)' ? '' : t, s !== null ? s.preview : '',
        s !== null ? s.lastActiveAt : '');
    } else if (idx === 2) {
      this.menuSid = '';
      this.selectMode = true;
      this.selectedIds = [];
    } else if (idx === 3) {
      const sid = this.menuSid;
      this.menuSid = '';
      this.openMovePicker([sid]);
    }
  }

  /** M19：已归档折叠行；M40：外观/几何与「更早的对话」文件夹头完全对齐（同圆角/同间距/同内距） */
  @Builder
  archivedRow() {
    Row() {
      SymbolGlyph($r('sys.symbol.archivebox'))
        .fontSize(15).fontColor([this.cSub()])
      Text('已归档（' + this.archived.length + '）')
        .fontSize(14 * this.fontScale)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.cSub())
        .layoutWeight(1)
        .margin({ left: 8 })
      SymbolGlyph(this.archivedOpen ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
        .fontSize(14).fontColor([this.cSub()])
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(this.cChipBg())
    .borderRadius(this.archivedOpen ? { topLeft: 14, topRight: 14 } : 14)
    .margin(this.archivedOpen ? { top: 4 } : { top: 4, bottom: 4 })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.archivedOpen = !this.archivedOpen;
    })
  }

  /** M19：已归档条目（可恢复）；M40：卡片外观对齐文件夹子会话；M42：补回摘要行与右侧时间 */
  @Builder
  archivedItemRow(a: ArchItem) {
    Row({ space: 10 }) {
      Row() {
        Text(a.title.length > 0 ? a.title.substring(0, 1) : '#')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(18)
      .backgroundColor(this.avatarColorByTitle(a.title, a.id))
      Column({ space: 2 }) {
        Text(a.title.length > 0 ? a.title : '(未命名对话)')
          .fontSize(15.5 * this.fontScale)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.cMain())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.archPreview(a).length > 0) {
          Text(this.archPreview(a))
            .fontSize(13 * this.fontScale)
            .fontColor(this.cSub())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.archTime(a).length > 0) {
        Text(this.archTime(a))
          .fontSize(11 * this.fontScale)
          .fontColor(this.cSub())
          .maxLines(1)
      }
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .padding({ left: 10, right: 12, top: 13, bottom: 13 })
    .borderRadius(12)
    .backgroundColor(this.cCard())
  }

  /** M42：归档记录摘要（新记录自带；旧记录回退到当前列表里的同 id 会话） */
  private archPreview(a: ArchItem): string {
    if (a.preview !== undefined && a.preview.length > 0) {
      return a.preview;
    }
    const s = this.findSession(a.id);
    return s !== null ? s.preview : '';
  }

  /** M42：归档记录最近时间（同上回退） */
  private archTime(a: ArchItem): string {
    if (a.lastActiveAt !== undefined && a.lastActiveAt.length > 0) {
      return fmtTime(a.lastActiveAt);
    }
    const s = this.findSession(a.id);
    return s !== null ? fmtTime(s.lastActiveAt) : '';
  }

  /** M40：归档子行左滑动作——「恢复」（与文件夹子会话左滑动作同尺寸同位置） */
  @Builder
  swipeRestore(a: ArchItem) {
    Row({ space: 4 }) {
      Column() {
        SymbolGlyph($r('sys.symbol.arrow_counterclockwise'))
          .fontSize(16)
          .fontColor([this.cOnAccent()])
        Text('恢复')
          .fontSize(11)
          .fontColor(this.cOnAccent())
          .margin({ top: 3 })
      }
      .justifyContent(FlexAlign.Center)
      .width(60)
      .height(60)
      .borderRadius(18)
      .backgroundColor(this.cAccent())
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.restoreArchived(a);
      })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 4, right: 4 })
  }

  /** 自建文件夹行：名称 + 数量 + 未读和 + 展开箭头；点击展开/收起，长按删除文件夹 */
  @Builder
  userFolderRow(f: UserFolder, count: number, unreadSum: number) {
    Row() {
      SymbolGlyph($r('sys.symbol.folder'))
        .fontSize(15).fontColor([this.cAccent()])
      Text(f.name)
        .fontSize(14 * this.fontScale)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.cMain())
        .layoutWeight(1)
        .margin({ left: 8 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(count + ' 个')
        .fontSize(12 * this.fontScale)
        .fontColor(this.cSub())
        .margin({ right: 6 })
      if (unreadSum > 0) {
        Text(unreadSum > 99 ? '99+' : '+' + unreadSum)
          .fontSize(11)
          .fontColor('#FFFFFF')
          .backgroundColor('#DC2626')
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(999)
          .margin({ right: 6 })
      }
      if (this.userFolderOpen(f.id)) {
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(14).fontColor([this.cSub()])
      } else {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14).fontColor([this.cSub()])
      }
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.toggleUserFolder(f.id);
    })
    .gesture(
      LongPressGesture({ repeat: false, duration: 500 })
        .onAction(() => {
          this.deleteFolder(f);
        })
    )
    .backgroundColor(this.cChipBg())
    // 只有展开且有子行时才把下边缘连成卡片（原来空文件夹展开后下边缘是直角）
    .borderRadius((this.userFolderOpen(f.id) && count > 0) ? { topLeft: 14, topRight: 14 } : 14)
    .margin((this.userFolderOpen(f.id) && count > 0) ? { top: 4 } : { top: 4, bottom: 4 })
  }

  @Builder
  folderRow(count: number, unreadSum: number) {
    Row() {
      SymbolGlyph($r('sys.symbol.folder'))
        .fontSize(15).fontColor([this.cSub()])
      Text('更早的对话（' + count + '）')
        .fontSize(14 * this.fontScale)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.cSub())
        .layoutWeight(1)
        .margin({ left: 8 })
      if (unreadSum > 0) {
        Text(unreadSum > 99 ? '99+' : '+' + unreadSum)
          .fontSize(11)
          .fontColor('#FFFFFF')
          .backgroundColor('#DC2626')
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(999)
          .margin({ right: 6 })
      }
      if (this.folderOpen) {
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(14).fontColor([this.cSub()])
      } else {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14).fontColor([this.cSub()])
      }
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.folderOpen = !this.folderOpen;
    })
    .backgroundColor(this.cChipBg())
    .borderRadius(this.folderOpen ? { topLeft: 14, topRight: 14 } : 14)
    .margin(this.folderOpen ? { top: 4 } : { top: 4, bottom: 4 })
  }

  /** M32b：文件夹内嵌会话行——外观连成文件夹卡片内部，但为独立 ListItem，可左滑置顶/删除 */
  @Builder
  folderChildRow(s: SessionInfo, last: boolean) {
    Row({ space: 10 }) {
      // M220：多选模式下与普通行一致显示勾选框（原来只靠点击切换、界面无勾选框 → 像「选不中」）
      if (this.selectMode) {
        Checkbox({ name: s.sessionId })
          .select(this.selectedIds.indexOf(s.sessionId) >= 0)
          .selectedColor(AppTheme.checkFill())
          .unselectedColor(AppTheme.checkOutline())
          .width(22)
          .height(22)
          .hitTestBehavior(HitTestMode.None)
      }
      Row() {
        Text(s.title.length > 0 ? s.title.substring(0, 1) : '#')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(18)
      .backgroundColor(this.avatarColor(s))
      Column({ space: 2 }) {
        Row({ space: 5 }) {
          if (s.running && this.showRunDot) {
            // M58：运行中小圆点呼吸态（与会话内「生成中」圆点同款动效）；M59 显隐延迟
            Circle({ width: 7, height: 7 })
              .fill(this.cAccent())
              .opacity(this.runBreath)
              .scale({ x: 0.8 + 0.3 * this.runBreath, y: 0.8 + 0.3 * this.runBreath })
          }
          if (s.pinned) {
            SymbolGlyph($r('sys.symbol.pin_fill'))
              .fontSize(12)
              .fontColor([this.cAccent()])
          }
          Text(s.title.length > 0 ? s.title : '(未命名对话)')
            .fontSize(15.5 * this.fontScale)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.cMain())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .alignItems(VerticalAlign.Center)
        .width('100%')
        if (s.preview.length > 0 && this.showRowPreview()) {
          Text(s.preview)
            .fontSize(13 * this.fontScale)
            .fontColor(this.cSub())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Column({ space: 5 }) {
        Text(fmtTime(s.lastActiveAt))
          .fontSize(11 * this.fontScale)
          .fontColor(this.cSub())
          .maxLines(1)
        if (this.unreadOf(s) > 0) {
          Text(this.unreadOf(s) > 99 ? '99+' : '+' + this.unreadOf(s))
            .fontSize(11)
            .fontColor('#FFFFFF')
            .backgroundColor('#DC2626')
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .borderRadius(999)
        }
      }
      .alignItems(HorizontalAlign.End)
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .padding({ left: 10, right: 12, top: 13, bottom: 13 })
    .backgroundColor(this.cCard())
    .borderRadius(12)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      if (this.selectMode) {
        this.toggleSelect(s.sessionId);
        return;
      }
      this.openSession(s);
    })
    .gesture(LongPressGesture({ repeat: false, duration: 420 })
      .onAction(() => {
        if (!this.selectMode) {
          this.openRowMenu(s);
        }
      }))
  }

  /** 对话行：紧凑一行半（头像 36 + 标题/预览 + 右侧时间/未读），无阴影，靠留白分组 */
  @Builder
  sessionRow(s: SessionInfo) {
    Row({ space: 10 }) {
      if (this.selectMode) {
        Checkbox({ name: s.sessionId })
          .select(this.selectedIds.indexOf(s.sessionId) >= 0)
          .selectedColor(AppTheme.checkFill())
          .unselectedColor(AppTheme.checkOutline())
          .width(22)
          .height(22)
          .hitTestBehavior(HitTestMode.None)
      }

      Row() {
        Text(s.title.length > 0 ? s.title.substring(0, 1) : '#')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(18)
      .backgroundColor(this.avatarColor(s))
      Column({ space: 2 }) {
        Row({ space: 5 }) {
          if (s.running && this.showRunDot) {
            // M58：运行中小圆点呼吸态（与会话内「生成中」圆点同款动效）；M59 显隐延迟
            Circle({ width: 7, height: 7 })
              .fill(this.cAccent())
              .opacity(this.runBreath)
              .scale({ x: 0.8 + 0.3 * this.runBreath, y: 0.8 + 0.3 * this.runBreath })
          }
          if (s.pinned) {
            SymbolGlyph($r('sys.symbol.pin_fill'))
              .fontSize(12)
              .fontColor([this.cAccent()])
          }
          Text(s.title.length > 0 ? s.title : '(未命名对话)')
            .fontSize(15.5 * this.fontScale)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.cMain())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .alignItems(VerticalAlign.Center)
        .width('100%')
        if (s.preview.length > 0 && this.showRowPreview()) {
          Text(s.preview)
            .fontSize(13 * this.fontScale)
            .fontColor(this.cSub())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Column({ space: 5 }) {
        Text(fmtTime(s.lastActiveAt))
          .fontSize(11 * this.fontScale)
          .fontColor(this.cSub())
          .maxLines(1)
        if (this.unreadOf(s) > 0) {
          Text(this.unreadOf(s) > 99 ? '99+' : '+' + this.unreadOf(s))
            .fontSize(11)
            .fontColor('#FFFFFF')
            .backgroundColor('#DC2626')
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .borderRadius(999)
        }
      }
      .alignItems(HorizontalAlign.End)
    }
    .alignItems(VerticalAlign.Center)
    .padding({ left: 10, right: 12, top: this.rowPadV(), bottom: this.rowPadV() })
    .borderRadius(18)
    .backgroundColor(this.cCard())
    .border({ width: 1, color: this.cBorder() })
    .width('100%')
    .margin({ top: this.rowGapV(), bottom: this.rowGapV() })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .onClick(() => {
      if (this.selectMode) {
        this.toggleSelect(s.sessionId);
        return;
      }
      this.openSession(s);
    })
    .gesture(LongPressGesture({ repeat: false, duration: 420 })
      .onAction(() => {
        if (!this.selectMode) {
          this.openRowMenu(s);
        }
      }))
  }

  /** M225：会话头像色——按标题首字符取色（同首字同色、不同首字不同色，7 色板）；
   *  标题为空（未命名）时退回按 id 哈希取色 */
  private avatarColor(s: SessionInfo): string {
    return this.avatarColorByTitle(s.title, s.sessionId);
  }

  /** 按标题首字取头像色（中文/英文统一按首字符 code 散列到 7 色板） */
  private avatarColorByTitle(title: string, fallbackId: string): string {
    const palette: Array<string> = ['#5B8DEF', '#34C759', '#BF5AF2', '#FF9F0A', '#64D2FF', '#5E5CE6', '#FF375F'];
    if (title.length > 0) {
      const code = title.charCodeAt(0);
      const idx = Math.floor((code * 2654435761) % 4294967296) % palette.length;
      return palette[idx];
    }
    return this.avatarColorById(fallbackId);
  }

  /** M40：按 id 取头像色（无标题时的兜底，复用同一色板） */
  private avatarColorById(id: string): string {
    const palette: Array<string> = ['#5B8DEF', '#34C759', '#BF5AF2', '#FF9F0A', '#64D2FF', '#5E5CE6', '#FF375F'];
    let h = 0;
    for (let i = 0; i < id.length; i++) {
      h = (h * 31 + id.charCodeAt(i)) % 997;
    }
    return palette[h % palette.length];
  }

  /** M11：左滑双动作（置顶蓝/灰 + 删除红）；容器 height('100%') 撑满 ListItem 行高，
   *  动作钮垂直居中、等高，随卡片实际高度自适应（修复删除钮定高不对齐） */
  @Builder
  swipeActions(s: SessionInfo) {
    // 间距统一为 4：置顶↔卡片、置顶↔删除、删除↔边距 三处等宽；按钮 60×60 正方形、垂直居中于卡片
    Row({ space: 4 }) {
      Column() {
        if (s.pinned) {
          SymbolGlyph($r('sys.symbol.pin_slash'))
            .fontSize(16)
            .fontColor(['#FFFFFF'])
        } else {
          SymbolGlyph($r('sys.symbol.pin_fill'))
            .fontSize(16)
            .fontColor(['#FFFFFF'])
        }
        Text(s.pinned ? '取消置顶' : '置顶')
          .fontSize(11)
          .fontColor('#FFFFFF')
          .margin({ top: 3 })
      }
      .justifyContent(FlexAlign.Center)
      .width(60)
      .height(60)
      .borderRadius(18)
      .backgroundColor(s.pinned ? '#8E8E93' : '#2563EB')
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.togglePin(s);
      })
      Column() {
        SymbolGlyph($r('sys.symbol.trash'))
          .fontSize(16)
          .fontColor(['#FFFFFF'])
        Text('删除')
          .fontSize(11)
          .fontColor('#FFFFFF')
          .margin({ top: 3 })
      }
      .justifyContent(FlexAlign.Center)
      .width(60)
      .height(60)
      .borderRadius(18)
      .backgroundColor('#DC2626')
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.confirmDelete(s);
      })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 4, right: 4 })
  }

  /** M11：置顶切换——canonical session.mutate sidebar；乐观更新本地列表 */
  private async togglePin(s: SessionInfo): Promise<void> {
    const target = !s.pinned;
    // 乐观更新（收据重放幂等，失败回滚）
    const next: Array<SessionInfo> = [];
    for (const it of this.sessions) {
      if (it.sessionId === s.sessionId) {
        next.push({ sessionId: it.sessionId, title: it.title, preview: it.preview,
          running: it.running, lastActiveAt: it.lastActiveAt, messageCount: it.messageCount,
          pinned: target } as SessionInfo);
      } else {
        next.push(it);
      }
    }
    this.sessions = next;
    try {
      const server = await getServer(this.ctx!);
      const cookie = await getCookie(this.ctx!);
      const g = ensureGateway(server, cookie);
      await g.ensureConnected();
      await g.pinSession(s.sessionId, target);
      promptAction.showToast({ message: target ? '已置顶' : '已取消置顶', duration: 2000 });
    } catch (e) {
      // 回滚
      const back: Array<SessionInfo> = [];
      for (const it of this.sessions) {
        if (it.sessionId === s.sessionId) {
          back.push({ sessionId: it.sessionId, title: it.title, preview: it.preview,
            running: it.running, lastActiveAt: it.lastActiveAt, messageCount: it.messageCount,
            pinned: s.pinned } as SessionInfo);
        } else {
          back.push(it);
        }
      }
      this.sessions = back;
      const err = e as Error;
      promptAction.showToast({ message: '置顶失败: ' + err.message, duration: 3000 });
    }
  }


  /** 二次确认弹窗（自绘，跟随 App 主题）→ canonical session.mutate delete */
  private confirmDelete(s: SessionInfo): void {
    this.pendingDeleteId = s.sessionId;
    this.pendingDeleteTitle = s.title.length > 0 ? s.title : '未命名会话';
  }

  /** 弹窗点「删除」 */
  private confirmDeleteYes(): void {
    const sid = this.pendingDeleteId;
    this.pendingDeleteId = '';
    if (sid.length > 0) {
      this.doDelete(sid);
    }
  }

  private async doDelete(sessionId: string): Promise<void> {
    const server = await getServer(this.ctx!);
    const cookie = await getCookie(this.ctx!);
    const g = ensureGateway(server, cookie);
    try {
      await g.ensureConnected();
      await g.deleteSession(sessionId);
      // 本地列表移除
      const next: Array<SessionInfo> = [];
      for (const it of this.sessions) {
        if (it.sessionId !== sessionId) {
          next.push(it);
        }
      }
      this.sessions = next;
      promptAction.showToast({ message: '已删除', duration: 2000 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '删除失败: ' + err.message, duration: 3000 });
    }
  }

  private unreadOf(s: SessionInfo): number {
    const v = this.unread[s.sessionId];
    return v !== undefined && v > 0 ? v : 0;
  }

  /** 打开会话：未读清零落盘 → 进 ChatPage */
  private async openSession(s: SessionInfo): Promise<void> {
    this.lastOpenedSid = s.sessionId;
    if (this.ctx !== null) {
      // M194：水位写「最大行 id」而不是 message_count——原来写小整数会让下一次未读计算掉进旧值迁移分支，
      // 每次打开会话都把未读水位打回原形、本次/下次都不报未读
      this.markSeenByPage(s.sessionId);
      const nextU: Record<string, number> = {} as Record<string, number>;
      for (const k of Object.keys(this.unread)) {
        nextU[k] = this.unread[k];
      }
      nextU[s.sessionId] = 0;
      this.unread = nextU;
        this.syncBadge();
    }
    router.pushUrl({
      url: 'pages/ChatPage',
      params: { sessionId: s.sessionId, title: s.title } as ChatParams
    });
  }

  /** M194：把某会话的已读水位刷成「最新一页的最大行 id」（与 ChatPage.markSeenNow 同口径） */
  private async markSeenByPage(sessionId: string): Promise<void> {
    if (this.ctx === null || this.client === null || sessionId.length === 0) {
      return;
    }
    try {
      const pg = await this.client.messagesPage(sessionId, 20, '');
      let maxId = 0;
      for (const r of pg.rows) {
        if (r.id !== undefined && r.id > maxId) {
          maxId = r.id;
        }
      }
      if (maxId > 0) {
        await setSeenCount(this.ctx, sessionId, maxId);
      }
    } catch (e) {
      // 拉取失败：交给 ChatPage 打开后的 markSeenNow 再校准
    }
  }

  // ── M7批C 第 7 项：展示行组装（搜索平铺 / 近期+文件夹） ──

  private epochOf(s: SessionInfo): number {
    if (/^[0-9]+(\.[0-9]+)?$/.test(s.lastActiveAt)) {
      return parseFloat(s.lastActiveAt);
    }
    const d = new Date(s.lastActiveAt);
    return isNaN(d.getTime()) ? 0 : d.getTime() / 1000;
  }

  /** M24：行键带上 running/未读，状态变化时 ForEach 才重建该行（否则绿点/未读角标不刷新） */
  private rowKey(s: SessionInfo): string {
    const u = this.unreadOf(s);
    return s.sessionId + (s.pinned ? '-p1' : '-p0') + (s.running ? '-r1' : '-r0')
      + '-u' + (u > 0 ? u : 0) + '-m' + s.messageCount;
  }

  private matchesSearch(s: SessionInfo, q: string): boolean {
    return s.title.toLowerCase().indexOf(q) >= 0 || s.preview.toLowerCase().indexOf(q) >= 0;
  }

  private recentSessions(): Array<SessionInfo> {
    const cutoff = Date.now() / 1000 - FOLDER_DAYS * 86400;
    // M11：置顶会话不进 5 天收纳文件夹（始终平铺展示）
    // 已放进自建文件夹的会话不在近期列表重复出现
    return this.sorted().filter((s: SessionInfo): boolean =>
      (s.pinned || this.epochOf(s) > cutoff) && !this.inAnyFolder(s.sessionId));
  }

  private folderSessions(): Array<SessionInfo> {
    const cutoff = Date.now() / 1000 - FOLDER_DAYS * 86400;
    return this.sorted().filter((s: SessionInfo): boolean =>
      !s.pinned && this.epochOf(s) <= cutoff && !this.inAnyFolder(s.sessionId));
  }

  private sorted(): Array<SessionInfo> {
    // M11：置顶组在前（组内仍按 last_active 倒序）；M18：再按筛选胶囊过滤
    // M41：按当前归档集合实时过滤（避免并发刷新把已归档会话又放回主列表）
    return this.sessions.slice()
      .filter((s: SessionInfo): boolean => !this.isArchivedId(s.sessionId))
      // M225：分组时跳过 message_count=0 的空会话（新建后没发过消息的，不在列表里占位）
      .filter((s: SessionInfo): boolean => s.messageCount > 0)
      .filter((s: SessionInfo): boolean => this.passFilter(s))
      .sort((a: SessionInfo, b: SessionInfo): number => {
        if (a.pinned !== b.pinned) {
          return a.pinned ? -1 : 1;
        }
        return this.epochOf(b) - this.epochOf(a);
      });
  }

  private displayRows(): Array<DisplayItem> {
    const q = this.searchText.trim().toLowerCase();
    const out: Array<DisplayItem> = [];
    if (q.length > 0) {
      // 有搜索词：结果平铺（覆盖文件夹内），不套文件夹
      for (const s of this.sorted()) {
        if (this.matchesSearch(s, q)) {
          out.push({ isFolder: false, session: s, key: this.rowKey(s) } as DisplayItem);
        }
      }
      return out;
    }
    for (const s of this.recentSessions()) {
      out.push({ isFolder: false, session: s, key: this.rowKey(s) } as DisplayItem);
    }
    // 自建文件夹：排在近期会话之后、更早的会话折叠文件夹之前
    for (const f of this.folders) {
      const members = this.userFolderSessions(f);
      let fsum = 0;
      for (const s of members) {
        fsum += this.unreadOf(s);
      }
      const open = this.userFolderOpen(f.id);
      out.push({
        isFolder: false, session: null, isUserFolder: true, userFolder: f,
        key: 'ufrow-' + f.id + '-' + f.name + '-' + members.length + '-' + open + '-' + fsum,
        folderCount: members.length, folderUnread: fsum
      } as DisplayItem);
      if (open) {
        for (let i = 0; i < members.length; i++) {
          const s = members[i];
          out.push({
            isFolder: false, session: s,
            key: 'ufchild-' + f.id + '-' + this.rowKey(s) + (i === members.length - 1 ? '-last' : '')
              + '-' + (this.dark ? 'D' : 'L') + this.fontScale + '-' + this.unreadOf(s)
              + (s.pinned ? '-p' : '') + (s.running ? '-r' : ''),
            isChild: true, childLast: i === members.length - 1
          } as DisplayItem);
        }
      }
    }
    const old = this.folderSessions();
    if (old.length > 0) {
      let sum = 0;
      for (const s of old) {
        sum += this.unreadOf(s);
      }
      // M32b：文件夹展开后，子会话作为独立 ListItem 紧随其后（样式连成卡片内部，但可各自左滑置顶/删除）
      out.push({
        isFolder: true, session: null, key: 'folder-' + old.length + '-' + this.folderOpen,
        folderCount: old.length, folderUnread: sum
      } as DisplayItem);
      if (this.folderOpen) {
        for (let i = 0; i < old.length; i++) {
          const s = old[i];
          out.push({
            isFolder: false, session: s,
            key: 'fchild-' + this.rowKey(s) + (i === old.length - 1 ? '-last' : '') + '-'
              + (this.dark ? 'D' : 'L') + this.fontScale + '-' + this.unreadOf(s)
              + (s.pinned ? '-p' : '') + (s.running ? '-r' : ''),
            isChild: true, childLast: i === old.length - 1
          } as DisplayItem);
        }
      }
    }
    // M19：已归档（本地记录；不参与搜索/筛选）
    if (this.filter === 'all' && this.archived.length > 0) {
      out.push({
        isFolder: false, session: null, key: 'archrow-' + this.archived.length + '-' + this.archivedOpen,
        isArchiveRow: true
      } as DisplayItem);
      if (this.archivedOpen) {
        // M40：与「更早的对话」文件夹同构——子行作为独立 ListItem 铺芯片底连成卡片容器，可左滑「恢复」
        for (let i = 0; i < this.archived.length; i++) {
          const a = this.archived[i];
          out.push({
            isFolder: false, session: null,
            key: 'architem-' + a.id + '-' + a.title + (i === this.archived.length - 1 ? '-last' : ''),
            archivedItem: a, isChild: true, childLast: i === this.archived.length - 1
          } as DisplayItem);
        }
      }
    }
    return out;
  }

  // ── M19：长按菜单 / 重命名 / 归档 / 多选 / 足迹 ──

  // M39：菜单光感状态（行命中区来自 onAreaChange 的全局坐标 [x, y, w, h]）
  private menuFlashTimer: number = -1;
  private menuRowRect: Array<Array<number>> = [];

  private openRowMenu(s: SessionInfo): void {
    this.menuHover = -1;
    this.menuFlash = -1;
    this.menuRowRect = [];
    if (this.menuFlashTimer > 0) {
      clearTimeout(this.menuFlashTimer);
      this.menuFlashTimer = -1;
    }
    this.menuSid = s.sessionId;
    this.menuTitle = s.title.length > 0 ? s.title : '(未命名对话)';
  }

  private findSession(sid: string): SessionInfo | null {
    for (const s of this.sessions) {
      if (s.sessionId === sid) {
        return s;
      }
    }
    return null;
  }

  private async gatewayReady(): Promise<Gateway | null> {
    if (this.ctx === null) {
      return null;
    }
    const server = await getServer(this.ctx);
    const cookie = await getCookie(this.ctx);
    const g = ensureGateway(server, cookie);
    await g.ensureConnected();
    return g;
  }

  private applyRename(sid: string, title: string): void {
    const next: Array<SessionInfo> = [];
    for (const s of this.sessions) {
      if (s.sessionId === sid) {
        next.push({ sessionId: s.sessionId, title: title, preview: s.preview,
          running: s.running, lastActiveAt: s.lastActiveAt, messageCount: s.messageCount,
          pinned: s.pinned } as SessionInfo);
      } else {
        next.push(s);
      }
    }
    this.sessions = next;
  }

  private async doRename(): Promise<void> {
    const sid = this.renameId;
    const title = this.renameText.trim();
    this.renameId = '';
    if (sid.length === 0 || title.length === 0) {
      return;
    }
    try {
      const g = await this.gatewayReady();
      if (g === null) {
        return;
      }
      await g.renameSession(sid, title);
      this.applyRename(sid, title);
      promptAction.showToast({ message: '已重命名', duration: 1800 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '重命名失败: ' + err.message, duration: 2500 });
    }
  }

  // ── 自建文件夹（本地）：新建 / 移动对话到文件夹 / 展开折叠 / 长按删除 ──

  private async loadFolders(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const raw = await getFolders(this.ctx);
      const parsed = JSON.parse(raw) as Array<UserFolder>;
      if (parsed !== null && parsed !== undefined) {
        this.folders = parsed;
      }
    } catch (e) {
      this.folders = [];
    }
  }

  private async saveFolders(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      await setFolders(this.ctx, JSON.stringify(this.folders));
    } catch (e) {
      // 忽略
    }
  }

  private inAnyFolder(sid: string): boolean {
    for (const f of this.folders) {
      if (f.sids !== undefined && f.sids.indexOf(sid) >= 0) {
        return true;
      }
    }
    return false;
  }

  private userFolderOpen(id: string): boolean {
    return this.folderOpenIds.indexOf(id) >= 0;
  }

  private toggleUserFolder(id: string): void {
    const next: Array<string> = [];
    let had = false;
    for (const x of this.folderOpenIds) {
      if (x === id) {
        had = true;
      } else {
        next.push(x);
      }
    }
    if (!had) {
      next.push(id);
    }
    this.folderOpenIds = next;
  }

  private userFolderSessions(f: UserFolder): Array<SessionInfo> {
    return this.sorted().filter((s: SessionInfo): boolean =>
      f.sids !== undefined && f.sids.indexOf(s.sessionId) >= 0);
  }

  private openMovePicker(sids: Array<string>): void {
    this.moveSids = sids.slice();
    this.newFolderName = '';
    this.moveFoldersOpen = true;
  }

  private async moveToFolder(fid: string): Promise<void> {
    const ids = this.moveSids.slice();
    const next: Array<UserFolder> = [];
    for (const f of this.folders) {
      let sids = f.sids !== undefined
        ? f.sids.filter((x: string): boolean => ids.indexOf(x) < 0) : [];
      if (f.id === fid) {
        sids = sids.concat(ids);
      }
      next.push({ id: f.id, name: f.name, sids: sids } as UserFolder);
    }
    this.folders = next;
    await this.saveFolders();
    this.moveFoldersOpen = false;
    this.moveSids = [];
    this.selectMode = false;
    this.selectedIds = [];
    promptAction.showToast({ message: '已移动到文件夹', duration: 1600 });
  }

  private async createFolderAndMove(): Promise<void> {
    const name = this.newFolderName.trim();
    if (name.length === 0) {
      promptAction.showToast({ message: '先输入文件夹名称', duration: 1500 });
      return;
    }
    const ids = this.moveSids.slice();
    const next: Array<UserFolder> = [];
    for (const f of this.folders) {
      const sids = f.sids !== undefined
        ? f.sids.filter((x: string): boolean => ids.indexOf(x) < 0) : [];
      next.push({ id: f.id, name: f.name, sids: sids } as UserFolder);
    }
    const fid = 'uf-' + Date.now().toString();
    next.push({ id: fid, name: name, sids: ids } as UserFolder);
    this.folders = next;
    this.folderOpenIds = this.folderOpenIds.concat([fid]);
    await this.saveFolders();
    this.moveFoldersOpen = false;
    this.moveSids = [];
    this.newFolderName = '';
    this.selectMode = false;
    this.selectedIds = [];
    promptAction.showToast({ message: '已新建文件夹「' + name + '」', duration: 1600 });
  }

  private deleteFolder(f: UserFolder): void {
    AlertDialog.show({
      title: '删除文件夹',
      message: '删除文件夹「' + f.name + '」？文件夹里的对话不会被删除，会回到列表。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#DC2626',
        action: () => {
          this.doDeleteFolder(f.id);
        }
      }
    });
  }

  private async doDeleteFolder(fid: string): Promise<void> {
    this.folders = this.folders.filter((f: UserFolder): boolean => f.id !== fid);
    this.folderOpenIds = this.folderOpenIds.filter((x: string): boolean => x !== fid);
    await this.saveFolders();
    promptAction.showToast({ message: '文件夹已删除', duration: 1500 });
  }

  private async loadArchived(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const raw = await getArchivedList(this.ctx);
      const parsed = JSON.parse(raw) as Array<ArchItem>;
      if (parsed !== null && parsed !== undefined) {
        this.archived = parsed;
      }
    } catch (e) {
      this.archived = [];
    }
  }

  private async saveArchived(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      await setArchivedList(this.ctx, JSON.stringify(this.archived));
    } catch (e) {
      // 忽略
    }
  }

  private async archiveSession(sid: string, title: string, preview: string = '',
    lastActiveAt: string = ''): Promise<void> {
    try {
      const g = await this.gatewayReady();
      if (g === null) {
        return;
      }
      await g.archiveSession(sid, true);
      this.archived = this.archived.filter((a: ArchItem): boolean => a.id !== sid);
      this.archived.push({ id: sid, title: title, preview: preview, lastActiveAt: lastActiveAt } as ArchItem);
      await this.saveArchived();
      this.sessions = this.sessions.filter((s: SessionInfo): boolean => s.sessionId !== sid);
      promptAction.showToast({ message: '已归档', duration: 1500 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '归档失败: ' + err.message, duration: 2500 });
    }
  }

  private async restoreArchived(a: ArchItem): Promise<void> {
    try {
      const g = await this.gatewayReady();
      if (g === null) {
        return;
      }
      await g.archiveSession(a.id, false);
      this.archived = this.archived.filter((x: ArchItem): boolean => x.id !== a.id);
      await this.saveArchived();
      await this.load();
      promptAction.showToast({ message: '已恢复', duration: 1500 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '恢复失败: ' + err.message, duration: 2500 });
    }
  }

  private toggleSelect(sid: string): void {
    if (this.selectedIds.indexOf(sid) >= 0) {
      this.selectedIds = this.selectedIds.filter((x: string): boolean => x !== sid);
    } else {
      const next = this.selectedIds.slice();
      next.push(sid);
      this.selectedIds = next;
    }
  }

  private async deleteSelected(): Promise<void> {
    const ids = this.selectedIds.slice();
    if (ids.length === 0) {
      return;
    }
    try {
      const g = await this.gatewayReady();
      if (g === null) {
        return;
      }
      let ok = 0;
      for (const sid of ids) {
        try {
          await g.deleteSession(sid);
          ok++;
        } catch (e) {
          // 单条失败继续
        }
      }
      const del: Record<string, boolean> = {} as Record<string, boolean>;
      for (const sid of ids) {
        del[sid] = true;
      }
      this.sessions = this.sessions.filter((s: SessionInfo): boolean => del[s.sessionId] !== true);
      promptAction.showToast({ message: '已删除 ' + ok + ' 个对话', duration: 2000 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '删除失败: ' + err.message, duration: 2500 });
    }
    this.selectMode = false;
    this.selectedIds = [];
  }

  /** 去过多少天（M226：本地累计口径——按日号去重，只增不减，不受归档/删除会话影响） */
  private daysCount(): number {
    return this.footDays;
  }

  private async loadFootprint(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const raw = await getFootprint(this.ctx);
      const parsed = JSON.parse(raw) as Record<string, string>;
      if (parsed !== null && parsed !== undefined) {
        this.footprint = parsed;
      }
    } catch (e) {
      this.footprint = {} as Record<string, string>;
    }
    this.footDays = this.footDaysOf();
  }

  private footDaysOf(): number {
    const days: Record<string, boolean> = {} as Record<string, boolean>;
    const keys = Object.keys(this.footprint);
    for (const k of keys) {
      days[this.footprint[k]] = true;
    }
    return Object.keys(days).length;
  }

  /** M226：把今天的访问、当前列表与已归档会话的日期并入本地足迹并落盘（旧足迹里的日子原样保留） */
  private async mergeFootprint(live: Array<SessionInfo>): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    const fp: Record<string, string> = {} as Record<string, string>;
    const todayK = this.dayKey(new Date());
    fp['v:' + todayK] = todayK;
    for (const s of live) {
      const ep = this.epochOf(s);
      if (ep > 0) {
        fp['s:' + s.sessionId] = this.dayKey(new Date(ep * 1000));
      }
    }
    for (const a of this.archived) {
      const lat = a.lastActiveAt !== undefined ? a.lastActiveAt : '';
      const t = Date.parse(lat);
      if (!isNaN(t)) {
        fp['s:' + a.id] = this.dayKey(new Date(t));
      }
    }
    const oldKeys = Object.keys(this.footprint);
    for (const k of oldKeys) {
      if (fp[k] === undefined) {
        fp[k] = this.footprint[k];
      }
    }
    let changed = oldKeys.length !== Object.keys(fp).length;
    if (!changed) {
      for (const k of Object.keys(fp)) {
        if (this.footprint[k] !== fp[k]) {
          changed = true;
          break;
        }
      }
    }
    this.footprint = fp;
    this.footDays = this.footDaysOf();
    if (changed) {
      try {
        await setFootprint(this.ctx, JSON.stringify(fp));
      } catch (e) {
        // 忽略
      }
    }
  }

  private dayKey(d: Date): string {
    const m = d.getMonth() + 1;
    const day = d.getDate();
    return d.getFullYear() + '-' + (m < 10 ? '0' + m : '' + m) + '-' + (day < 10 ? '0' + day : '' + day);
  }

  private openHeatmap(): void {
    this.heatOpen = true;
    this.heatLoading = true;
    // M226：足迹热力与主页「来过 N 天」同源同口径——都读本地累计足迹（含已归档/已删除会话的日子）
    const counts: Record<string, number> = {} as Record<string, number>;
    for (const k of Object.keys(this.footprint)) {
      const dk = this.footprint[k];
      const cur = counts[dk] !== undefined ? counts[dk] : 0;
      counts[dk] = cur + 1;
    }
    const todayK = this.dayKey(new Date());
    if (counts[todayK] === undefined) {
      counts[todayK] = 1;
    }
    this.heatCounts = counts;
    this.heatDays = Object.keys(counts).length;
    this.heatLoading = false;
  }

  private pollTimer: number = -1;
  // M115：上次列表全量静默重抓时间（运行中快轮询时限速，避免 1.5s 一拉）
  private lastListAt: number = 0;
  /** M206：刚从对话页返回的会话 id——回到主页先补齐它的已读水位再算未读，避免「已读退出又 +1」 */
  private lastOpenedSid: string = '';
  // M43：连接灯连续失败计数
  private failStreak: number = 0;
  /** M201：首次失败时间戳——连续失败还需持续 ≥6s 才判灰，切页/瞬时抖动不误报 */
  private failSince: number = 0;
  /** M201：轮询代际号——防止 onPageShow/aboutToAppear 双启动产生两条轮询链 */
  private pollGen: number = 0;
  /** M201：aboutToAppear 已完成首次装配（onPageShow 早于它时不要重复拉取/启动轮询） */
  private bootStarted: boolean = false;
  // M62：running 粘性缺报计数（连续 miss>=2 才退出运行中）
  private runMiss: Record<string, number> = {} as Record<string, number>;
  /** M199：refreshLive 连续失败计数——断网时清掉运行中呼吸灯（不再保留旧 running 卡住） */
  private liveFail: number = 0;
  // M73：未读重算节流（时间 + 各会话上次计算时的 messageCount）
  private unreadAt: number = 0;
  private forceUnread: boolean = true;
  private unreadMc: Record<string, number> = {} as Record<string, number>;
  // M58：呼吸动画是否在跑；M64：定时器驱动
  private breathAnimating: boolean = false;
  private breathTimer: number = -1;
  // M59：圆点显示/隐藏延迟计时器
  private runDotShowTimer: number = -1;
  private runDotHideTimer: number = -1;
  private polling: boolean = false;

  private async load(silent: boolean = false): Promise<void> {
    if (this.client === null) {
      return;
    }
    // 统一出口：网关未运行（连接页已检出）→ 自动刷新先做轻量恢复探测：
    // 探测成功（网关已回来）自动解除 gwDown 继续正常刷新；失败保持灰灯，不重探网
    if (silent && AppStorage.Get<boolean>('hermes.gwDown') === true) {
      try {
        await this.client.sessions(1);
        AppStorage.SetOrCreate('hermes.gwDown', false);
      } catch (e) {
        this.loading = false;
        this.noteGwDown();
        if (this.sessions.length === 0 && this.errorText.length === 0) {
          this.errorText = '网关未运行，请到连接页检查后重试';
        }
        return;
      }
    }
    this.loading = this.sessions.length === 0;
    if (!silent) {
      this.errorText = '';
    }
    try {
      // M66：列表与「来过 N 天」/足迹热力同源——统一取 100 条（REST 上限 100），
      // 之前列表 30 条、热力另拉 100 条且含归档会话，导致主页来过天数与足迹页天数不一致
      const all = await this.client.sessions(100);
      AppStorage.SetOrCreate('hermes.gwDown', false);
      // M42：旧归档记录缺摘要/时间 → 用服务端列表里的同 id 会话回填并落盘
      let backfilled = false;
      const liveById: Record<string, SessionInfo> = {} as Record<string, SessionInfo>;
      for (const s of all) {
        liveById[s.sessionId] = s;
      }
      const nextArch: Array<ArchItem> = [];
      for (const a of this.archived) {
        const live = liveById[a.id];
        const needPv = a.preview === undefined || a.preview.length === 0;
        const needTm = a.lastActiveAt === undefined || a.lastActiveAt.length === 0;
        if (live !== undefined && (needPv || needTm)) {
          nextArch.push({
            id: a.id,
            title: a.title.length > 0 ? a.title : live.title,
            preview: needPv ? live.preview : a.preview,
            lastActiveAt: needTm ? live.lastActiveAt : a.lastActiveAt
          } as ArchItem);
          backfilled = true;
        } else {
          nextArch.push(a);
        }
      }
      if (backfilled) {
        this.archived = nextArch;
        await this.saveArchived();
      }
      // M19：本地归档的会话不显示在主列表
      const hidden: Record<string, boolean> = {} as Record<string, boolean>;
      for (const a of this.archived) {
        hidden[a.id] = true;
      }
      // M62：REST 列表不带 running，重建列表时沿用上一轮的运行态（交给 refreshLive 粘性逻辑收尾）
      const prevRun: Record<string, boolean> = {} as Record<string, boolean>;
      for (const s0 of this.sessions) {
        prevRun[s0.sessionId] = s0.running;
      }
      await this.mergeFootprint(all);
      this.sessions = all.filter((s: SessionInfo): boolean => hidden[s.sessionId] !== true)
        .map((s: SessionInfo): SessionInfo => {
          return {
            sessionId: s.sessionId, title: s.title, preview: s.preview,
            running: prevRun[s.sessionId] === true || s.running,
            lastActiveAt: s.lastActiveAt, messageCount: s.messageCount, pinned: s.pinned
          } as SessionInfo;
        });
      // M63：未读改为「行 id 水位」口径——seen 存上次已读到的最大原始行 id；
      // 拉每会话最新一页，id > seen 的行里只数「可见 AI 回复」（不含自己发的、不含思考/工具行）
      // （旧版 seen 存的是 message_count 小整数，见下方一次性迁移）
      // M73：未读重算节流——每会话都要拉一页消息，不能每个 5s 轮询都全量拉；
      // 12s 内不重算（回到本页时 forceUnread 立即重算），且某会话 messageCount 未变则直接沿用上次结果
      const nowMs = Date.now();
      if (this.ctx !== null && (this.forceUnread || nowMs - this.unreadAt >= 12000)) {
        this.forceUnread = false;
        this.unreadAt = nowMs;
        const seen = await getSeenCounts(this.ctx);
        const nextU: Record<string, number> = {} as Record<string, number>;
        // M194：水位键换成 seen.watermarks 后（以及全新会话），先落一条「当前最大行 id」当基线，本次不算未读；
        // 单轮最多补 12 个，避免一次给所有历史会话各拉一页消息
        let seedLeft = 12;
        for (const s of this.sessions) {
          const was = seen[s.sessionId];
          // M18：从未在本 App 打开过的对话不报未读（否则历史会话全带 +N）
          if (was === undefined) {
            if (this.client !== null && seedLeft > 0) {
              seedLeft--;
              try {
                const pg0 = await this.client.messagesPage(s.sessionId, 20, '');
                let mx = 0;
                for (const rr0 of pg0.rows) {
                  if (rr0.id !== undefined && rr0.id > mx) {
                    mx = rr0.id;
                  }
                }
                if (mx > 0) {
                  await setSeenCount(this.ctx, s.sessionId, mx);
                  this.unreadMc[s.sessionId] = s.messageCount;
                }
              } catch (e) {
                // 补基线失败：下一轮再补
              }
            }
            continue;
          }
          if (this.client === null) {
            continue;
          }
          // messageCount 与上次算过的一样 → 没有新行，沿用上次未读数（不再拉消息）
          if (this.unreadMc[s.sessionId] !== undefined && this.unreadMc[s.sessionId] === s.messageCount) {
            const prev = this.unread[s.sessionId];
            if (prev !== undefined && prev > 0) {
              nextU[s.sessionId] = prev;
            }
            continue;
          }
          try {
            const pg = await this.client.messagesPage(s.sessionId, 80, '');
            const rows = pg.rows;
            let maxId = 0;
            for (const rr of rows) {
              if (rr.id !== undefined && rr.id > maxId) {
                maxId = rr.id;
              }
            }
            this.unreadMc[s.sessionId] = s.messageCount;
            // M194：去掉「was < 1e6 当旧版 message_count 迁移」的分支——行 id 在小库里也就几万（<1e6），
            // 每次都被当成旧值静默改写水位、永远不算未读。水位键已换 seen.watermarks，一律按行 id 比。
            if (maxId <= was) {
              continue;
            }
            let c = 0;
            for (const rr of rows) {
              if (rr.id === undefined || rr.id <= was) {
                continue;
              }
              if (this.isVisibleAssistantRow(rr.role, rr.rowKind, rr.text)) {
                c++;
              }
            }
            if (c > 0) {
              nextU[s.sessionId] = c;
            }
          } catch (e) {
            // 拉取失败：本次不报未读，下次刷新再算
          }
        }
        this.unread = nextU;
        this.syncBadge();
      }
      setCachedSessions(this.sessions);
      this.noteLink(true);
      this.syncBreath();
    } catch (e) {
      const err = e as Error;
      this.noteLink(false);
      if (!silent) {
        this.errorText = err.message.length > 0 ? err.message : '加载失败';
      }
    } finally {
      this.loading = false;
    }
  }

  /** M63：未读计数用的「可见 AI 回复」判定——排除思考/工具/工具结果行与纯 JSON 工具输出 */
  private isVisibleAssistantRow(role: string, rowKind: string, text: string): boolean {
    if (role !== 'assistant') {
      return false;
    }
    const t = text.trim();
    if (t.length === 0) {
      return false;
    }
    if (rowKind === 'tool' || rowKind === 'tool_result' || rowKind === 'reasoning' || rowKind === 'thinking') {
      return false;
    }
    const wrapped = (t.startsWith('{') && t.endsWith('}')) || (t.startsWith('[') && t.endsWith(']'));
    if (wrapped && (t.indexOf('"tool_call_id"') >= 0 || t.indexOf('"tool_use_id"') >= 0
      || t.indexOf('"content"') >= 0 || t.indexOf('"result"') >= 0 || t.indexOf('"output"') >= 0)) {
      return false;
    }
    return true;
  }

  /** M58：按是否存在运行中会话启停呼吸动画；M59：圆点显隐加延迟，避免思考/工具轮次间 run 抖动导致行闪烁 */
  /** M226b：桌面图标未读角标——所有会话未读数之和（0 清除角标） */
  private syncBadge(): void {
    let total = 0;
    let convs = 0;
    for (const k of Object.keys(this.unread)) {
      const v = this.unread[k];
      if (v !== undefined && v > 0) {
        total += v;
        convs++;
      }
    }
    setUnreadBadge(total);
    setCardUnread(convs);
  }

  private syncBreath(): void {
    let any = false;
    for (const s of this.sessions) {
      if (s.running) {
        any = true;
        break;
      }
    }
    if (any) {
      if (this.runDotHideTimer >= 0) {
        clearTimeout(this.runDotHideTimer);
        this.runDotHideTimer = -1;
      }
      if (this.showRunDot) {
        this.startBreath();
        return;
      }
      if (!this.showRunDot && this.runDotShowTimer < 0) {
        this.runDotShowTimer = setTimeout(() => {
          this.runDotShowTimer = -1;
          this.showRunDot = true;
          this.startBreath();
        }, 600);
      }
    } else {
      if (this.runDotShowTimer >= 0) {
        clearTimeout(this.runDotShowTimer);
        this.runDotShowTimer = -1;
      }
      if (this.showRunDot && this.runDotHideTimer < 0) {
        this.runDotHideTimer = setTimeout(() => {
          this.runDotHideTimer = -1;
          this.showRunDot = false;
          this.stopBreath();
        }, 1500);
      }
    }
  }

  /** M64：改用定时器驱动正弦呼吸（M95：周期改 2000ms，50ms 一帧）——不再依赖 animateTo 的无限循环，
      避免列表每 5s 重建/状态刷新把隐式动画打断导致呼吸莫名停止 */
  private startBreath(): void {
    if (this.breathTimer >= 0) {
      return;
    }
    this.breathAnimating = true;
    const t0 = Date.now();
    const period = 2000;
    this.breathTimer = setInterval(() => {
      const ph = ((Date.now() - t0) % period) / period;
      this.runBreath = 0.35 + 0.65 * (0.5 + 0.5 * Math.cos(2 * Math.PI * ph));
    }, 50);
  }

  private stopBreath(): void {
    if (this.breathTimer >= 0) {
      clearInterval(this.breathTimer);
      this.breathTimer = -1;
    }
    this.breathAnimating = false;
    this.runBreath = 1;
  }

  /** M43：连接状态灯——绿=正常；黄=正在连接/刚恢复/断断续续（单次失败或恢复后一个周期）；灰=连续两次失败 */
  private noteLink(ok: boolean): void {
    if (ok) {
      const recovering = this.link === 'off' || this.failStreak > 0;
      this.failStreak = 0;
      this.failSince = 0;
      const nl = recovering ? 'warn' : 'ok';
      this.link = nl;
      AppStorage.SetOrCreate('hermes.linkState', nl);
      noteCardLink();
    } else {
      if (this.failStreak === 0) {
        this.failSince = Date.now();
      }
      this.failStreak++;
      // M201：连续 2 次失败且已持续 ≥6s 才判「已断开」灰灯；切页/瞬时抖动只显示中间态
      const sustained = this.failSince > 0 && Date.now() - this.failSince >= 6000;
      const nl = (this.failStreak >= 2 && sustained) ? 'off' : 'warn';
      this.link = nl;
      AppStorage.SetOrCreate('hermes.linkState', nl);
      noteCardLink();
    }
  }

  /** 网关未运行（连接页检出 gwDown）→ 指示灯直接落「已断开」灰灯，不再停在中间态棕色 */
  private noteGwDown(): void {
    if (AppStorage.Get<boolean>('hermes.gwDown') === true && this.link !== 'off') {
      this.link = 'off';
      AppStorage.SetOrCreate('hermes.linkState', 'off');
      noteCardLink();
    }
  }

  private linkColor(): string {
    if (this.link === 'ok') {
      return this.dark ? '#34C759' : '#15803D';
    }
    if (this.link === 'warn' || this.link === 'connecting') {
      return this.dark ? '#FF9F0A' : '#B45309';
    }
    // M160：灰灯颜色深浅两套原来写反了（深色底给深灰看不见）
    return this.dark ? '#99EBEEF5' : '#55606E';
  }

  private linkGlow(): string {
    if (this.link === 'ok') {
      return '#6634C759';
    }
    if (this.link === 'warn' || this.link === 'connecting') {
      return '#66FF9F0A';
    }
    return '#00000000';
  }

  private async newSession(): Promise<void> {
    if (this.loggedOut) {
      promptAction.showToast({ message: '需要登录后使用', duration: 1800 });
      return;
    }
    const server = await getServer(this.ctx!);
    const cookie = await getCookie(this.ctx!);
    const g = ensureGateway(server, cookie);
    try {
      await g.ensureConnected();
      const p: Record<string, Object> = {};
      p['source'] = 'gui';
      // §8.5：新会话带会话级覆盖（模型=上次胶囊选择；空=不传，跟默认档）
      const lp = getLastPick();
      if (lp['model'].length > 0 && lp['provider'].length > 0) {
        p['model'] = lp['model'];
        p['provider'] = lp['provider'];
      }
      // 思考深度：设置页「新会话默认思考深度」优先；未设置时沿用上次会话内胶囊选择
      // canonical 合同字段是 reasoning（不含 none；「关闭」=省略跟默认档）
      let eff = '';
      try {
        eff = await getDefaultEffort(this.ctx!);
      } catch (e) {
        eff = '';
      }
      if (eff.length === 0) {
        eff = lp['effort'];
      }
      if (eff.length > 0 && eff !== 'none') {
        p['reasoning'] = eff;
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
      // 用 pushUrl：返回时应回到会话列表，不能用 replaceUrl 把列表页挤掉（否则返回=退 APP）
      await router.pushUrl({ url: 'pages/ChatPage',
        params: { sessionId: sid, title: t } as ChatParams });
    } catch (e) {
      // C5：新建失败不再写 errorText（会整个列表被错误视图替换），改用 toast 提示
      const err = e as Error;
      promptAction.showToast({ message: '新建会话失败: ' + err.message, duration: 3000 });
    }
  }

  private async logout(): Promise<void> {
    resetGateway();
    await clearSession(this.ctx!);
    await replaceWithFade('pages/ConnectPage');
  }
}
interface ChatParams {
  sessionId: string;
  title: string;
}

/** 筛选胶囊（全部 / 运行中 / 未读） */
interface FsRow {
  key: string;
  name: string;
  path: string;
  isDir: boolean;
  depth: number;
  expanded: boolean;
}

interface FilterChip {
  key: string;
  label: string;
}

/** 展示行：普通会话行 或 底部折叠文件夹行 */
interface DisplayItem {
  isFolder: boolean;
  session: SessionInfo | null;
  key: string;
  folderCount: number;
  folderUnread: number;
  isChild?: boolean;
  childLast?: boolean;
  isArchiveRow?: boolean;
  archivedItem?: ArchItem;
  isUserFolder?: boolean;
  userFolder?: UserFolder;
}

/** 自建对话文件夹（本地保存） */
interface UserFolder {
  id: string;
  name: string;
  sids: Array<string>;
}

/** M19：本地归档条目 */
interface ArchItem {
  id: string;
  title: string;
  // M42：归档记录带上一行摘要与最近时间（与主列表/文件夹子会话卡片同构显示）
  preview?: string;
  lastActiveAt?: string;
}

/** 相对时间：刚刚 / N分钟前 / 今天 HH:mm / 昨天 / MM-DD */
function fmtTime(iso: string): string {
  if (iso.length === 0) {
    return '';
  }
  let d: Date;
  if (/^[0-9]+(\.[0-9]+)?$/.test(iso)) {
    // epoch 秒（服务端 last_active）
    d = new Date(parseFloat(iso) * 1000);
  } else {
    d = new Date(iso);
  }
  if (isNaN(d.getTime())) {
    return iso;
  }
  const now = new Date();
  const pad = (n: number): string => n < 10 ? '0' + n : '' + n;
  const hm = pad(d.getHours()) + ':' + pad(d.getMinutes());
  const diffMs = now.getTime() - d.getTime();
  const diffMin = Math.floor(diffMs / 60000);
  if (diffMin < 1) {
    return '刚刚';
  }
  if (diffMin < 60) {
    return diffMin + '分钟前';
  }
  const sameDay = d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth()
    && d.getDate() === now.getDate();
  if (sameDay) {
    return '今天 ' + hm;
  }
  const yesterday = new Date(now.getTime() - 86400000);
  const isYesterday = d.getFullYear() === yesterday.getFullYear() && d.getMonth() === yesterday.getMonth()
    && d.getDate() === yesterday.getDate();
  if (isYesterday) {
    return '昨天 ' + hm;
  }
  return pad(d.getMonth() + 1) + '-' + pad(d.getDate());
}
