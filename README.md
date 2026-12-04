# OmniVerse（万象枢）

![OmniVerse Hero Banner](assets/branding/hero_cover.jpg)

跨平台 **影视 · 动漫 · 漫画 · 小说** 四合一泛娱乐中枢，面向 iPhone / iPad、Android 与 Windows 提供统一的内容发现、可扩展多源解析、原生增强播放与本地离线体验。

- **支持平台**：iPhone / iPad（未签名 `.ipa`，支持全能签 / 轻松签 / AltStore）、Android（`.apk`）、Windows（免安装 `.zip` 便携包）
- **统一包名 / Bundle ID**：`dev.omniverse.hub`
- **当前版本**：`v0.3.00`（M4 阶段完成）

---

## 下载与软件源

每次推送至 `main` 分支，GitHub Actions 会自动运行静态分析与全量测试，并构建发布四平台安装包：

- **最新 Release 下载页**：<https://github.com/tao1801050815-debug/OmniVerse/releases/tag/latest>
- **全能签 / 轻松签 / AltStore 软件源地址**：
  ```text
  https://github.com/tao1801050815-debug/OmniVerse/releases/download/latest/apps.json
  ```

---

## 核心特性

### 1. 全端自适应与跟手交互
- 纯黑 OLED 视觉底座，手机端配备**可左右跟手拖动的悬浮底部导航栏**（跨项触感反馈 + 松手精准落位），平板与 Windows 桌面端自动切换为悬浮侧栏布局。
- 单页独立背景与保活切换，保障高频切页时的零重影与流畅度。

### 2. 统一元数据与同 IP 跨媒介联动
- 内置 **Bangumi** 零 Key 每日新番放送表、作品详情与同 IP 跨媒介关联（动画 / 漫画 / 轻小说一键互跳）。
- 支持用户在设置页本地配置 **TMDB Read Token**，激活全球影视热榜与聚合检索。
- 本地 SQLite 跨端数据库统一管理追更库、多源绑定与播放/阅读断点。

### 3. 扩展规则仓库与源测速
- **规则仓库商店**：支持订阅多个自定义规则仓库 URL（自动兼容 `index.json` 目录索引与单文件合集 JSON），按需点选安装、比对版本更新与卸载。
- **自定义源与体检**：支持手动添加标准视频接口、单个/批量导入网页解析规则、以及一键延迟测速；播放时自动进行无头嗅探与 DRM 检测分流。

### 4. 原生增强播放器（M4 全量上线）
- **弹弹Play 实时弹幕**：纯 Dart 签名接入与本地 `.xml` 弹幕导入，配备高性能画布三轨防重叠渲染（透明度、字号、显示区域、倍速与进度同步）。
- **Anime4K GLSL 实时超分**：内置 MIT 许可 `效率 / 画质` 两档 mpv 着色器，支持在设置页与播放器内实时切换。
- **AI 实时双语字幕**：支持挂载本地 `.srt` / `.vtt` 外挂字幕并按窗口批量翻译展示双语字幕（自定义兼容 OpenAI 接口）。
- **M3U8 离线缓存中心**：支持明文及标准 AES-128 HLS 多线程分片缓存、断点续传、本地离线播放与空间清理（下载前强制执行 DRM 拦截校验）。

### 5. 多端云同步与本地直读
- **GitHub Gist 多端云同步**：白名单同步追更库、观看/阅读进度、规则仓库列表与基础偏好，自动过滤所有本机 API 凭证与 Cookie。
- **本地漫画与小说直读**：直接打开本地 `.cbz` / `.zip` 漫画（条漫 / 日漫右翻双模式）与 `.txt` / `.md` 小说（自动拆章 + 护眼配色 + 字号调节）。

---

## 三端界面预览

| 手机端 (390×844) | 平板端 (1024×1366) | Windows 桌面端 (1600×900) |
| :---: | :---: | :---: |
| ![Phone](test/goldens/preview_1_phone_discover.png) | ![Tablet](test/goldens/preview_2_tablet_discover.png) | ![Desktop](test/goldens/preview_3_desktop_discover.png) |

---

## 开发路线图

- [x] **M0 ~ M2**：跨端工程底座、OLED 视觉系统、SQLite 7 表架构、Bangumi / TMDB 元数据、标准接口与网页解析引擎、原生播放器与本地漫画/小说阅读器、四平台 CI 发版
- [x] **M3 & 体验打磨**：无头媒体嗅探与 DRM 分流、可左右拖动底部导航栏、扩展规则仓库商店与一键测速、界面文案产品化精简、CI 抗限流加固（官站登录入口暂下架待重构）
- [x] **M4**：弹弹Play 实时弹幕与画布渲染、Anime4K GLSL 实时超分、AI 实时双语字幕、M3U8 离线缓存与下载中心、GitHub Gist 白名单多端云同步
- [ ] **M5（下一阶段）**：在线书漫 JSON 规则引擎与一键换源、网络漫画双页拼合与预加载、EPUB 图文混排阅读器
- [ ] **M6**：Emby / Jellyfin 与 WebDAV / Alist 私有库接入、桌面控制中心与收官打磨

---

## 本地开发与验证

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
```

---

## 安全与合规声明

- 本项目**不内置任何影视/动漫/漫画/小说片源与第三方规则仓库地址**，所有数据源均由用户自行添加与管理。
- 严格遵循合规边界：**不绕过、不解密任何商业 DRM**，**不拦截平台广告**，**不去除平台水印**，**不提供受保护内容离线缓存**。
- 所有用户自行填写的第三方 API Key（TMDB / 弹弹Play / AI 字幕 / Gist Token）、隐私锁哈希及本机 Cookie **仅保存在本机**，绝不随云同步上传。
