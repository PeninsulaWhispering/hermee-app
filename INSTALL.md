# 安装说明（鸿蒙真机）

包的包名是 `com.hermee.app`。普通用户无法像 Android 那样点一下 apk 就装；鸿蒙对非应用市场应用有系统级限制：

- **发布证书**签名的 `.hap/.app` **不能**用 `hdc install` 装到真机（报 `code:9568322 not trusted app source`），只能走应用市场；
- 非市场安装需要**开发者模式 + 电脑侧载**，或用 DevEco Studio 用调试证书签名后运行。

## 方式一：DevEco Studio 一键运行（推荐，最省事）

1. 电脑安装 [DevEco Studio](https://developer.huawei.com/consumer/cn/deveco-studio/)（HarmonyOS SDK API 26）
2. 手机：设置 → 关于手机 → 连续点版本号开启开发者模式 → 系统和更新 → 开发人员选项 → 打开 USB 调试
3. 数据线连电脑，手机弹窗点「允许调试」
4. DevEco 打开本项目 → File → Project Structure → Signing Configs → 勾选 **Automatically generate signature**（按提示登录华为开发者账号，免费）
5. 选中真机 → 点 Run（或 `hvigorw assembleHap --mode module -p product=default` 生成带调试签名的 hap 后 `hdc install entry-default-signed.hap`）

调试证书有效期约一年，到期重新点一次自动签名即可。

## 方式二：命令行 hdc 安装（需自己签）

签名流程见 `tools/sign_release.sh`（用 DevEco 生成的调试证书把其中的证书路径/别名换掉即可；发布证书签出的包只能上架用）。

```bash
# 连接手机后
hdc list targets
hdc install -r entry-default-signed.hap
```

## 方式三：等应用市场上架

如果之后上架华为应用市场，可直接在市场内安装，无需开发者模式。
