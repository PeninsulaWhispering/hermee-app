# 鹤觅

Hermes 网关的第三方鸿蒙（HarmonyOS）客户端，用 ArkTS 原生编写。

连接你自己部署的 Hermes 网关，在手机上收发消息、查看会话与工具调用、审批操作请求，界面支持浅色/深色主题与气泡自定义配色。

> 本应用不是模型服务提供者，不运营任何中转服务器：首次使用需填写你自己（或你所在组织）部署的 Hermes 网关地址并登录。

![license](https://img.shields.io/badge/license-Apache--2.0-2b74ff) ![platform](https://img.shields.io/badge/platform-HarmonyOS-2b74ff) ![sdk](https://img.shields.io/badge/SDK-API%2026-555)

![鹤觅 横幅](docs/screenshots/banner.png?v=4)

![界面展示](docs/screenshots/showcase.png?v=4)

## 特色功能

![特色功能](docs/screenshots/features.png?v=5)

- **文件树面板**：浏览网关工作目录，文本、代码与图片点击即可预览
- **子智能体并行**：一句话把任务拆成几份，多个子智能体同时跑，实时看进度、完成后自动汇总
- **左滑置顶 · 删除**：会话列表左滑即出快捷操作，单手整理列表
- **审批模式**：手动 / 智能 / 关闭三档，危险操作先问过你再执行
- **会话内搜索**：关键字高亮命中并逐个跳转
- **聊天气泡**：深浅双主题 + 强调色 / 气泡自定义配色
- **模型设置**：主模型 + 备用模型链（fallback）自动兜底
- **用量统计**：按日 token 柱状图、按模型费用与调用次数
- **例行任务**：cron 定时让智能体自动干活并投递结果
- **桌面服务卡片**：「我的 Hermes」卡片显示网关在线状态、未读对话数、待审批与待回答数，点击直达应用

## 功能

- 对话：流式输出、Markdown 渲染、代码块、工具调用卡片、子智能体面板（实时看每个子代理的任务与进度）、审批/追问交互、会话内搜索、右侧时间线定位、长按选字（系统文字选择菜单）、按住说话语音输入、图片与文件随消息发送、断线重连、后台继续生成、后台回复完成 / 待审批 / 待回答通知
- 会话：搜索、筛选（全部/运行中/未读，列表空白处左右滑可切换）、置顶、重命名、归档、多选删除、按时间归档的折叠文件夹、足迹热力
- 模型：按会话切换模型与思考深度、主模型/备用模型链设置、用量统计（tokens / 调用次数 / 费用估算）、例行任务（定时任务）
- 外观：浅色/深色/跟随系统主题、强调色与壁纸取色、聊天气泡自定义配色、字号缩放、列表密度、窗口透明与粒子动效、页面左右位移转场
- 连接：自建网关地址/端口/账号登录，连接失败按环节分类提示（地址解析 / 端口拒绝 / 超时 / 非网关 / 网关未运行 / 账号密码错误），网关状态是连接状态的第一关；多服务器收藏并可起别名，公网强制 HTTPS，局域网与 Tailscale 地址使用 HTTP 前会明确确认或直接放行
- 桌面卡片：服务卡片「我的 Hermes」（2×2 / 2×4），显示对应网关在线/离线、未读对话数、待审批与待回答数，右下角淡化的纸鹤水印，点击打开应用
- 文件：浏览网关工作目录文件树，文本 / 代码 / 图片直接预览（/api/fs）
- 安全：登录凭据保存在系统安全存储（可选系统密码保险箱），不在普通配置里存明文
- 隐私：首启隐私同意门、应用内用户协议与隐私政策、可随时退出登录

## 安全与隐私

- 不收集个人信息，不接入第三方统计/广告/推送 SDK
- 详见 [PRIVACY.md](PRIVACY.md)

## 安装（HarmonyOS 真机）

华为对非应用市场分发的限制：**用发布证书签名的包不能直接安装**，需要开发者模式 + 电脑侧载，或直接用 DevEco Studio 打开源码运行（自动签名）。

三种方式见 [INSTALL.md](INSTALL.md)。

## 从源码构建

需要 DevEco Studio 6（HarmonyOS SDK API 26 / 26.0.1）。

1. DevEco Studio 打开本目录
2. File → Project Structure → Signing Configs → 勾选 *Automatically generate signature*（登录华为开发者账号）
3. 连接手机（开启开发者模式与 USB 调试），点 Run 即可安装到真机

命令行构建（需先在 DevEco 里生成好调试签名）：

```bash
hvigorw assembleHap --mode module -p product=default -p buildMode=release
```

## 目录结构

```
AppScope/           应用级配置（包名 com.hermee.app、版本、图标）
entry/              主模块（ArkTS 源码、资源、module.json5）
docs/screenshots/   应用截图
tools/              图标生成、应用海报生成、签名辅助脚本
PRIVACY.md          隐私政策
INSTALL.md          安装方式说明
```

## 反馈

有问题或建议请在本仓库开 Issue；也可以在公众号「半岛呓语」下留言——那里会记录这个应用的更新计划和最新状态。

## 维护者

[@PeninsulaWhispering](https://github.com/PeninsulaWhispering)

公众号：**半岛呓语**

## 许可证

[Apache License 2.0](LICENSE)。Hermes 及相关名称归其权利人所有；本应用为其第三方客户端。

## Star History

[![Star History Chart](https://api.star-history.com/svg?repos=PeninsulaWhispering/hermee-app&type=Date)](https://star-history.com/#PeninsulaWhispering/hermee-app&Date)
