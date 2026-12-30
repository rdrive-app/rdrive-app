<p align="center">
  <img src="assets/images/rdrive_logo.png" alt="rdrive logo" width="112">
</p>

<h1 align="center">RDrive App</h1>

<p align="center">RDrive 的 Flutter 移动客户端，支持文件管理、相册备份、断点传输与离线预览。</p>

<p align="center">
  <a href="https://flutter.dev/"><img src="https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white" alt="Flutter"></a>
  <a href="https://dart.dev/"><img src="https://img.shields.io/badge/Dart-3.14%2B-0175C2?logo=dart&logoColor=white" alt="Dart"></a>
  <a href="https://flutter.dev/multi-platform"><img src="https://img.shields.io/badge/platform-Android%20%7C%20iOS-3DDC84" alt="Platform"></a>
  <a href="./pubspec.yaml"><img src="https://img.shields.io/badge/version-0.2.0-blue" alt="Version"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License"></a>
</p>

RDrive App 是 [rdrive](https://github.com/ThinkerWen/rdrive) 的 Flutter 移动客户端，面向 Android 与 iOS。应用通过 HTTP API 连接 rdrive 服务端，提供文件浏览、相册备份、分片传输、离线缓存与媒体预览能力。

[App 设计与迭代计划](docs/app-design-roadmap.md) · [版本路线图](docs/app-design-roadmap.md#roadmap) · [验收场景](docs/app-design-roadmap.md#acceptance)

## 功能特性

- **相册**：本机与云端媒体时间线、状态 / 类型筛选、日期分组、分页加载、多选上传 / 下载；支持实况照片、图片 / 视频元数据与内嵌地图。
- **发现**：关键词搜索（文件名、相机、创作者等）、时间与位置筛选、Memories、媒体地图聚类、RAW+JPEG / 连拍 Stacks 与重复媒体管理。
- **我的空间**：文件浏览、搜索、上传、下载、离线保存、列表 / 网格视图、分享、私密空间与外部 App 分享上传。
- **传输**：手动上传 / 下载任务队列与离线缓存分段，支持分片续传、暂停 / 继续 / 取消、冲突处理（保留两者 / 覆盖 / 取消）、内容去重与断点下载。
- **同步中心与相册备份**：自动备份任务与手动传输隔离，支持全部媒体或指定相册、云端文件夹 / 私密空间、SHA-256 指纹缓存、Live Photo 归组、失败退避与云端缺失检测。
- **后台与网络路由**：Android 原生 WorkManager（周期检查、MediaStore 变化监听、重启恢复、独立 Flutter Engine 与 dataSync 前台服务）、iOS BGAppRefresh / BGProcessing；支持公网 / 内网双端点、受信任 Wi-Fi 与独立设备同步凭据。
- **媒体预览**：支持图片、实况照片、视频、音频、Markdown、代码与文本的在线 / 离线预览。
- **账户与设置**：登录与首次初始化管理员、Bearer Token 安全存储、401 自动登出、头像裁剪上传、明暗主题、服务器 / 同步配置与缩略图缓存管理。
- **界面与交互**：沿用 rdrive Web 的视觉风格，基于自建控件层、Geist 字体与 Phosphor 图标，适配明暗主题。

## 快速开始

环境要求：Flutter（Dart `^3.14.0`）；Android 需要 Android SDK，iOS 需要 Xcode 与 CocoaPods；同时需要一个可访问的 rdrive 服务端。

```bash
git clone https://github.com/ThinkerWen/rdrive-app.git
cd rdrive-app
flutter pub get
flutter run
```

首次连接时填写 rdrive 服务地址；如果服务端尚未初始化，可以在登录页完成所有者初始化。

## 配置

默认服务器地址为 `http://127.0.0.1:2778`。

- **模拟器**：Android 模拟器访问宿主机服务使用 `http://10.0.2.2:2778`；iOS 模拟器使用 `http://127.0.0.1:2778`。
- **真机**：填写电脑的局域网地址，例如 `http://192.168.1.20:2778`。
- **认证**：使用 `Authorization: Bearer <token>`，Token 保存在系统安全存储（Keychain / Keystore）；所有请求遇到 401 会自动清理会话并回到登录页。
- **网络路由**：设置页可配置公网 / 内网双端点、受信任 Wi-Fi 与稳定实例标识校验。

## 预览能力

| 类型 | 在线 | 离线 | 说明 |
| --- | --- | --- | --- |
| 图片 | ✓ | ✓ | 双指缩放；HEIC/HEIF/TIFF/BMP 优先请求服务端 `preview_web` 衍生图，失败回退原图 |
| 实况照片 | ✓ | 仅静态图 | Apple Live Photo 与 Android Motion Photo 合并为单个资产展示；点击或长按播放 `motion_preview` 动态片段，支持静音切换，播完自动回到静态封面 |
| 视频 | ✓ | ✓ | 自定义播放条、拖动进度；请求携带 Bearer Header |
| 音频 | ✓ | ✓ | 卡片式播放器，播放 / 暂停、进度拖动 |
| Markdown | ✓ | ✓ | 标题、列表、引用、表格等块级渲染；围栏代码块带语法高亮 |
| 代码 | ✓ | ✓ | 按扩展名选择语言，跟随明暗主题高亮，可横向滚动、可选择 |
| 纯文本 / CSV | ✓ | ✓ | 等宽字体、可选择、横向滚动 |
| PDF / Office / 压缩包等 | — | 仅缓存 | 提示离线保存后使用其他应用打开 |

## 相册备份

- 进入「相册备份」后才检测 / 申请相册权限，不在启动时弹权限框；支持 iOS 受限访问（显示“管理”入口）。
- 首次备份自动在根目录创建或复用 `手机相册` 文件夹，也可以选择专属空间或同名文件夹。
- 使用 `originFile` 获取原始素材，以原始文件名上传（MIME 自动推断，内容 SHA-256 由服务端去重）。
- iOS Live Photo 通过 `originFileWithSubtype` 同时备份配对 MOV，并保持与照片主文件同基名；服务端媒体层配对后只展示一条实况照片。
- `photo_backup_state` 记录 `asset_id → node_id → backed_up`，已备份素材显示绿色对勾并跳过重复选择；“全部备份”会分页读完整个相册。
- 可切换是否包含视频、选择同步相册范围；备份期间可切到「传输」查看实时进度。

## 开发与测试

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Android 模拟器访问宿主机上的 rdrive 服务时，服务器地址使用 `http://10.0.2.2:2778`；真机使用电脑的局域网地址。iOS 构建需要完整的 Xcode 与 CocoaPods 环境。

## 项目结构

```text
.
├── lib/
│   ├── main.dart / app.dart   # 入口与根组件
│   ├── data/                  # API、模型、认证、端点配置、SQLite 缓存与仓储
│   ├── state/                 # 应用、传输与备份控制器
│   ├── screens/               # 登录、相册、发现、文件、传输、同步、私密空间与设置页面
│   ├── services/              # 后台备份、网络路由、媒体缓存 / 元数据、下载与分享
│   ├── theme/                 # 设计令牌、主题与图标
│   ├── utils/                 # 格式化与媒体分组
│   └── widgets/               # 通用控件与媒体展示组件
├── assets/
│   ├── fonts/                 # Geist 与 Phosphor 字体及许可
│   └── images/rdrive_logo.png
├── android/
├── ios/
├── test/
├── pubspec.yaml
├── LICENSE
└── README.md
```

## API 文档

完整的 HTTP 接口定义见 [rdrive OpenAPI](https://github.com/ThinkerWen/rdrive/blob/main/docs/openapi.yaml)。应用使用的主要接口如下：

| 能力 | 接口 |
| --- | --- |
| 登录 / 初始化 / 登出 / 当前用户 | `POST /api/v1/auth/login`、`/auth/initialize`、`/auth/logout`、`GET /auth/me` |
| 目录与搜索 | `GET /api/v1/nodes?parent_id=`、`GET /api/v1/nodes?q=` |
| 新建文件夹 / 重命名 / 移入回收站 | `POST /api/v1/nodes/folders`、`PATCH /api/v1/nodes/{id}`、`DELETE /api/v1/nodes/{id}` |
| 分片上传 | `POST /api/v1/uploads` → `PUT /uploads/{id}/parts/{n}` → `POST /uploads/{id}/check` → `POST /uploads/{id}/complete?policy=` |
| 取消上传 | `DELETE /api/v1/uploads/{id}` |
| 内容读取 / 下载 | `GET /api/v1/nodes/{id}/content`（支持 `Range`）与 `/derivatives/{profile}` |

## 说明

- 仅支持单账号 + 单服务器绑定。
- 上传源文件引用本地路径；系统清理缓存或素材被删除后任务会失败并提示重新选择。
- 后台相册同步已接入 Android；手动传输任务在 App 被系统挂起时暂停并在下次打开后续传，iOS 后台上传尚未接入 Background URLSession。
- Android 后台同步受系统调度约束：周期任务约每小时检查一次，相册变化约 30 秒后触发；系统省电策略或厂商后台限制可能延迟执行。
- CSV 目前按等宽纯文本预览；HEIC 原图在 Android 端依赖服务端衍生图，实况动态离线时只保留静态封面。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交前请确保以下检查通过：

```bash
flutter analyze
flutter test
```

## 许可证

本项目采用 [AGPL-3.0](LICENSE) 许可证开源。

