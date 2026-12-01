# 影库 CatPaw · iOS 空壳影视客户端

一个 iOS 端的「空壳」影视 App：**App 本身不含任何片源**，启动后填一个地址，就能打开你自己那套影视站的完整界面（搜索、网盘扫码登录、播放、投屏）。

配套的片源服务来自你给的接口 `https://catpaw.douer.me/index.js`（md5 `29b1b4c2ee0eb1d2bbcc75a79bbb2fa8`），已随包提供，本地就能跑起来。

---

## 一、为什么是「壳 + 服务端」

你给的这个 `.md5` 接口不是普通网页接口，也不是 TVBox 那种 JSON 配置——它是**猫影视（catvod）体系的一整个 Node.js 服务端程序**（11.4 MB 的 `index.js`），内部自带 fastify 服务、68 个采集爬虫、网盘(夸克/UC/115/百度/阿里/光鸭…)扫码登录、pansou 盘搜、Emby 兼容层，跑起来后会在 `2333` 端口提供一个完整影视网站：`/website`。

它有大量 `require('node:xxx')` 和 `http.createServer`，**iOS 上没有 Node 运行时，App 里跑不动**（JavaScriptCore 没有文件系统、没有 socket、没有 fastify）。

所以正确形态是两半：

```
┌────────────┐        Wi-Fi/公网        ┌──────────────────────┐
│ iPhone App │  ───────────────────▶   │ 电脑或 VPS 上跑的服务 │
│  (本工程)  │   http://IP:2333/website│  node server.js      │
└────────────┘                          └──────────────────────┘
```

App 只负责「打开地址 + 全屏播放 + 记住配置」，片源、缓存、解析全在服务端。这样升级换源只改服务端，App 不用重装。

---

## 二、三步用起来

### 1. 电脑上启动服务

进入 `server/` 目录：

- Windows：双击 `启动服务.bat`
- macOS / Linux：`chmod +x start.sh && ./start.sh`

前提是装了 **Node.js 18+**（https://nodejs.org）。启动成功会打印：

```
  网页入口: http://127.0.0.1:2333/website
  手机访问: http://<本机局域网IP>:2333/website
```

先用电脑浏览器打开 `http://127.0.0.1:2333/website` 验证：应出现「猫爪」登录/网盘扫码页。能打开就说明服务正常。

> 首次启动会加载 11 MB 的源文件，等 3–5 秒再接请求。

### 2. 查到电脑的局域网 IP

- Windows：`ipconfig`，看「IPv4 地址」，形如 `192.168.1.10`
- macOS：`ipconfig getifaddr en0`

手机和电脑连同一个 Wi-Fi。

### 3. 编译 / 安装 App

**方式 A：有 Mac** —— 用 Xcode 打开 `CatPaw.xcodeproj`，选你的 iPhone，改 Bundle Identifier 与 Team，Run。

**方式 B：没有 Mac** —— 把整个 `CatPaw` 目录推到 GitHub 仓库，仓库自带 workflow（`.github/workflows/build-ipa.yml`），在 Actions 里手动 Run 一次，跑完在 Artifacts 下载 `CatPaw-unsigned-ipa`，用 **Sideloadly / AltStore** 自签装到 iPhone。

装好后打开 App，填：`http://192.168.1.10:2333/website`（换成你电脑的 IP），点「开始使用」。

---

## 三、工程结构

```
CatPaw/
├─ CatPaw.xcodeproj/                Xcode 工程（iOS 16.0+，iPhone/iPad 通用）
│  └─ xcshareddata/xcschemes/       CatPaw.xcscheme
├─ CatPaw/
│  ├─ CatPawApp.swift               入口
│  ├─ ShellModel.swift              地址状态机 + 引导页 + 设置页
│  ├─ WebShellView.swift            WKWebView 外壳（全屏/手势/错误兜底/悬浮控制条）
│  ├─ Info.plist                    ATS 放开、横竖屏、深色、后台音频
│  └─ Assets.xcassets               AppIcon（1024，无透明）+ AccentColor
├─ .github/workflows/build-ipa.yml  云端编译出未签名 ipa
├─ server/
│  ├─ index.js                      你给的源（md5 已校验一致）
│  ├─ server.js                     启动器：注入宿主桩，起 fastify
│  ├─ 启动服务.bat / start.sh
└─ README.md
```

App 名 `影库`，Bundle ID `com.catpaw.shell`（自签可随便改）。

---

## 四、已知边界（说清楚，免得踩坑）

1. **必须有一台常开的机器跑服务端**。App 不会自己起服务，也不能把 `index.js` 打包进 ipa 里执行。
2. **上不了 App Store**。这类聚合客户端会被拒，只能自签或企业签侧载（免费证书 7 天有效，需重签）。
3. 电脑防火墙要放行 `2333` 端口，否则手机连不上（Windows 首次运行 node 会弹「允许访问」）。
4. 服务端日志默认静音，需要排查时设环境变量 `DEBUG=1`（在 `server.js` 里把 `console` 的 noop 去掉即可）。
5. 外网访问：把 `2333` 映射到公网（路由器端口转发或 frp），App 里填公网地址；建议加个反向代理与访问密码，别裸奔。
6. 源里的网盘扫码登录、Cookie 都保存在服务端进程内（`default.db.json`），重启可能需重扫。

---

## 五、换源 / 更新

`server/index.js` 就是你原来的接口文件，直接替换成新版本（同名）即可，`server.js` 不用改。启动器只做三件事：造 `require`、注入宿主桩
（`catServerFactory` / `catDartServerPort` / `messageToDart` / `getPanName` / `getPanEnabled` / `structuredClone`）、调用 `module.exports.start()`。
