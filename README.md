# OmniVerse（万象枢）

![OmniVerse Hero Banner](assets/branding/hero_cover.jpg)

跨平台 **影视 · 动漫 · 漫画 · 小说** 四合一泛娱乐中枢，基于 Flutter、OLED 纯黑 **Liquid Glass（液态毛玻璃）** 界面、Bangumi / TMDB 双元数据与可扩展多源引擎构建。

- **支持平台**：iPhone / iPad（未签名 `.ipa`，支持全能签 / 轻松签 / AltStore）、Android（`.apk`）、Windows（免安装 `.zip` 便携包）
- **统一包名 / Bundle ID**：`dev.omniverse.hub`
- **当前版本**：`v0.2.00`（M3 阶段完成）

---

## 下载与软件源

每次推送至 `main` 分支，GitHub Actions 会自动运行全量分析与测试，并构建发布最新四平台安装包：

- **最新 Release 下载页**：<https://github.com/tao1801050815-debug/OmniVerse/releases/tag/latest>
- **全能签 / 轻松签 / AltStore 软件源地址**：
  ```text
  https://github.com/tao1801050815-debug/OmniVerse/releases/download/latest/apps.json
  ```

---

## 核心特性

### 1. OLED 液态毛玻璃与全端自适应
- 纯黑 OLED 视觉底座 + 高通透高斯模糊毛玻璃卡片、悬浮胶囊底栏（手机）与悬浮磨砂侧栏（平板 / Windows 桌面）。
- 单页独立背景与 `Offstage` 保活切换，杜绝 iOS Impeller 渲染引擎下的毛玻璃穿透与残影。

### 2. 统一元数据与同 IP 跨媒介联动
- 内置 **Bangumi** 零 Key 每日新番放送表、作品详情与同 IP 跨媒介关联（动画 / 漫画 / 轻小说一键互跳）。
- 支持用户在设置页本地配置 **TMDB Read Token**，激活全球影视热榜与聚合检索。
- 本地 SQLite 跨端数据库统一管理追更库、多源绑定与播放/阅读断点。

### 3. 可扩展多源引擎与无头嗅探
- **标准视频接口源** & **网页解析规则**：支持手动添加接口、单个/批量粘贴 JSON 规则，以及输入订阅 URL 一键拉取导入。
- **无头媒体嗅探 + DRM 自动判定**：明文流与标准 AES-128 HLS 直入原生 `media_kit` 播放器（支持倍速、锐化、断点续播、独立音轨合流与桌面键鼠快捷键）；检测到商业 DRM 或页面受限时，自动无缝降级至**官方影院模式**。

### 4. 官方视频平台本机登录与影院模式
- 内置 **哔哩哔哩 / 腾讯视频 / 爱奇艺** 本机 WebView 登录与追剧同步中心（Windows 端使用独立持久化 `WebView2` 数据目录）。
- 支持只读提取本人追剧/收藏一键加入 OmniVerse 追更库，并在全屏官方影院模式下每 5 秒只读回写播放进度。

### 5. 本地漫画与小说直读
- 支持直接打开本地 `.cbz` / `.zip` 漫画（条漫瀑布流 / 日漫右翻双模式）与 `.txt` / `.md` 小说（自动拆章 + 护眼主题 + 字号调节）。

---

## 三端界面预览

| 手机端 (390×844) | 平板端 (1024×1366) | Windows 桌面端 (1600×900) |
| :---: | :---: | :---: |
| ![Phone](test/goldens/preview_1_phone_discover.png) | ![Tablet](test/goldens/preview_2_tablet_discover.png) | ![Desktop](test/goldens/preview_3_desktop_discover.png) |

---

## 开发路线图

- [x] **M0 ~ M2**：跨端工程底座、OLED 液态毛玻璃 UI、SQLite 7 表架构、Bangumi / TMDB 元数据、标准接口与网页解析引擎、原生播放器与本地漫画/小说阅读器、四平台 CI 发版
- [x] **M3**：无头媒体嗅探与 DRM 分流、全屏官方影院模式、B站 / 腾讯视频 / 爱奇艺本机登录与追剧同步、UI 去第三方品牌化、CI 抗限流加固
- [ ] **M4（下一阶段）**：弹弹Play 实时弹幕、Anime4K GLSL 实时动漫超分、AI 实时双语字幕、M3U8 离线缓存、多端加密云同步
- [ ] **M5**：在线书漫 JSON 规则引擎与一键换源、网络漫画双页拼合与预加载、EPUB 图文混排阅读器
- [ ] **M6**：Emby / Jellyfin 与 WebDAV / Alist 私有库接入、更多官方站点适配与桌面控制中心

---

## 本地开发与验证

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
```

---

## 安全与合规声明

- 本项目**不内置任何影视/动漫/漫画/小说片源与站点规则**，所有数据源均由用户自行添加或通过官方平台本人账号访问。
- 官方平台适配严格遵循合规边界：**不绕过、不解密任何商业 DRM**，**不拦截平台广告**，**不去除平台水印**，**不提供受保护内容下载**。
- 所有官方站点登录 Cookie 及用户自行填写的第三方 API Key（如 TMDB / 弹弹Play）**仅保存在本机**，绝不上传至任何服务器或云同步通道。
