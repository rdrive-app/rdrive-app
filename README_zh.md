<p align="center">
  <img src="assets/images/rdrive_logo.png" alt="RDrive" width="112">
</p>

<h1 align="center">RDrive App</h1>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  RDrive 的 Android 优先 Flutter 客户端：相册备份、传输与媒体管理。
</p>

<p align="center">
  <a href="https://github.com/rdrive-app/rdrive-app/actions/workflows/ci.yml"><img src="https://github.com/rdrive-app/rdrive-app/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/rdrive-app/rdrive-app/releases"><img src="https://img.shields.io/github/v/release/rdrive-app/rdrive-app?display_name=tag&sort=semver" alt="Release"></a>
  <a href="https://flutter.dev/"><img src="https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white" alt="Flutter"></a>
  <a href="https://github.com/rdrive-app/rdrive-app/blob/main/pubspec.yaml"><img src="https://img.shields.io/badge/Dart-3.14-0175C2?logo=dart&logoColor=white" alt="Dart"></a>
  <a href="https://github.com/rdrive-app/rdrive"><img src="https://img.shields.io/badge/server-RDrive-6D28D9" alt="RDrive server"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License"></a>
</p>

RDrive App 是 [RDrive](https://github.com/rdrive-app/rdrive) 的 Flutter 移动客户端，以 Android 为主。它连接你自己部署的 RDrive 服务端，共用账号、配额、内容去重、媒体元数据、私密空间和分享接口。App 专注于相册自动备份与媒体管理，服务端管理仍由 RDrive Web 后台完成。

> 服务端项目：[rdrive-app/rdrive](https://github.com/rdrive-app/rdrive)

## 功能特性

| 模块 | 能力 |
| --- | --- |
| 相册 | 本机与云端媒体时间线、备份状态 / 媒体类型筛选、日期分组、分页加载、多选上传与下载、实况照片、图片 / 视频元数据与内嵌地图 |
| 发现 | 按文件名、相机、创作者搜索；时间与位置筛选；Memories；媒体地图聚类；RAW+JPEG / 连拍 Stacks；重复媒体管理 |
| 我的空间 | 目录浏览、搜索、新建文件夹、上传、下载、离线保存、列表 / 网格视图、分享、回收站、历史版本、私密空间与外部 App 分享上传 |
| 传输 | 手动上传 / 下载队列、分片续传、暂停 / 继续 / 取消、冲突处理（保留两者 / 覆盖 / 取消）、内容去重、断点下载与离线缓存 |
| 同步与备份 | 自动备份任务与手动传输隔离；全部媒体或指定相册；云端目录或私密空间作为目标；SHA-256 指纹缓存；实况照片归组；失败退避；云端缺失检测 |
| 后台与网络 | Android WorkManager 周期检查、MediaStore 变化监听、重启恢复、独立 Flutter Engine 与 `dataSync` 前台服务；公网 / 内网双端点、受信任 Wi-Fi 自动切换与独立设备同步凭据 |
| 预览 | 图片双指缩放、实况照片、视频与音频播放、Markdown、代码高亮、纯文本与 CSV，支持在线与离线缓存查看 |
| 账户与设置 | 登录、安全存储中的 Bearer Token、401 自动登出、头像裁剪上传、明暗主题、简体中文 / English、服务器与同步设置、缓存管理与后台保活指引 |
| 界面 | 沿用 RDrive Web 的视觉风格，使用自建控件层、Geist 字体与 Phosphor 图标 |

## 下载

Android arm64 安装包发布在 [GitHub Releases](https://github.com/rdrive-app/rdrive-app/releases)。推送 `v*` 标签会触发发布工作流，先验证项目，再构建 release APK 并附加到 Release：

| 平台 | 发布资源 |
| --- | --- |
| Android arm64 | `rdrive-vX.Y.Z-android-arm64.apk` |

可以通过 `adb install -r rdrive-vX.Y.Z-android-arm64.apk` 安装，或把 APK 复制到手机上安装。

## 快速开始

环境要求：

- Flutter 3.50+，Dart `^3.14.0`
- Android SDK 与 JDK 17
- 一个正在运行的 RDrive 服务端（[rdrive-app/rdrive](https://github.com/rdrive-app/rdrive)）

请先在 RDrive Web 后台创建管理员账号；App 使用该账号登录，不负责初始化服务端。

```bash
git clone https://github.com/rdrive-app/rdrive-app.git
cd rdrive-app
flutter pub get
flutter run
```

## 连接 RDrive

默认服务器地址为 `http://127.0.0.1:2778`。

- **Android 模拟器**：访问宿主机服务使用 `http://10.0.2.2:2778`。
- **真机**：填写电脑的局域网地址，例如 `http://192.168.1.20:2778`。
- **认证**：使用 `Authorization: Bearer <token>`，Token 保存在系统安全存储（Keystore / Keychain）；遇到 401 会自动清理会话并回到登录页。
- **网络路由**：设置 → 网络可配置公网 / 内网双端点、受信任 Wi-Fi 自动切换，以及稳定实例标识校验。
- **语言**：在 设置 → 语言 中切换简体中文与 English。

## 预览能力

| 类型 | 在线 | 离线 | 说明 |
| --- | --- | --- | --- |
| 图片 | ✓ | ✓ | 双指缩放；HEIC/HEIF/TIFF/BMP 优先请求服务端 `preview_web` 衍生图，失败回退原图 |
| 实况照片 | ✓ | 仅静态封面 | Apple Live Photo 与 Android Motion Photo 合并为单个资产展示；点击或长按播放 `motion_preview` 动态片段，支持静音切换，播完自动回到静态封面 |
| 视频 | ✓ | ✓ | 自定义播放控件、拖动进度；请求携带 Bearer Header |
| 音频 | ✓ | ✓ | 卡片式播放器，播放 / 暂停与进度拖动 |
| Markdown | ✓ | ✓ | 标题、列表、引用、表格等块级渲染；围栏代码块带语法高亮 |
| 代码 | ✓ | ✓ | 按扩展名选择语言，跟随明暗主题高亮，可横向滚动、可选择 |
| 纯文本 / CSV | ✓ | ✓ | 等宽字体、可选择、横向滚动 |
| PDF / Office / 压缩包等 | — | 仅缓存 | 离线保存后使用其他 App 打开 |

## 相册备份

- 仅在打开相册备份或开启自动备份时申请相册权限，不在启动时弹权限框。
- 使用 `originFile` 获取原始素材，并保留原文件名上传；MIME 自动推断，内容 SHA-256 由服务端去重。
- 实况照片会保留配对的动态部分；服务端媒体层配对后只展示一条实况照片，不会拆成图片和 MOV 两条。
- `photo_backup_state` 记录 `asset_id → node_id → backed_up`；已备份素材显示绿色对勾并跳过重复选择；“全部备份”会分页读完整个相册。
- 备份条件支持图片、视频、仅 Wi-Fi、仅充电、同步相册范围与云端目标（同步目录或私密空间）；进度可在“传输”中查看。
- Android 端由 WorkManager 约每小时检查一次，相册变化约 30 秒后触发，支持重启恢复，并使用 `dataSync` 前台服务。厂商省电策略仍可能延迟后台任务；设置 → 后台保活 提供各厂商的配置指引。

## 开发与发布

提交前请确保以下检查通过；CI 会在推送到 `main` 以及 Pull Request 时运行 `flutter analyze` 与 `flutter test`：

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

推送 `v*` 标签会触发发布工作流，先复用 CI 验证项目，再执行以下命令构建 arm64 release APK：

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64
```

构建产物会自动附加到对应的 GitHub Release。在分支上手动触发 `workflow_dispatch` 只生成可下载的工作流 artifact，不会创建 Release。

Release 构建默认使用 debug 签名。如需正式发布或支持覆盖升级，请在仓库 Secrets 中配置以下变量，让每次发布使用同一把签名密钥：

| Secret | 用途 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64 编码的 JKS 或 PKCS12 密钥库 |
| `ANDROID_KEYSTORE_PASSWORD` | 密钥库密码 |
| `ANDROID_KEY_ALIAS` | 发布密钥别名 |
| `ANDROID_KEY_PASSWORD` | 发布密钥密码 |

工作流会把密钥库写入 `android/app/rdrive-release.jks`、把配置写入 `android/key.properties`，两者都已被 Git 忽略。本地构建 release 包时，请自行创建 `android/key.properties`，填写 `storePassword`、`keyPassword`、`keyAlias` 与 `storeFile`（相对 `android/app/`）。

## 项目结构

```text
.
├── lib/
│   ├── main.dart / app.dart   # 入口与根组件
│   ├── data/                  # API 客户端、模型、认证、端点配置、SQLite 缓存与仓储
│   ├── l10n/                  # 中英文字符串
│   ├── state/                 # 应用、传输与备份控制器
│   ├── screens/               # 登录、相册、发现、我的空间、传输、同步、私密空间与设置页面
│   ├── services/              # 后台备份、网络路由、媒体缓存 / 元数据、下载与分享
│   ├── theme/                 # 设计令牌、主题与图标
│   ├── utils/                 # 格式化与媒体分组
│   └── widgets/               # 通用控件与媒体展示组件
├── assets/                    # Geist 与 Phosphor 字体、应用 Logo
├── android/                   # Android 工程（主要发布目标）
├── ios/                       # iOS 工程（暂未纳入当前发布流程）
├── test/                      # 单元测试与 Widget 测试
├── pubspec.yaml
└── LICENSE
```

## API

App 与 RDrive Web 客户端使用同一套 HTTP API。所有接口位于 `/api/v1` 下，完整的数据结构与错误包络见 [OpenAPI 规范](https://github.com/rdrive-app/rdrive/blob/main/docs/openapi.yaml)。

| 能力 | 接口 |
| --- | --- |
| 认证 | `POST /auth/login`、`POST /auth/logout`、`GET /auth/me` |
| 文件 | `GET /nodes?parent_id=`、`GET /nodes/search`、`POST /nodes/folders`、`PATCH /nodes/{id}`、`DELETE /nodes/{id}` |
| 分片上传 | `POST /uploads` → `PUT /uploads/{id}/parts/{part_no}` → `POST /uploads/{id}/check` → `POST /uploads/{id}/complete?policy=`；`DELETE /uploads/{id}` |
| 内容读取 | `GET /nodes/{id}/content`（支持 Range）与 `GET /nodes/{id}/derivatives/{profile}` |

## 说明与限制

- 当前以 Android 为主；iOS 工程保留在仓库中，但尚未纳入自动构建与发布流程。
- 每个安装实例只绑定一个账号和一个服务器。
- 后台调度由 Android 控制：周期任务约每小时检查一次，相册变化约 30 秒后触发，厂商省电策略可能延迟备份。手动传输任务在 App 被系统挂起时暂停，并在下次打开 App 后继续。
- App 不管理图床与服务端后台配置，这些功能请在 RDrive Web 中操作。
- CSV 目前按等宽纯文本预览；Android 端的 HEIC 原图依赖服务端衍生图；实况照片离线时只保留静态封面。

## 参与贡献与许可证

欢迎提交 Issue 与 Pull Request。提交前请确保以下检查通过：

```bash
flutter analyze
flutter test
```

本项目采用 [AGPL-3.0](LICENSE) 许可证开源。
