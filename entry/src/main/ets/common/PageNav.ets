import router from '@ohos.router';
import display from '@ohos.display';

/** M221：屏幕宽度（vp），页面转场全宽滑动的位移量 */
/** M222：一次性转场方向（页签切换用）——'left' 表示目标页在左，新页自左滑入 */
export function setNavDir(dir: string): void {
  AppStorage.SetOrCreate<string>('hermes.navDir', dir);
  // 转场结束后复位为默认（右侧滑入），避免影响普通的 pushUrl 跳转
  setTimeout(() => {
    AppStorage.SetOrCreate<string>('hermes.navDir', 'right');
  }, 900);
}

function navDirSign(): number {
  const d: string | undefined = AppStorage.Get<string>('hermes.navDir');
  return d === 'left' ? -1 : 1;
}

/** M222：push 时新页入场位移（页签在右 → 自右滑入 +w；页签在左 → 自左滑入 -w） */
export function navEnterPushX(): number {
  return navDirSign() * screenWidthVp();
}

/** M222：push 时旧页视差位移（反向 0.3w） */
export function navExitPushX(): number {
  return -navDirSign() * Math.round(screenWidthVp() * 0.3);
}

/** M222：pop 时下层页复位位移（与 push 时旧页视差同向） */
export function navEnterPopX(): number {
  return -navDirSign() * Math.round(screenWidthVp() * 0.3);
}

/** M222：pop 时退场页滑出位移（回到它进场的方向） */
export function navExitPopX(): number {
  return navDirSign() * screenWidthVp();
}

export function screenWidthVp(): number {
  try {
    const d = display.getDefaultDisplaySync();
    if (d !== undefined && d !== null && d.densityPixels > 0 && d.width > 0) {
      return Math.round(d.width / d.densityPixels);
    }
  } catch (e) {
    // 取不到时退回常见宽度
  }
  return 360;
}

/**
 * M215：带动画的「替换式」根导航（用于 tab 切换 / 登录登出 / 切换会话等原 replaceUrl 切点）。
 * Router 的 replaceUrl 不支持转场 → 单帧直切；改为 pushUrl 触发系统 pageTransition
 * （各页 pageTransition()：RouteType.None、320ms、springCurve、纯 opacity 淡入淡出），
 * 等动画走完（约 320ms，留余量 520ms）再 clear() 收敛页面栈，只保留当前页 → 语义等同 replaceUrl：
 * 不堆返回栈、返回键行为不变。旧页在 clear 时销毁（约 0.5s 延迟），期间处于后台不渲染。
 */
export interface PageNavParams {
  manual?: boolean;
  sessionId?: string;
  title?: string;
}

export async function replaceWithFade(url: string, params?: PageNavParams): Promise<void> {
  const options: router.RouterOptions = { url: url };
  if (params !== undefined) {
    options.params = params;
  }
  await router.pushUrl(options);
  const pageName = url.substring(url.lastIndexOf('/') + 1);
  setTimeout(() => {
    try {
      const st = router.getState();
      // 只在本页仍在栈顶时收敛栈：若期间又 push 了新页面（如通知点击跳会话页），
      // 盲目 clear 会把新页面之下的列表页一起清掉，导致返回键直接退出 App
      const topName = st !== undefined && st !== null && st.name !== undefined ? st.name : '';
      const topPath = st !== undefined && st !== null && st.path !== undefined ? st.path : '';
      const onTop = topName === pageName || (topPath.length > 0 && topPath.indexOf(pageName) >= 0);
      if (st !== undefined && st !== null && st.index > 0 && onTop) {
        router.clear();
      }
    } catch (e) {
      // 忽略 clear 失败（页面已退出等）
    }
  }, 520);
}
