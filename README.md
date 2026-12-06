<div align="center">

<img src="assets/branding/app_icon.png" alt="OmniVerse Icon" width="96" height="96" />

# OmniVerse · 万象枢

**跨平台影视 · 动漫 · 漫画 · 小说四合一泛娱乐中枢**

[![Version](https://img.shields.io/badge/Version-v1.1.00-5AC8FA?style=flat-square)](https://github.com/tao1801050815-debug/OmniVerse/releases/tag/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/tao1801050815-debug/OmniVerse/build.yml?style=flat-square&label=CI%20Build)](https://github.com/tao1801050815-debug/OmniVerse/actions)
[![Platforms](https://img.shields.io/badge/Platforms-iOS%20%7C%20iPadOS%20%7C%20Android%20%7C%20Windows-8B5CF6?style=flat-square)](#-下载与安装)
[![Flutter](https://img.shields.io/badge/Flutter-Stable-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev)

[下载与安装](#-下载与安装) · [界面预览](#-三端界面预览) · [功能一览](#-核心功能) · [规则仓库与自定义源](#-规则仓库与自定义源指南) · [本地构建](#-本地开发与验证)

<br />

![OmniVerse Hero Banner](assets/branding/hero_cover.jpg)

</div>

---

## 简介

**OmniVerse（万象枢）** 是一款统一管理**影视、动漫、漫画、小说**四大内容形态的跨平台客户端。它将 **Bangumi / TMDB 元数据中枢**、**可扩展多协议内容源与规则仓库**、**私有媒体库（Emby / Jellyfin / WebDAV / Alist）**、**原生增强播放器**以及**全功能书漫阅读器**整合在同一套自适应跨端界面之中，并提供统一的追更库、观看/阅读断点、离线缓存与加密白名单云同步。

- **统一包名 / Bundle ID**：`dev.omniverse.hub`
- **当前正式版本**：`v1.1.00`

---

## 📦 下载与安装

每次提交至 `main` 分支后，GitHub Actions 会自动执行静态分析、全量测试与四平台构建，产物自动发布至 `latest`：

| 平台 | 安装包 / 订阅方式 | 获取地址 |
| :--- | :--- | :--- |
| **iPhone / iPad** | 未签名 `.ipa`（支持全能签 / 轻松签 / AltStore） | [下载 OmniVerse-unsigned.ipa](https://github.com/tao1801050815-debug/OmniVerse/releases/download/latest/OmniVerse-unsigned.ipa) |
| **Android** | 通用 `.apk` 安装包 | [下载 OmniVerse-Android.apk](https://github.com/tao1801050815-debug/OmniVerse/releases/download/latest/OmniVerse-Android.apk) |
| **Windows (x64)** | 免安装便携压缩包 `.zip` | [下载 OmniVerse-Windows-x64.zip](https://github.com/tao1801050815-debug/OmniVerse/releases/download/latest/OmniVerse-Windows-x64.zip) |
| **全部产物与历史** | GitHub Releases | [前往 Releases 页面](https://github.com/tao1801050815-debug/OmniVerse/releases/tag/latest) |

### iOS 软件源一键订阅（推荐）
在 **全能签 / 轻松签 / AltStore** 中添加以下软件源地址，后续发版即可在应用内直接检测更新并覆盖安装：

```text
https://github.com/tao1801050815-debug/OmniVerse/releases/download/latest/apps.json
```

---

## 🖼️ 三端界面预览

| 手机端 (390×844) | 平板端 (1024×1366) | Windows 桌面端 (1600×900) |
| :---: | :---: | :---: |
| ![Phone](test/goldens/preview_1_phone_discover.png) | ![Tablet](test/goldens/preview_2_tablet_discover.png) | ![Desktop](test/goldens/preview_3_desktop_discover.png) |

---

## ✨ 核心功能

### 1. 跨端自适应与交互体验
- **三断点自适应布局**：手机端采用可**按住左右拖动切换**的悬浮底部导航栏（速度驱动的横向拉伸 + 纵向微压扁弹性胶囊形变、跨项触感反馈、松手弹簧落位）；平板竖屏自动切换紧凑侧栏；平板横屏与 Windows 桌面端展开完整侧栏。
- **统一视觉规范与衬线字体**：内置 [DESIGN.md](DESIGN.md) 视觉令牌与全局 `AnthropicSerifWebText-Full` 衬线字体（覆盖拉丁、中文、日文假名与韩文），极低边框噪声，把视觉重心留给海报与视频画面。
- **单页保活与零重影切换**：各频道页面独立渲染并保持滚动状态，切换顺滑无穿透。
- **隐私数字密码锁**：支持设置本地 PIN 锁与切后台自动隐私遮罩。

### 2. 统一元数据、近期热播推荐与全站标签搜索
- **主推近期新作与正在热播**：发现页优先展示 Bangumi 当季每日放送与近一年高热新番/新漫/轻小说、TMDB 本周全球热播与正在热映（未填 TMDB Token 时自动从已启用视频源拉取最新热播剧）。
- **搜索同名聚合与封面补全**：聚合搜索按「归一化标题 + 频道」自动合并多源同名剧集，优先继承高质量官方海报并标注命中的源数量，避免重复刷屏；海报组件内置防盗链请求头与相对协议 URL 补全。
- **全站题材标签体系与标签搜索**：自动拉取 Bangumi / TMDB / 视频源题材标签；作品详情页点击任意标签直达标签搜索，搜索页支持热门标签快捷筛选与 `#标签` 检索。
- **同 IP 跨媒介联动 & SQLite 追更库**：动画 ↔ 漫画 ↔ 轻小说一键互跳，统一记录追更状态与精确断点。

### 3. 可扩展多源引擎、规则仓库与私有媒体库
- **扩展规则仓库商店**：自由添加多个自定义规则仓库订阅 URL，展示可选列表并自动比对版本号，支持一键**安装 / 更新 / 全部更新 / 卸载**。
- **详情页「开始观看」与实时多源切换**：作品详情页提供醒目的「开始观看 / 开始阅读」主按钮，点击后并发聚合全部已启用源与线路，随时切换不同源开播。
- **全谱系内容源支持**：
  - **标准视频接口源**：兼容主流标准 JSON 影视点播接口（默认浏览器 UA、合并查询参数、直链自动补 UA/Referer）。
  - **网页解析规则**：纯 Dart XPath 解析（支持 GET / POST 搜索），配合后台无头嗅探与 DRM 检测分流（明文 / 标准 AES-128 直进原生播放器，受保护内容安全降级至内嵌影院页）。
  - **书漫解析规则**：统一 JSON 规则引擎，同时兼容 XPath 与 CSS 选择器，支持漫画图集与小说正文解析。
  - **Emby / Jellyfin 私有库**：支持 API Key 或账号密码登录、自动分季与原盘直连硬解。
  - **WebDAV / Alist 私有网盘**：支持 Basic Auth 与 `PROPFIND` 多级扫描，自动识别视频、漫画（含远端 `.cbz`/`.zip`）与小说（`.txt`/`.md`/`.epub`）。
- **一键测速体检**：并发检测已安装各源的连通性与响应延迟（绿 / 黄 / 红状态标记）。
- **本地资源直读**：支持一键导入本地规则文件（`.json`，兼容 Base64 编码规则串，自动识别视频接口 / 网页解析 / 书漫规则三类并批量入库），并可直接播放本地视频与打开本地漫画、小说。

### 4. 原生增强播放器（`media_kit` / `libmpv`）
- **同树横屏沉浸全屏与右侧设置抽屉**：全屏状态下弹幕层与双语字幕永不丢失；支持单击显隐、双击播停、顶部/底部完整控制栏，以及全屏下随时从右侧滑出的设置抽屉（直接调节**倍速、Anime4K 超分、锐化、弹幕设置、字幕、缓存、选集与播放内一键换源**）。
- **免配置实时弹幕**：开箱即用自动匹配公开弹幕（同时兼容弹弹Play v2 签名、自定义免密弹幕网关与本地 `.xml` 导入）；高性能画布三轨防重叠渲染，实时同步透明度、字号、显示区域、倍速与进度拖动。
- **Anime4K GLSL 实时超分**：内置 MIT 许可 `效率 / 画质` 两档 mpv 着色器，支持在设置页与全屏播放器内实时切换。
- **AI 实时双语字幕**：支持挂载本地 `.srt` / `.vtt` 字幕，并可接入自定义 OpenAI 兼容接口按窗口批量翻译双语字幕（带 LRU 缓存）。
- **M3U8 离线缓存中心**：多线程并发下载明文 / 标准 AES-128 分片、本地重写离线播放清单、支持暂停/重试/删除与本地直播（下载前强制校验，自动拒绝受商业 DRM 保护流）。

### 5. 全功能漫画与小说阅读器
- **漫画阅读器**：支持在线规则、本地 `.cbz` / `.zip` 及 WebDAV 远端漫画包；提供**条漫瀑布流 / 日漫右翻 / 双页对开**三模式、后 3 页静默预加载、单话离线缓存与**章节内一键换源**。
- **小说阅读器**：支持在线规则、本地 `.txt` / `.md` / `.epub`（纯 Dart 零依赖解析，支持 `toc.ncx` 与 EPUB3 `nav.xhtml`）；提供**上下滚动 / 左右分页**双模式、护眼三套配色、下章静默预载、章节离线缓存与**章节内一键换源**。

### 6. 多端云同步
- **GitHub Gist 白名单同步**：同步追更库、播放/阅读进度、规则仓库列表与基础偏好；**显式白名单机制严格排除所有 API Key、Token、私有库凭据、隐私锁哈希及 Cookie**。

---

## 🧩 规则仓库与自定义源指南

OmniVerse 主程序不内置任何第三方站点，你可以在「源中心」自由添加以下任意来源：

### 1. 规则仓库订阅（支持两种索引格式）
在 **源中心 → 规则仓库 → 添加仓库** 中填入静态 JSON 地址（如 GitHub Raw / CDN 托管地址）：

<details>
<summary><b>格式 A：扁平目录索引（<code>index.json</code> + 同级 <code>&lt;name&gt;.json</code>）</b></summary>

```json
[
  {
    "name": "示例规则",
    "version": "1.2",
    "author": "maintainer",
    "lastUpdate": 1733000000000
  }
]
```
> 填入仓库目录 URL 时会自动补全 `/index.json`；点击安装时按 `name` 自动拉取同级 `<name>.json`（或条目中的 `downloadUrl`）。

</details>

<details>
<summary><b>格式 B：单文件合集 JSON（支持直接内联视频源 / 网页规则 / 书漫规则）</b></summary>

```json
{
  "rules": [
    {
      "name": "示例视频接口",
      "version": "1.0",
      "apiUrl": "https://example.com/api.php/provide/vod/"
    },
    {
      "name": "示例小说书源",
      "version": "1.0",
      "channel": "novel",
      "baseUrl": "https://books.example.com",
      "searchUrl": "https://books.example.com/search?q=@keyword",
      "searchList": ".book-item",
      "searchTitle": ".title",
      "searchUrlSelector": "a@href",
      "chapterList": "#chapters li a",
      "chapterTitle": "",
      "chapterUrlSelector": "@href",
      "contentSelector": "#chapter-content"
    }
  ]
}
```

</details>

### 2. 可选增强项配置（全部为可选项，仅存本机）

| 设置项 | 作用 | 是否必填 |
| :--- | :--- | :--- |
| **TMDB Read Token** | 激活发现页全球影视热榜与影视搜索 | 选填 |
| **弹弹Play AppId / Secret** | 开启线上番剧弹幕自动匹配与拉取（不填仍可导入本地 `.xml` 弹幕） | 选填 |
| **AI 字幕接口 / Key / 模型** | 为 `.srt` / `.vtt` 外挂字幕开启实时双语翻译 | 选填 |
| **GitHub Gist Token / ID** | 开启多设备追更库、进度与规则仓库同步 | 选填 |

---

## 🛠️ 本地开发与验证

### 环境要求
- Flutter `stable`（Dart `>= 3.4.0`）
- Windows 编译需 Visual Studio C++ 桌面开发工作负载；iOS 打包需 macOS + Xcode（也可直接依托本项目 GitHub Actions 云端自动构建四端产物）

### 常用命令
```bash
# 拉取依赖
flutter pub get

# 静态代码检查
flutter analyze --no-fatal-infos

# 运行全部 216 项测试（含 19 组单元/组件测试与三端 Golden 预览图）
flutter test
```

### 核心目录概览
```text
lib/
├── core/
│   ├── danmaku/      # 弹弹Play 签名客户端与 JSON/XML 解析
│   ├── metadata/     # Bangumi / TMDB 双元数据客户端
│   ├── models/       # 跨四频道统一数据模型
│   ├── platform/     # 三断点自适应外壳与可拖动底部导航栏
│   ├── player/       # Anime4K GLSL 着色器管理
│   ├── readers/      # 纯 Dart EPUB 解析与 HTML 正文清洗
│   ├── services/     # M3U8 离线下载、AI 双语字幕、Gist 云同步、更新检测
│   ├── sources/      # 标准视频源 / 网页解析 / 书漫规则 / Emby / WebDAV / 嗅探与 DRM 检测 / 规则仓库
│   └── storage/      # 跨端 SQLite 7 表数据库与本地偏好仓库
└── features/
    ├── discover/     # 发现页与每日新番放送表
    ├── detail/       # 作品详情、同 IP 跨媒介关联与多路播放分发
    ├── player/       # 原生播放器与 Canvas 弹幕层
    ├── comic/        # 条漫 / 日漫 / 双页对开漫画阅读器
    ├── novel/        # 滚动 / 左右分页小说阅读器
    ├── theater/      # 内嵌影院兜底播放页
    ├── sources/      # 源中心与扩展规则仓库商店
    ├── downloads/    # 视频与书漫离线缓存中心
    ├── library/      # 追更库
    └── settings/     # 偏好、凭证、隐私锁与云同步
```

---

## ⚖️ 安全与合规声明

- 本项目**不内置任何影视、动漫、漫画、小说片源及第三方规则仓库地址**，所有数据源均由用户自行添加与管理。
- 严格遵循合规边界：**不绕过、不解密任何商业 DRM**（Widevine / FairPlay / PlayReady / ChinaDRM），**不拦截平台广告**，**不去除平台水印**，**不提供受保护内容离线缓存**。
- 所有用户自行填写的第三方 API Key、私有媒体库凭据、隐私锁哈希及本机 Cookie **仅保存在设备本地**，绝不上传至任何第三方服务器或云同步通道。
