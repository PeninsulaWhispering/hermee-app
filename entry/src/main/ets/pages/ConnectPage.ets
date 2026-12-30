import router from '@ohos.router';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp, replaceWithFade } from '../common/PageNav';
import { autoFillManager } from '@kit.AbilityKit';
import { BottomTabs } from '../components/BottomTabs';
import window from '@ohos.window';
import common from '@ohos.app.ability.common';
import { getServer, getCookie, getUsername, getPassword, setServer, setCookie, setUsername, setPassword,
  getSavedConnections, setSavedConnections } from '../common/Prefs';
import { AuthManager } from '../net/AuthManager';
import { hostOf, isPrivateHost, transportVerdict, isInsecurePrivate } from '../net/Transport';
import { ApiClient, normalizeServer } from '../net/HttpClient';
import { LoginResult } from '../model/Types';
import { AppTheme } from '../common/AppTheme';
import {
  DARK_PAGE, LIGHT_PAGE, DARK_CARD, LIGHT_CARD, DARK_CARD_BORDER, LIGHT_CARD_BORDER,
  DARK_TEXT, LIGHT_TEXT, DARK_TEXT_SUB, LIGHT_TEXT_SUB, DARK_CHIP_BG, LIGHT_CHIP_BG,
  DARK_INPUT_BG, LIGHT_INPUT_BG, DerivedTokens, deriveTokens
} from '../common/theme';
import { resetGateway } from '../store/AppSession';
import promptAction from '@ohos.promptAction';
import { vibrator } from '@kit.SensorServiceKit';
import { curves } from '@kit.ArkUI';
import { connection } from '@kit.NetworkKit';
import { NET_NOT_GATEWAY_MSG, NET_GW_DOWN_MSG } from '../common/NetErr';

/** 局域网自动发现的候选网关设备 */
interface LanDev {
  host: string;
  port: number;
  version: string;
  running: boolean;
}

/** M68：收藏的服务器连接信息 */
interface SavedConn {
  server: string;
  username: string;
  password: string;
  /** M194：别名（空串 = 未起名，界面回落到 账号 @ 地址） */
  name: string;
}

/** M224 彩蛋：需要避让的控件矩形（全局坐标 vp） */
interface CraneRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

@Entry
@Component
struct ConnectPage {
  // M72：地址拆成「地址（主机）」+「端口」两格
  @State hostText: string = '';
  /** M213：地址栏 scheme 选择（默认 http；输入 https:// 完整地址时自动同步） */
  @State scheme: string = 'http';
  @State portText: string = '';
  @State username: string = '';
  @State password: string = '';
  @State statusText: string = '';
  @State statusErr: boolean = false;   // C12：仅失败信息标红，进度/中性用次级文字色
  @State busy: boolean = false;
  @State checked: boolean = false;
  /** M170：用户已确认过明文私网连接的服务器地址（同一个地址不再重复弹提示） */
  @State insecureOkFor: string = '';
  /** M173：系统自动填充开关（仅登录成功那次跳转保持开启，其余离开本页的跳转前必须关掉，否则系统每次页面切换都弹「保存密码」） */
  @State autoFillEnabled: boolean = true;
  // M7批C 第 5 项：登录前服务器状态（version + 网关在线点）
  @State statusVersion: string = AppStorage.Get<string>('hermes.connVersion') ?? '';
  // M97：上次探测结果放 AppStorage，切回连接页首帧直接沿用（原来 statusProbed 初始 false → 整行「网关在线」先隐藏再出现，看起来在闪）
  @State gatewayRunning: boolean = AppStorage.Get<boolean>('hermes.connRunning') ?? false;
  // M94：首帧就用 AppTheme 已解析的深浅色（原来固定 false，深色模式下切页首帧是浅色 → 闪烁）
  @State dark: boolean = AppTheme.isDark();
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;
  /** M211：连接（会话）状态——复用全局单一事实源 hermes.linkState（M201/M205），不新起探测/轮询 */
  @StorageProp('hermes.linkState') linkState: string = 'connecting';
  /** M175：软键盘高度（vp）——输入时隐藏底部悬浮三键，避免三键被顶到输入法上方 */
  @StorageProp('kbHeight') kbHeight: number = 0;

  onThemeTick(): void {
    this.dark = AppTheme.isDark();
  }

  // 主题色统一走这里（全部读 this.dark，@State 响应式）：
  // 原先后台/系统切换深浅色时，部分节点读静态 AppTheme.*，部分读 this.dark，会造成深色输入框配浅色卡片这类混色
  private cPageBg(): string { return this.dark ? DARK_PAGE : LIGHT_PAGE; }
  private cCardBg(): string { return this.dark ? DARK_CARD : LIGHT_CARD; }
  private cCardBorder(): string { return this.dark ? DARK_CARD_BORDER : LIGHT_CARD_BORDER; }
  private cTextMain(): string { return this.dark ? DARK_TEXT : LIGHT_TEXT; }
  private cTextSub(): string { return this.dark ? DARK_TEXT_SUB : LIGHT_TEXT_SUB; }
  private cChipBg(): string { return this.dark ? DARK_CHIP_BG : LIGHT_CHIP_BG; }
  private cInputBg(): string { return this.dark ? DARK_INPUT_BG : LIGHT_INPUT_BG; }
  private tkCacheKey: string = '';
  private tkCacheVal: DerivedTokens = deriveTokens(AppTheme.accentRaw(), false);
  private cTk(): DerivedTokens {
    const k: string = (this.dark ? 'd' : 'l') + AppTheme.accentRaw();
    if (this.tkCacheKey !== k) {
      this.tkCacheKey = k;
      this.tkCacheVal = deriveTokens(AppTheme.accentRaw(), this.dark);
    }
    return this.tkCacheVal;
  }
  private cAccent(): string { return this.cTk().accent; }
  private cOnAccent(): string { return this.cTk().onAccent; }
  @State statusProbed: boolean = AppStorage.Get<boolean>('hermes.connProbed') ?? false;
  // M74：密码明文/密文切换（替代内置显示密码图标）
  @State pwdVisible: boolean = false;

  // M68：收藏的连接信息列表
  @State saved: Array<SavedConn> = [];
  // M194：收藏别名重命名弹窗（renameIdx = 正在改第几条，-1 关闭）
  @State renameIdx: number = -1;
  @State renameText: string = '';
  // 局域网自动发现
  @State scanning: boolean = false;
  @State scanMsg: string = '';
  @State lanDevices: Array<LanDev> = [];
  /** 局域网扫描底部面板是否展开 */
  @State scanSheet: boolean = false;
  private ctx: common.Context | null = null;

  // ===== M224 彩蛋：品牌折纸鹤单击飞行/悬停，第 3 次单击复位 =====
  /** 页面根容器（Stack）全局坐标与尺寸（vp），用于换算叠加层位置 */
  private craneRootX: number = 0;
  private craneRootY: number = 0;
  private cranePageW: number = 360;
  private cranePageH: number = 780;
  /** 品牌行原位（全局 vp，随页面滚动由占位块 onAreaChange 刷新） */
  private craneHomeGX: number = -1;
  private craneHomeGY: number = -1;
  /** 避让区（输入框/按钮），全局 vp */
  private craneZones: Map<string, CraneRect> = new Map<string, CraneRect>();
  private craneTimer: number = -1;
  /** 0=原位；1=已飞第一个随机点；2=已飞第二个随机点；再点一次复位 */
  private craneStage: number = 0;
  /** 长按/拖动过 → 下一次单击直接复位 */
  @State craneReady: boolean = false;
  @State craneMoved: boolean = false;
  @State craneX: number = 0;
  @State craneY: number = 0;
  @State craneRot: number = 0;
  @State craneScale: number = 1;
  @State craneFlying: boolean = false;

  async aboutToAppear(): Promise<void> {
    this.ctx = getContext(this) as common.Context;
    await AppTheme.load(this.ctx);   // B1：解析深浅色语义 token
    this.dark = AppTheme.isDark();
    const savedServer = await getServer(this.ctx);
    if (savedServer.length > 0) {
      this.fillAddr(savedServer);
    }
    this.username = await getUsername(this.ctx);
    this.password = await getPassword(this.ctx);
    this.probeStatus(this.buildServer());
    await this.loadSaved();
    // 已有 cookie 则自动校验并直接进入（M31：从主界面左滑手动进来时 manual=true，停留展示登录界面）
    let manual = false;
    try {
      const p = router.getParams() as Record<string, Object>;
      if (p !== undefined && p !== null && p['manual'] === true) {
        manual = true;
      }
    } catch (e) {
      // 无参数
    }
    const savedCookie = await getCookie(this.ctx);
    if (!manual && savedServer.length > 0 && savedCookie.length > 0) {
      this.busy = true;
      this.setStatus('正在验证已保存的会话…', false);
      const client = new ApiClient(savedServer, savedCookie);
      try {
        await client.me();
        this.autoFillEnabled = false;
        // 等 enableAutoFill(false) 生效后再跳转
        await new Promise<void>((resolve) => {
          setTimeout(() => {
            resolve();
          }, 150);
        });
        await replaceWithFade('pages/SessionsPage');
        return;
      } catch (e) {
        this.setStatus('已保存会话失效，请重新登录', true);
      }
      this.busy = false;
    }
    this.checked = true;
  }

  /** C12：统一状态行入口（msg + 是否失败） */
  private setStatus(msg: string, isErr: boolean): void {
    this.statusText = msg;
    this.statusErr = isErr;
  }

  /** A1：状态栏高度（EntryAbility 写入；读不到 fallback 0，单位 vp） */
  private topInset(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  /**
   * M176：手动提交保存请求（账号 + 密码）。
   * 账号框/密码框都开自动填充（账号+密码成对，点任一框都可唤出保险箱填充）；
   * 登录成功后这里再显式把账号密码交给系统密码保险箱保存（不依赖页面跳转时机）。
   */
  private saveToPasswordVault(): void {
    if (this.username.length === 0 || this.password.length === 0) {
      return;
    }
    try {
      const req: autoFillManager.SaveRequest = {
        viewData: {
          bundleName: 'com.hermee.app',
          pageUrl: 'pages/ConnectPage',
          pageNodeInfos: [
            {
              id: 1, autoFillType: autoFillManager.AutoFillType.USER_NAME, value: this.username,
              placeholder: '用户名', rect: { left: 0, top: 0, width: 1, height: 1 }, isFocus: false
            },
            {
              id: 2, autoFillType: autoFillManager.AutoFillType.PASSWORD, value: this.password,
              placeholder: '密码', rect: { left: 0, top: 0, width: 1, height: 1 }, isFocus: false
            }
          ],
          pageRect: { left: 0, top: 0, width: 1, height: 1 }
        }
      };
      autoFillManager.requestAutoSave(this.getUIContext(), req);
    } catch (e) {
      // 忽略：设备未开启密码保险箱或 API 不可用时跳过
    }
  }

  /** M173：返回键离开本页前先关掉系统自动填充，避免触发系统「保存密码」提示 */
  onBackPress(): boolean {
    this.autoFillEnabled = false;
    return false;
  }

  /** M224 彩蛋：切到别的页面再回来，纸鹤必须已经复位 */
  onPageShow(): void {
    this.craneHardReset();
  }

  aboutToDisappear(): void {
    this.craneStopFlight();
  }

  // ===== M224 彩蛋：纸鹤飞行/悬停/拖动 =====
  private craneNum(v: Length | undefined): number {
    if (v === undefined) {
      return 0;
    }
    if (typeof v === 'number') {
      return v as number;
    }
    const f = parseFloat(String(v));
    return isNaN(f) ? 0 : f;
  }

  /** 记录需要避让的控件矩形（输入框、按钮）：用全局坐标，命中检测时再减根容器偏移 */
  private noteCraneRect(key: string, a: Area): void {
    try {
      const r: CraneRect = {
        x: this.craneNum(a.globalPosition.x),
        y: this.craneNum(a.globalPosition.y),
        w: this.craneNum(a.width),
        h: this.craneNum(a.height)
      };
      this.craneZones.set(key, r);
    } catch (e) {
    }
  }

  /** 品牌行 40×40 占位块的区域变化：原位坐标（滚动态跟随） */
  private craneNoteHome(a: Area): void {
    try {
      this.craneHomeGX = this.craneNum(a.globalPosition.x);
      this.craneHomeGY = this.craneNum(a.globalPosition.y);
      if (!this.craneMoved && !this.craneFlying) {
        this.craneX = this.craneHomeGX - this.craneRootX;
        this.craneY = this.craneHomeGY - this.craneRootY;
        if (!this.craneReady) {
          this.craneReady = true;
        }
      }
    } catch (e) {
    }
  }

  private craneStopFlight(): void {
    if (this.craneTimer >= 0) {
      clearInterval(this.craneTimer);
      this.craneTimer = -1;
    }
    this.craneFlying = false;
  }

  /** 目标点是否压到输入框/按钮（外扩 10vp 安全边） */
  private craneHitsZone(x: number, y: number): boolean {
    const size = 40;
    const pad = 10;
    const keys: Array<string> = ['host', 'port', 'user', 'pwd', 'scheme', 'btnConnect', 'btnSave', 'btnScan'];
    for (let i = 0; i < keys.length; i++) {
      const r = this.craneZones.get(keys[i]);
      if (r !== undefined) {
        const zx = r.x - this.craneRootX;
        const zy = r.y - this.craneRootY;
        if (x + size > zx - pad && x < zx + r.w + pad && y + size > zy - pad && y < zy + r.h + pad) {
          return true;
        }
      }
    }
    return false;
  }

  /** 随机挑一个页面内落点（避开输入框/按钮，避开底部悬浮三键） */
  private cranePickTarget(): number[] {
    const size = 40;
    const minX = 6;
    const maxX = Math.max(minX + 2, this.cranePageW - size - 6);
    // 顶部避开状态栏/挖孔，底部避开悬浮三键
    const minY = this.topInset() + 6;
    const maxY = Math.max(minY + 2, this.cranePageH - size - 110);
    let tx = minX + Math.random() * (maxX - minX);
    let ty = minY + Math.random() * (maxY - minY);
    for (let i = 0; i < 48; i++) {
      tx = minX + Math.random() * (maxX - minX);
      ty = minY + Math.random() * (maxY - minY);
      if (!this.craneHitsZone(tx, ty)) {
        const ddx = tx - this.craneX;
        const ddy = ty - this.craneY;
        // 离当前位置至少 90vp，飞行过程看得见
        if (ddx * ddx + ddy * ddy >= 8100) {
          break;
        }
      }
    }
    return [tx, ty];
  }

  /** 沿二次贝塞尔弧线飞向目标（中点向上抬升+侧向偏移），叠加摇晃与缩放，像纸飞机滑翔 */
  private craneFlyTo(tx: number, ty: number, dur: number, done: () => void): void {
    this.craneStopFlight();
    const sx = this.craneX;
    const sy = this.craneY;
    const dx = tx - sx;
    const dy = ty - sy;
    const dist = Math.sqrt(dx * dx + dy * dy);
    if (dist < 2) {
      this.craneX = tx;
      this.craneY = ty;
      this.craneRot = 0;
      this.craneScale = 1;
      done();
      return;
    }
    const nx = -dy / dist;
    const ny = dx / dist;
    const lift = Math.min(150, 46 + dist * 0.16);
    const side = (Math.random() < 0.5 ? -1 : 1) * Math.min(90, 18 + dist * 0.10);
    const cx = (sx + tx) / 2 + nx * side;
    const cy = (sy + ty) / 2 + ny * side - lift;
    const t0 = Date.now();
    this.craneFlying = true;
    this.craneTimer = setInterval(() => {
      const p = Math.min(1, (Date.now() - t0) / dur);
      const e = 1 - Math.pow(1 - p, 2.2);
      const q = 1 - e;
      this.craneX = q * q * sx + 2 * q * e * cx + e * e * tx;
      this.craneY = q * q * sy + 2 * q * e * cy + e * e * ty;
      // 摇晃：飞行中左右摆，落地前收敛
      this.craneRot = Math.sin(e * Math.PI * 6) * 16 * (1 - e * 0.55);
      this.craneScale = 1 + Math.sin(e * Math.PI) * 0.08;
      if (p >= 1) {
        this.craneStopFlight();
        this.craneX = tx;
        this.craneY = ty;
        this.craneRot = 0;
        this.craneScale = 1;
        done();
      }
    }, 16);
  }

  /** 飞回原位并清除所有彩蛋状态 */
  private craneFlyHome(): void {
    const hx = this.craneHomeGX - this.craneRootX;
    const hy = this.craneHomeGY - this.craneRootY;
    if (this.craneHomeGX < 0 || this.craneHomeGY < 0) {
      this.craneHardReset();
      return;
    }
    this.craneStage = 0;
    this.craneFlyTo(hx, hy, 820, () => {
      this.craneMoved = false;
      this.craneStage = 0;
      this.craneX = hx;
      this.craneY = hy;
    });
  }

  /** 立即复位（切页返回/异常兜底） */
  private craneHardReset(): void {
    this.craneStopFlight();
    this.craneMoved = false;
    this.craneStage = 0;
    this.craneRot = 0;
    this.craneScale = 1;
    if (this.craneHomeGX >= 0 && this.craneHomeGY >= 0) {
      this.craneX = this.craneHomeGX - this.craneRootX;
      this.craneY = this.craneHomeGY - this.craneRootY;
    }
  }

  /** 轻点识别：按下后 380ms 内抬起且位移 <12vp 才算单击（长按不触发飞行，也不做拖动） */
  private craneDownTime: number = 0;
  private craneDownX: number = 0;
  private craneDownY: number = 0;
  private craneDownOk: boolean = false;
  private craneOnTouchLight(e: TouchEvent): void {
    if (e.type === TouchType.Down) {
      const tp = e.touches[0];
      this.craneDownTime = Date.now();
      this.craneDownX = tp.windowX;
      this.craneDownY = tp.windowY;
      this.craneDownOk = true;
      return;
    }
    if (e.type === TouchType.Move) {
      if (this.craneDownOk && e.touches.length > 0) {
        const dx = e.touches[0].windowX - this.craneDownX;
        const dy = e.touches[0].windowY - this.craneDownY;
        if (dx * dx + dy * dy > 144) {
          this.craneDownOk = false;
        }
      }
      return;
    }
    // Up / Cancel：仅 380ms 内、无明显位移的抬起算单击
    const ok = e.type === TouchType.Up && this.craneDownOk && Date.now() - this.craneDownTime < 380;
    this.craneDownOk = false;
    if (ok) {
      this.craneOnTap();
    }
  }
  /** 单击：原位→随机点1→随机点2→复位（不做长按拖动：系统长按会弹 AI 快捷方式，冲突） */
  private craneOnTap(): void {
    if (this.craneFlying) {
      return;
    }
    if (!this.craneMoved) {
      const t = this.cranePickTarget();
      this.craneStage = 1;
      this.craneMoved = true;
      this.craneFlyTo(t[0], t[1], 1050, () => {
      });
      return;
    }
    if (this.craneStage === 1) {
      const t = this.cranePickTarget();
      this.craneStage = 2;
      this.craneFlyTo(t[0], t[1], 1050, () => {
      });
      return;
    }
    this.craneFlyHome();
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

  build() {
    Stack() {
    Column() {
    Scroll() {
      Column() {
        // 品牌
        Column({ space: 6 }) {
          // M68：去掉顶部对话气泡图标，品牌名统一为中文「鹤觅」；加回折纸鹤图标（应用图标前景）
          Row({ space: 10 }) {
            // M224：原地图标改为 40×40 占位块——真正的纸鹤画在页面最上层叠加层（可飞/可拖），原位坐标由这里测量
            Stack() {
            }
            .width(40)
            .height(40)
            .onAreaChange((o: Area, n: Area) => {
              this.craneNoteHome(n);
            })
            Text('鹤觅')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cTextMain())
          }
          .alignItems(VerticalAlign.Center)
          Text('连接你的 Hermes 网关')
            .fontSize(13)
            .fontColor(this.cTextSub())
        }
        .margin({ top: 36, bottom: 18 })

        // 服务器状态（version + 网关在线点）+ 连接状态
        if (this.statusProbed) {
          // M217：两行放进同一个 Start 对齐的 Column，指示点垂直对齐（原来两行各自居中，圆点 x 错位）
          Column() {
            Row({ space: 6 }) {
              Circle({ width: 8, height: 8 }).fill(this.gatewayRunning ? (this.dark ? '#22C55E' : '#15803D') : this.cTextSub())
              Text(this.gatewayRunning ? '网关在线' : '网关未运行')
                .fontSize(12)
                .fontColor(this.gatewayRunning ? (this.dark ? '#22C55E' : '#15803D') : this.cTextSub())
              if (this.statusVersion.length > 0) {
                Text('v' + this.statusVersion)
                  .fontSize(12)
                  .fontColor(this.cTextSub())
              }
            }
            .alignItems(VerticalAlign.Center)
            .margin({ bottom: 6 })
            // M211：在网关状态后面/下方追加「连接状态」（只读 hermes.linkState，不改原探测）
            Row({ space: 6 }) {
              Circle({ width: 8, height: 8 }).fill(this.linkStateColor())
              Text('连接状态')
                .fontSize(12)
                .fontColor(this.cTextSub())
              Text(this.linkStateLabel())
                .fontSize(12)
                .fontColor(this.linkStateColor())
            }
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: 16 })
        }

        // 表单卡片：服务器 + 账号密码 + 主按钮
        Column() {
          // 服务器标题行：右侧放「扫描局域网」入口（结果改在底部面板里列，不再塞进表单中间）
          Row() {
            Text('服务器')
              .fontSize(12)
              .fontColor(this.cTextSub())
            Blank()
            Button(this.scanning ? '扫描中…' : '扫描局域网')
              .fontSize(12)
              .height(28)
              .padding({ left: 12, right: 12 })
              .fontColor(this.cAccent())
              .backgroundColor(this.cChipBg())
              .borderRadius(14)
              .enabled(!this.scanning)
              .onClick(() => {
                this.scanSheet = true;
                this.scanLan();
              })
              .onAreaChange((o: Area, n: Area) => {
                this.noteCraneRect('btnScan', n);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: 6 })
          // M72：地址拆两格——地址（主机）+ 端口，各自带默认提示
          Row({ space: 8 }) {
            Text('地址')
              .fontSize(14)
              .fontColor(this.cTextSub())
              .width(40)
            // M213：http / https 分段切换（默认 http；也可直接在地址框输入完整带 scheme 地址）
            Row({ space: 2 }) {
              ForEach(['http', 'https'] as Array<string>, (sc: string) => {
                Text(sc)
                  .fontSize(11.5)
                  .fontWeight(this.scheme === sc ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.scheme === sc ? this.cOnAccent() : this.cTextSub())
                  .backgroundColor(this.scheme === sc ? this.cAccent() : Color.Transparent)
                  .padding({ left: 7, right: 7, top: 6, bottom: 6 })
                  .borderRadius(8)
                  .onClick(() => {
                    this.pickScheme(sc);
                  })
              }, (sc: string) => sc)
            }
            .padding(2)
            .borderRadius(10)
            .backgroundColor(this.cChipBg())
            .border({ width: 1, color: this.cCardBorder() })
            .alignItems(VerticalAlign.Center)
            .onAreaChange((o: Area, n: Area) => {
              this.noteCraneRect('scheme', n);
            })
            TextInput({ text: this.hostText, placeholder: '192.168.1.100' })
              .enableAutoFill(false)
              .layoutWeight(1)
              .height(44)
              .fontSize(15)
              .borderRadius(12)
              .fontColor(this.cTextMain())
              .placeholderColor(this.cTextSub())
              .caretColor(this.cAccent())
              .backgroundColor(this.cInputBg())
              .border({ width: 1, color: this.cCardBorder() })
              .onChange((v: string) => {
                this.hostText = v;
                const low = v.trim().toLowerCase();
                if (low.startsWith('https://')) {
                  this.scheme = 'https';
                } else if (low.startsWith('http://')) {
                  this.scheme = 'http';
                }
              })
              .onAreaChange((o: Area, n: Area) => {
                this.noteCraneRect('host', n);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: 10 })

          Row({ space: 8 }) {
            Text('端口')
              .fontSize(14)
              .fontColor(this.cTextSub())
              .width(40)
            TextInput({ text: this.portText, placeholder: '9120' })
              .type(InputType.Number)
              .enableAutoFill(false)
              .layoutWeight(1)
              .height(44)
              .fontSize(15)
              .borderRadius(12)
              .fontColor(this.cTextMain())
              .placeholderColor(this.cTextSub())
              .caretColor(this.cAccent())
              .backgroundColor(this.cInputBg())
              .border({ width: 1, color: this.cCardBorder() })
              .onChange((v: string) => {
                this.portText = v;
              })
              .onAreaChange((o: Area, n: Area) => {
                this.noteCraneRect('port', n);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: 10 })

          Row({ space: 8 }) {
            Text('账户')
              .fontSize(14)
              .fontColor(this.cTextSub())
              .width(40)
            TextInput({ text: this.username, placeholder: '用户名' })
              .contentType(ContentType.USER_NAME)
              .enableAutoFill(this.autoFillEnabled)
              .layoutWeight(1)
              .height(44)
              .fontSize(15)
              .borderRadius(12)
              .fontColor(this.cTextMain())
              .placeholderColor(this.cTextSub())
              .caretColor(this.cAccent())
              .backgroundColor(this.cInputBg())
              .border({ width: 1, color: this.cCardBorder() })
              .onChange((v: string) => {
                this.username = v;
              })
              .onAreaChange((o: Area, n: Area) => {
                this.noteCraneRect('user', n);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: 10 })

          Row({ space: 8 }) {
            Text('密码')
              .fontSize(14)
              .fontColor(this.cTextSub())
              .width(40)
            // M74/M75：回到输入框内图标形态——内置图标深色不反色，改为框内右侧自绘眼睛图标（随主题次级灰）
            Stack({ alignContent: Alignment.End }) {
              TextInput({ text: this.password, placeholder: '密码' })
                .type(this.pwdVisible ? InputType.Normal : InputType.Password)
                .contentType(ContentType.PASSWORD)
                .enableAutoFill(this.autoFillEnabled)
                .showPasswordIcon(false)
                .width('100%')
                .height(44)
                .fontSize(15)
                .borderRadius(12)
                .padding({ right: 38 })
                .fontColor(this.cTextMain())
                .placeholderColor(this.cTextSub())
                .caretColor(this.cAccent())
                .backgroundColor(this.cInputBg())
                .border({ width: 1, color: this.cCardBorder() })
                .onChange((v: string) => {
                  this.password = v;
                })
                .onAreaChange((o: Area, n: Area) => {
                  this.noteCraneRect('pwd', n);
                })
              SymbolGlyph(this.pwdVisible ? $r('sys.symbol.eye') : $r('sys.symbol.eye_slash'))
                .fontSize(18)
                .fontColor([this.cTextSub()])
                .padding({ right: 12, top: 12, bottom: 12, left: 8 })
                .onClick(() => {
                  this.pwdVisible = !this.pwdVisible;
                })
            }
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ bottom: 16 })

          // M68：连接按钮旁加收藏按钮；下方列出已收藏的连接，点一条直接登录并进入对话主页
          Row({ space: 10 }) {
            Button(this.busy ? '连接中…' : '连接')
              .layoutWeight(1)
              .height(46)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.cOnAccent())
              .backgroundColor(this.cAccent())
              .borderRadius(12)
              .enabled(!this.busy)
              .opacity(this.busy ? 0.6 : 1)
              .onClick(() => {
                this.doConnect();
              })
              .onAreaChange((o: Area, n: Area) => {
                this.noteCraneRect('btnConnect', n);
              })
            Button('收藏')
              .width(76)
              .height(46)
              .fontSize(14)
              .fontColor(this.cAccent())
              .backgroundColor(this.cChipBg())
              .borderRadius(12)
              .enabled(!this.busy)
              .onClick(() => {
                this.saveCurrent();
              })
              .onAreaChange((o: Area, n: Area) => {
                this.noteCraneRect('btnSave', n);
              })
          }
          .width('100%')

          if (this.statusText.length > 0) {
            Text(this.statusText)
              .fontSize(13)
              .fontColor(this.statusErr ? (this.dark ? '#F87171' : '#B42318') : this.cTextSub())
              .margin({ top: 12 })
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
        .padding(16)
        .borderRadius(18)
        .backgroundColor(this.cCardBg())
        .border({ width: 1, color: this.cCardBorder() })
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        // M70：已收藏独立成块——左侧黄色五角星；行内不再放删除号，左滑才显示「删除」
        if (this.saved.length > 0) {
          Column() {
            // M71：标题格式与「服务器」块一致（12 号次级色），五角星移到每条收藏左侧
            Text('已收藏')
              .fontSize(12)
              .fontColor(this.cTextSub())
              .alignSelf(ItemAlign.Start)
              .margin({ bottom: 6 })

            List({ space: 8 }) {
              ForEach(this.saved, (c: SavedConn, idx: number) => {
                ListItem() {
                  Row({ space: 8 }) {
                    // 五角星统一用深色主题的金色 #F5B800（浅色主题不再压暗成 #A16207）
                    Text('★')
                      .fontSize(16)
                      .fontColor('#F5B800')
                    Column({ space: 2 }) {
                      Text(c.name.length > 0 ? c.name : (c.username + ' @ ' + c.server))
                        .fontSize(14)
                        .fontColor(this.cTextMain())
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(c.name.length > 0 ? (c.username + ' @ ' + c.server) : '点击直接连接')
                        .fontSize(11)
                        .fontColor(this.cTextSub())
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                  }
                  .width('100%')
                  .height(60)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(12)
                  .backgroundColor(this.cInputBg())
                  .border({ width: 1, color: this.cCardBorder() })
                  .enabled(!this.busy)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .gesture(
                    LongPressGesture({ repeat: false, duration: 450 })
                      .onAction(() => {
                        // M207：长按收藏条目只给触感反馈，不做任何实质性动作
                        this.savedLongPressAt = Date.now();
                        this.hapticTap();
                      })
                  )
                  .onClick(() => {
                    // M207：长按松手后不触发点击连接（避免误触连接）
                    if (Date.now() - this.savedLongPressAt < 900) {
                      this.savedLongPressAt = 0;
                      return;
                    }
                    this.hapticTap();
                    this.connectSaved(c);
                  })
                }
                .swipeAction({
                  end: {
                    builder: (): void => {
                      this.savedSwipeBtns(idx);
                    }
                  } as SwipeActionItem
                } as SwipeActionOptions)
              }, (c: SavedConn, idx: number) => c.server + '|' + c.username + '|' + idx + '|' + c.name)
            }
            .width('100%')
            .height(this.saved.length * 60 + (this.saved.length > 0 ? this.saved.length - 1 : 0) * 8)
          }
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCardBg())
          .border({ width: 1, color: this.cCardBorder() })
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .margin({ top: 12 })
        }
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 100 })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.cPageBg())
    .padding({ top: this.topInset() })
    // M35：底部悬浮三键（覆盖在内容之上）；M175：输入法弹出时隐藏（否则会被顶到输入法上方）
    if (this.kbHeight <= 0) {
      Column() {
        BottomTabs({
          active: 'connect',
          dark: this.dark,
          onBeforeSwitch: () => {
            // 非登录成功的页签跳转：关掉系统自动填充，避免弹「保存账号密码」
            this.autoFillEnabled = false;
          }
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.Transparent)
    }

    // M224 彩蛋：折纸鹤叠加层——单击随机飞行悬停，第 3 次单击复位
    if (this.craneReady) {
      Image($r('app.media.hermeshi_fg'))
        .width(40)
        .height(40)
        .objectFit(ImageFit.Contain)
        // Image 组件 API10+ 默认 draggable=true：长按后系统会把图片拖出一个副本（原图还在 → 两只纸鹤残影）；关掉
        .draggable(false)
        .position({ x: this.craneX, y: this.craneY })
        .rotate({ angle: this.craneRot })
        .scale({ x: this.craneScale, y: this.craneScale })
        .zIndex(60)
        .accessibilityText('鹤觅图标')
        .onTouch((e: TouchEvent) => {
          this.craneOnTouchLight(e);
        })
    }

    // 局域网扫描底部面板：状态 + 候选设备列表（点一行即回填地址并收起面板）
    if (this.scanSheet) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.dark ? '#88000000' : '#55000000')
          .onClick(() => {
            this.scanSheet = false;
          })
        Column({ space: 10 }) {
          Row() {
            Text('发现局域网网关')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cTextMain())
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          Row({ space: 8 }) {
            if (this.scanning) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color(this.cAccent())
            }
            Text(this.scanMsg.length > 0 ? this.scanMsg : '扫描同一 Wi-Fi 下的鹤觅网关，点一条填入服务器地址')
              .fontSize(12)
              .fontColor(this.cTextSub())
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          if (this.lanDevices.length > 0) {
            Scroll() {
              Column({ space: 8 }) {
                ForEach(this.lanDevices, (d: LanDev) => {
                  Row({ space: 8 }) {
                    Circle({ width: 8, height: 8 })
                      .fill(d.running ? (this.dark ? '#22C55E' : '#15803D') : '#9CA3AF')
                    Column({ space: 2 }) {
                      Text(d.host + ':' + d.port.toString())
                        .fontSize(14)
                        .fontColor(this.cTextMain())
                      Text((d.running ? '网关在线' : '网关未运行') + (d.version.length > 0 ? ' · v' + d.version : ''))
                        .fontSize(11)
                        .fontColor(this.cTextSub())
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(14)
                      .fontColor([this.cTextSub()])
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                  .borderRadius(12)
                  .backgroundColor(this.cInputBg())
                  .border({ width: 1, color: this.cCardBorder() })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                  .onClick(() => {
                    this.pickLanDev(d);
                    this.scanSheet = false;
                  })
                }, (d: LanDev) => d.host + ':' + d.port.toString())
              }
              .width('100%')
            }
            .width('100%')
            .constraintSize({ maxHeight: 360 })
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .transition(TransitionEffect.OPACITY.animation({ duration: 240, curve: curves.springMotion(0.3, 0.9) }))
          }
          Row({ space: 10 }) {
            Button(this.scanning ? '扫描中…' : (this.lanDevices.length > 0 ? '重新扫描' : '开始扫描'))
              .fontSize(15)
              .fontColor(this.cAccent())
              .backgroundColor(this.cChipBg())
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .enabled(!this.scanning)
              .onClick(() => {
                this.scanLan();
              })
            Button('关闭')
              .fontSize(15)
              .fontColor(this.cTextMain())
              .backgroundColor(this.dark ? '#2A3142' : '#EEF0F3')
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .onClick(() => {
                this.scanSheet = false;
              })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 16, bottom: 24 })
        .borderRadius({ topLeft: 20, topRight: 20 })
        .backgroundColor(this.cPageBg())
        .border({ width: { top: 1 }, color: this.cCardBorder() })
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }

    // M194：收藏别名重命名弹窗
    if (this.renameIdx >= 0) {
      Column() {
        Column({ space: 10 }) {
          Text('重命名地址')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cTextMain())
          Text('起个好认的别名，例如「家里 NAS」')
            .fontSize(12)
            .fontColor(this.cTextSub())
          TextInput({ text: this.renameText, placeholder: '别名（留空则恢复显示账号 @ 地址）' })
            .enableAutoFill(false)
            .fontSize(15)
            .fontColor(this.cTextMain())
            .placeholderColor(this.cTextSub())
            .caretColor(this.cAccent())
            .backgroundColor(this.cInputBg())
            .borderRadius(12)
            .border({ width: 1, color: this.cCardBorder() })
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
                this.renameIdx = -1;
              })
            Button('保存')
              .fontSize(15)
              .fontColor(this.cOnAccent())
              .backgroundColor(this.cAccent())
              .layoutWeight(1)
              .height(42)
              .borderRadius(21)
              .onClick(() => {
                this.applyRename();
              })
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .padding(20)
        .width('84%')
        .constraintSize({ maxWidth: 420 })
        .borderRadius(18)
        .backgroundColor(this.cCardBg())
        .border({ width: 1, color: this.cCardBorder() })
        .shadow({ radius: 16, color: this.dark ? '#00000066' : '#00000026', offsetY: 4 })
        .onClick(() => {
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.dark ? '#88000000' : '#66000000')
      .onClick(() => {
        this.renameIdx = -1;
      })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
    }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((o: Area, n: Area) => {
      // M224：根容器全局坐标/尺寸——彩蛋叠加层坐标换算基准
      this.craneRootX = this.craneNum(n.globalPosition.x);
      this.craneRootY = this.craneNum(n.globalPosition.y);
      this.cranePageW = this.craneNum(n.width as Length);
      this.cranePageH = this.craneNum(n.height as Length);
      if (!this.craneMoved && !this.craneFlying && this.craneHomeGX >= 0) {
        this.craneX = this.craneHomeGX - this.craneRootX;
        this.craneY = this.craneHomeGY - this.craneRootY;
      }
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  /** 局域网发现：取本机 IPv4 前三段（a.b.c.），用于扫描同网段设备 */
  private localSubnetPrefix(): string {
    try {
      const nets = connection.getAllNetsSync();
      for (const n of nets) {
        try {
          const props = connection.getConnectionPropertiesSync(n);
          const addrs = props.linkAddresses;
          if (addrs === undefined || addrs === null) {
            continue;
          }
          for (const la of addrs) {
            const a = la.address;
            if (a === undefined || a === null) {
              continue;
            }
            const ip = a.address;
            if (typeof ip !== 'string' || ip.indexOf(':') >= 0 || ip.startsWith('127.')) {
              continue;
            }
            const parts = ip.split('.');
            if (parts.length === 4) {
              return parts[0] + '.' + parts[1] + '.' + parts[2] + '.';
            }
          }
        } catch (e) {
          // 单个网络取不到属性 → 试下一个
        }
      }
    } catch (e) {
      // 无网络信息权限或未联网
    }
    return '';
  }

  /** 局域网自动发现：并发扫描同网段 1-254 的网关端口，探 /api/status 命中即为候选网关 */
  private async scanLan(): Promise<void> {
    if (this.scanning) {
      return;
    }
    this.scanning = true;
    this.scanMsg = '';
    this.lanDevices = [];
    const pRaw = this.portText.trim().length > 0 ? this.portText.trim() : '9120';
    let port = parseInt(pRaw);
    if (isNaN(port) || port <= 0 || port > 65535) {
      port = 9120;
    }
    const prefix = this.localSubnetPrefix();
    if (prefix.length === 0) {
      this.scanning = false;
      this.scanMsg = '未获取到局域网地址，请确认已连接 Wi-Fi 后重试';
      return;
    }
    this.scanMsg = '正在扫描 ' + prefix + '1 – ' + prefix + '254（端口 ' + port + '）…';
    const hosts: Array<string> = [];
    for (let i = 1; i <= 254; i++) {
      hosts.push(prefix + i.toString());
    }
    const found: Array<LanDev> = [];
    let cursor = 0;
    const worker = async (): Promise<void> => {
      while (cursor < hosts.length) {
        const h = hosts[cursor];
        cursor++;
        try {
          const cl = new ApiClient('http://' + h + ':' + port.toString(), '');
          const st = await cl.status(600);
          if (st.ok) {
            found.push({ host: h, port: port, version: st.version, running: st.gatewayRunning } as LanDev);
          }
        } catch (e) {
          // 该地址无响应 → 跳过
        }
      }
    };
    const ws: Array<Promise<void>> = [];
    for (let i = 0; i < 32; i++) {
      ws.push(worker());
    }
    await Promise.all(ws);
    found.sort((a: LanDev, b: LanDev): number => {
      const ai = parseInt(a.host.substring(prefix.length));
      const bi = parseInt(b.host.substring(prefix.length));
      return ai - bi;
    });
    this.lanDevices = found;
    this.scanning = false;
    this.scanMsg = found.length > 0 ? ('发现 ' + found.length.toString() + ' 台设备，点击填入') : '未发现设备';
  }

  /** 点局域网候选设备 → 回填地址/端口并探测网关状态 */
  private pickLanDev(d: LanDev): void {
    try {
      vibrator.startVibration({ type: 'time', duration: 12 }, { id: 0, usage: 'touch' }).catch(() => {
      });
    } catch (e) {
    }
    this.fillAddr('http://' + d.host + ':' + d.port.toString());
    this.probeStatus('http://' + d.host + ':' + d.port.toString());
    this.setStatus('已填入 ' + d.host + '，输入账号密码即可连接', false);
  }

  /** M7批C 第 5 项：登录前探测 /api/status（宽松：探不到则灰点） */
  private async probeStatus(server: string): Promise<void> {
    if (server.length === 0) {
      return;
    }
    try {
      const client = new ApiClient(server, '');
      const st = await client.status();
      this.statusVersion = st.version;
      this.gatewayRunning = st.ok && st.gatewayRunning;
    } catch (e) {
      this.statusVersion = '';
      this.gatewayRunning = false;
    } finally {
      this.statusProbed = true;
      AppStorage.SetOrCreate('hermes.connProbed', true);
      AppStorage.SetOrCreate('hermes.connVersion', this.statusVersion);
      AppStorage.SetOrCreate('hermes.connRunning', this.gatewayRunning);
      // 统一出口：连接主页检测到网关未运行 → 写入全局标记，对话主页/会话内不再自动刷新去反复探网
      AppStorage.SetOrCreate('hermes.gwDown', !this.gatewayRunning);
      // 网关状态是第一关：网关未运行则全局连接状态直接置未连接（不再残留上次的「连接中」）
      if (!this.gatewayRunning) {
        AppStorage.SetOrCreate('hermes.linkState', 'off');
      }
    }
  }

  // M194：已收藏条目左滑露出两枚按钮——「重命名」（蓝）+「删除」（红，与对话列表同款）
  // M217：两枚按钮统一 60×60，间距 4、右侧留 4（与对话列表 swipeActions 一致）；原来删除钮多包一层 padding(left/right 4)+space 6 → 两钮之间 10、右边缘 4，看着不对称
  @Builder
  savedSwipeBtns(idx: number) {
    Row({ space: 4 }) {
      Column() {
        SymbolGlyph($r('sys.symbol.square_and_pencil'))
          .fontSize(16)
          .fontColor([this.cOnAccent()])
        Text('重命名')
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
        this.openRename(idx);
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
        this.removeSaved(idx);
      })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 4, right: 4 })   // M219：与对话页 swipeActions 一致（卡片↔按钮 4 / 两钮 4 / 右边 4）
  }

  /** M72：保存的完整地址 → 主机 / 端口 两格（https 保留在主机格里，避免重连被降级成 http） */
  private fillAddr(url: string): void {
    let u = url.trim();
    const low = u.toLowerCase();
    if (low.startsWith('https://')) {
      this.scheme = 'https';
      u = u.substring(8);
    } else if (low.startsWith('http://')) {
      this.scheme = 'http';
      u = u.substring(7);
    } else {
      // M213：旧收藏无 scheme 的 host:port 按 http 处理（不强制迁移）
      this.scheme = 'http';
    }
    const slash = u.indexOf('/');
    if (slash >= 0) {
      u = u.substring(0, slash);
    }
    const colon = u.lastIndexOf(':');
    if (colon > 0) {
      this.hostText = u.substring(0, colon);
      this.portText = u.substring(colon + 1);
    } else {
      this.hostText = u;
      this.portText = '';
    }
  }

  /** M213：点选 http/https 分段；若地址框里已写完整 scheme 前缀则同步替换 */
  private pickScheme(sc: string): void {
    this.scheme = sc;
    const h = this.hostText.trim();
    const low = h.toLowerCase();
    let rest = h;
    if (low.startsWith('https://')) {
      rest = h.substring(8);
    } else if (low.startsWith('http://')) {
      rest = h.substring(7);
    }
    if (rest !== h) {
      this.hostText = sc + '://' + rest;
    }
  }

  /** M72/M170：主机 + 端口 → 规范地址（空端口默认 9120；未写 scheme 时私网 http / 公网 https） */
  private buildServer(): string {
    let raw = this.hostText.trim();
    const low = raw.toLowerCase();
    let scheme = '';
    if (low.startsWith('https://')) {
      scheme = 'https://';
      raw = raw.substring(8);
    } else if (low.startsWith('http://')) {
      scheme = 'http://';
      raw = raw.substring(7);
    }
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    if (raw.length === 0) {
      return '';
    }
    const p = this.portText.trim().length > 0 ? this.portText.trim() : '9120';
    // M213：地址框带 scheme 时以它为准，否则用分段选择（默认 http；公网 http 由 transportVerdict 拒绝提示）
    const sch = scheme.length > 0 ? scheme : (this.scheme === 'https' ? 'https://' : 'http://');
    return normalizeServer(sch + raw + ':' + p);
  }

  // ── M68：收藏连接信息 ──
  private async loadSaved(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const raw = await getSavedConnections(this.ctx);
      const arr = JSON.parse(raw) as Array<Record<string, Object>>;
      const out: Array<SavedConn> = [];
      if (arr !== null && arr !== undefined) {
        for (const o of arr) {
          const srv = typeof o['server'] === 'string' ? o['server'] as string : '';
          const usr = typeof o['username'] === 'string' ? o['username'] as string : '';
          const pwd = typeof o['password'] === 'string' ? o['password'] as string : '';
          const nm = typeof o['name'] === 'string' ? o['name'] as string : '';
          if (srv.length > 0 && usr.length > 0) {
            out.push({ server: srv, username: usr, password: pwd, name: nm } as SavedConn);
          }
        }
      }
      this.saved = out;
    } catch (e) {
      this.saved = [];
    }
  }

  private async persistSaved(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      await setSavedConnections(this.ctx, JSON.stringify(this.saved));
    } catch (e) {
      // 忽略
    }
  }

  private saveCurrent(): void {
    const server = this.buildServer();
    const user = this.username.trim();
    if (server.length === 0 || user.length === 0 || this.password.length === 0) {
      this.setStatus('请先填好地址、端口、账户和密码再收藏', true);
      return;
    }
    const next: Array<SavedConn> = [];
    // M194：重复收藏同一连接时保留原别名
    let keepName = '';
    for (const old of this.saved) {
      if (old.server === server && old.username === user) {
        keepName = old.name;
      }
    }
    next.push({ server: server, username: user, password: this.password, name: keepName } as SavedConn);
    for (const c of this.saved) {
      if (c.server === server && c.username === user) {
        continue;
      }
      next.push(c);
    }
    while (next.length > 6) {
      next.pop();
    }
    this.saved = next;
    this.persistSaved();
    promptAction.showToast({ message: '已收藏', duration: 1500 });
  }

  /** M194：打开别名重命名弹窗（预填当前别名） */
  private openRename(idx: number): void {
    if (idx < 0 || idx >= this.saved.length) {
      return;
    }
    const cur = this.saved[idx];
    this.renameText = cur.name.length > 0 ? cur.name : '';
    // M217：改名是本地别名，不是账号密码——先关掉系统自动填充，避免弹密码保险箱
    this.autoFillEnabled = false;
    this.renameIdx = idx;
  }

  /** M194：确认别名——空串表示清除别名，回落显示 账号 @ 地址 */
  private applyRename(): void {
    const idx = this.renameIdx;
    if (idx < 0 || idx >= this.saved.length) {
      this.renameIdx = -1;
      return;
    }
    const next: Array<SavedConn> = [];
    for (let i = 0; i < this.saved.length; i++) {
      const it = this.saved[i];
      if (i === idx) {
        next.push({ server: it.server, username: it.username, password: it.password, name: this.renameText.trim() } as SavedConn);
      } else {
        next.push(it);
      }
    }
    this.saved = next;
    this.persistSaved();
    this.renameIdx = -1;
    this.renameText = '';
    promptAction.showToast({ message: '别名已保存', duration: 1500 });
  }

  private removeSaved(idx: number): void {
    const next: Array<SavedConn> = [];
    for (let i = 0; i < this.saved.length; i++) {
      if (i !== idx) {
        next.push(this.saved[i]);
      }
    }
    this.saved = next;
    this.persistSaved();
  }

  /** M68：点已收藏项 → 回填三个输入框并直接连接，成功后进对话主页 */
  /** 网关未运行时，连接状态一律按未连接显示（网关状态是连接状态的第一关） */
  private effLink(): string {
    if (this.statusProbed && !this.gatewayRunning) {
      return 'off';
    }
    return this.linkState;
  }

  /** M211：连接状态文案（hermes.linkState：ok/warn/connecting/off） */
  private linkStateLabel(): string {
    const ls = this.effLink();
    if (ls === 'ok') {
      return '已连接';
    }
    if (ls === 'off') {
      return '未连接';
    }
    return '连接中';
  }

  private linkStateColor(): string {
    if (this.effLink() === 'ok') {
      return this.dark ? '#22C55E' : '#15803D';
    }
    if (this.effLink() === 'off') {
      return this.dark ? '#9CA3AF' : '#6B7280';
    }
    return this.dark ? '#F59E0B' : '#B45309';
  }

  /** M207：收藏条目长按时刻，用于屏蔽长按松手后的 onClick */
  private savedLongPressAt: number = 0;
  private connecting: boolean = false;

  /** M207：轻触感反馈（短震；无震动能力/权限时静默失败，不影响点击） */
  private hapticTap(): void {
    try {
      vibrator.startVibration({ type: 'time', duration: 12 }, { id: 0, usage: 'touch' }).catch(() => {
      });
    } catch (e) {
    }
  }

  private async connectSaved(c: SavedConn): Promise<void> {
    if (this.busy || this.connecting) {
      return;
    }
    // M207：独立的连接中标记——防止快速连点触发两次连接流程（不干扰 doConnect 的 busy 状态机）
    this.connecting = true;
    try {
      this.fillAddr(c.server);
      this.username = c.username;
      this.password = c.password;
      this.probeStatus(c.server);
      await this.doConnect();
    } finally {
      this.connecting = false;
    }
  }

  private async doConnect(): Promise<void> {
    // M225：先分项校验输入，直接指出是地址/端口问题还是账号密码没填
    const hostRaw = this.hostText.trim();
    if (hostRaw.length === 0) {
      this.setStatus('请填写服务器地址（局域网填 IP，如 192.168.1.8）', true);
      return;
    }
    const pRaw = this.portText.trim().length > 0 ? this.portText.trim() : '9120';
    const pNum = Number(pRaw);
    if (!/^\d+$/.test(pRaw) || isNaN(pNum) || pNum <= 0 || pNum > 65535) {
      this.setStatus('端口号无效：应为 1–65535 之间的数字', true);
      return;
    }
    if (this.username.trim().length === 0) {
      this.setStatus('请填写账户（用户名）', true);
      return;
    }
    if (this.password.length === 0) {
      this.setStatus('请填写密码', true);
      return;
    }
    const server = this.buildServer();
    if (server.length === 0) {
      this.setStatus('服务器地址格式不正确，请检查后重试', true);
      return;
    }
    // M170 传输安全：公网明文 HTTP 直接拒绝；私网明文需用户明确确认一次
    const verdict = transportVerdict(server);
    if (verdict.length > 0) {
      this.setStatus(verdict, true);
      return;
    }
    if (isInsecurePrivate(server) && this.insecureOkFor !== server) {
      AlertDialog.show({
        title: '非加密连接提示',
        message: '当前地址使用 HTTP 明文连接（仅建议在可信的局域网/内网使用）。账号、密码与对话内容不会被加密，可能被同一网络内的其他人截获。\n\n如需加密连接，请把地址改为 https:// 开头（或把主机名填成 https://主机）。',
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          action: () => {
          }
        },
        secondaryButton: {
          value: '仍要继续',
          fontColor: this.dark ? '#F87171' : '#B42318',
          action: () => {
            this.insecureOkFor = server;
            this.doConnect();
          }
        }
      });
      return;
    }
    this.busy = true;
    try {
      this.setStatus('探测服务器…', false);
      const client = new ApiClient(server, '');
      const st = await client.status();
      if (!st.ok) {
        // M225：地址/端口类错误分类——404=端口能通但不是网关；其它非 200=服务器返回异常
        if (st.httpCode === 404) {
          this.setStatus(NET_NOT_GATEWAY_MSG, true);
        } else if (st.httpCode === 0) {
          this.setStatus('服务器无响应：请检查地址、端口是否正确', true);
        } else {
          this.setStatus('服务器返回异常（HTTP ' + st.httpCode + '）：请检查地址和端口', true);
        }
        return;
      }
      if (st.version.length === 0) {
        this.setStatus(NET_NOT_GATEWAY_MSG, true);
        return;
      }
      if (!st.gatewayRunning) {
        this.setStatus(NET_GW_DOWN_MSG, true);
        return;
      }
      this.setStatus('登录中…', false);
      const r: LoginResult = await client.login(this.username, this.password);
      if (!r.ok) {
        this.setStatus(r.message, true);
        return;
      }
      await setServer(this.ctx!, server);
      await setCookie(this.ctx!, client.getCookie());
      AuthManager.markLoggedIn(client.getCookie());
      await setUsername(this.ctx!, this.username);
      await setPassword(this.ctx!, this.password);
      resetGateway();
      // M201：登录成功，清掉之前登出/失败遗留的灰灯状态
      AppStorage.SetOrCreate('hermes.linkState', 'ok');
      AppStorage.SetOrCreate('hermes.gwDown', false);
      this.setStatus('校验身份…', false);
      await client.me();
      this.setStatus('', false);
      // M172/M176：登录成功 → 拉起系统密码保险箱保存提示
      this.saveToPasswordVault();
      await replaceWithFade('pages/SessionsPage');
    } catch (e) {
      const err = e as Error;
      this.setStatus(err.message.length > 0 ? err.message : '连接失败', true);
    } finally {
      this.busy = false;
    }
  }
}