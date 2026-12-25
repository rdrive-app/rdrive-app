# RDrive App

RDrive 的 Flutter 移动端（v0.2 持续迭代）。界面与交互沿用 rdrive Web 工作台 / Cloudreve 的设计语言，而不是 Flutter 默认的 Material 3 外观。

## 当前范围

当前包含：

1. **相册**：本机与云端媒体时间线、状态/类型筛选、日期分组、分页加载、多选上传/下载；支持实况照片、图片/视频元数据、内嵌地图与统一玻璃风格查看器。
2. **我的空间**：文件浏览、搜索、上传/下载、离线保存、列表/网格视图、分享、私密空间和外部 App 分享上传。
3. **传输**：包含「传输任务 / 离线缓存」两个分段；仅展示手动上传/下载任务，支持分片续传、暂停/继续/取消、冲突处理与内容去重。
4. **同步中心**：自动备份任务与手动传输隔离；展示后台状态、进度、失败分类、分组重试、远端对账与暂停本批次。
5. **相册备份**：全部媒体或指定相册范围、专属空间或同名文件夹、跨相册 Blob 引用、SHA-256 指纹缓存、Live Photo 显式归组、失败退避与云端缺失检测。
6. **系统后台与网络路由**：Android Workmanager + dataSync 前台服务；iOS BGAppRefresh / BGProcessing；公网/内网双端点、受信任 Wi-Fi、稳定实例标识校验与独立设备同步凭据。
7. **设置与缓存**：完整设置页、网络与服务器配置、同步相册、同步凭据、主题、预览缩略图 200 MB 磁盘 LRU 缓存与清理。

仍待后续：iOS background URLSession 超长上传恢复、同步中心逐任务诊断与引用节点对账、Stacks、时间线搜索、全局地图聚类、重复媒体管理、Memories、共享相册与双向同步。完整设计与分期见 `docs/media-sync-immich-design.md`。

## UI 设计系统

目标：在移动端保持当前 rdrive Web 的排版、配色与 Phosphor 图标风格，避免“一股 Flutter 味”。

```text
lib/theme/rdrive_colors.dart   # 与 Web index.css 对齐的明暗设计令牌（ThemeExtension）
lib/theme/rdrive_theme.dart    # ThemeData：Geist 字体、圆角、去水波纹、过渡动画
lib/theme/rdrive_icons.dart    # Phosphor Regular / Fill 图标常量（不继承 IconData）
lib/widgets/rdrive_ui.dart     # 自定义控件层
```

- **令牌**：primary `#0666EB`（暗色 `#4D8DF7`）、shell `#F1F3F5`（暗色 `#14161A`）、卡片 / 边框 / 分类色全部与 Web 端一致。
- **字体**：Geist 400–700，中文回退 `PingFang SC` / `Noto Sans CJK SC`。
- **图标**：打包 Phosphor 字体（`assets/fonts/phosphor/`，MIT，见同目录 LICENSE）。发布版 `phosphor_flutter` 通过继承 `IconData` 实现，在当前 Flutter 已无法编译，因此自建了 `IconData` 常量层。
- **控件**：`RDriveScaffold` 无默认 AppBar / FilledButton / TextField 外观，统一使用 `RDriveTopBar`、`RDriveCard`、`RDriveButton`、`RDriveTextField`、`RDriveBottomNav`、`RDriveSegment`、`RDriveSwitch`、`RDriveProgressBar`、`RDriveBadge`、`RDriveEmptyState`、`RDriveFileIcon`、`RDriveSheet`、`RDriveDialog`、自绘 Toast。
- **交互**：无 Material 水波纹，按压使用轻微缩放 + 透明度反馈；底部导航为悬浮圆角胶囊，选中项使用 accent 填充；弹层统一为圆角卡片 + 细边框；媒体预览采用半透明高斯模糊 + 高光描边的液态玻璃容器，自动适配明暗主题。

## 目录结构

```text
lib/
  main.dart / app.dart          # 入口与根组件（主题、登录态切换）
  theme/                        # 设计令牌、主题、图标
  utils/formatters.dart         # 字节 / 时间 / 时长格式化
  data/
    models.dart                 # User / Node / UploadSession / TransferTask / OfflineFile
    api_client.dart             # HTTP + Bearer、分片上传、Range 下载、错误映射
    auth_store.dart             # SecureStorage Token + SharedPreferences 会话/主题
    view_preferences.dart       # 文件列表 / 网格视图偏好（SharedPreferences）
    local_database.dart         # sqflite：目录缓存、离线文件、传输任务、相册备份记录
    repositories.dart           # FileRepository / OfflineRepository / PhotoRepository
  state/
    app_controller.dart         # 启动恢复、登录 / 登出、主题、401 处理
    transfer_controller.dart    # 持久化传输队列、分片上传、断点下载、冲突与暂停
  screens/
    login_screen.dart           # 登录 / 首次初始化管理员
    home_shell.dart             # 三个主 Tab + 悬浮底部导航
    files_screen.dart           # 我的空间
    preview_screen.dart         # 图片 / 视频 / 音频 / 文本代码 / 不支持类型
    transfers_screen.dart       # 传输队列 / 离线缓存入口
    offline_screen.dart         # 离线缓存（嵌入传输页）
    photo_backup_screen.dart    # 相册备份
  widgets/
    rdrive_ui.dart              # 自定义设计系统控件
    rdrive_file_icon.dart       # 文件分类、图标、MIME 推断
    rdrive_document_view.dart   # Markdown 渲染与代码语法高亮
    rdrive_sheets.dart          # 设置 / 详情 / 确认 / 输入弹层
```

## 后端对接

默认服务器地址为 `http://127.0.0.1:7331`。真机测试时填写电脑的局域网地址（例如 `http://192.168.1.20:7331`），模拟器按平台填写对应宿主机地址。

认证使用 `Authorization: Bearer <token>`，登录响应 `{ token, expires_at, user }`；Token 保存在系统安全存储（Keychain / Keystore）。所有请求遇到 401 会自动清理会话并回到登录页。

| 能力 | 接口 |
| --- | --- |
| 登录 / 初始化 / 登出 / 当前用户 | `POST /api/v1/auth/login`、`/auth/initialize`、`/auth/logout`、`GET /auth/me` |
| 目录与搜索 | `GET /api/v1/nodes?parent_id=`、`GET /api/v1/nodes?q=` |
| 新建文件夹 / 重命名 / 移入回收站 | `POST /api/v1/nodes/folders`、`PATCH /api/v1/nodes/{id}`、`DELETE /api/v1/nodes/{id}` |
| 分片上传 | `POST /api/v1/uploads` → `PUT /uploads/{id}/parts/{n}` → `POST /uploads/{id}/check` → `POST /uploads/{id}/complete?policy=` |
| 取消上传 | `DELETE /api/v1/uploads/{id}` |
| 内容读取 / 下载 | `GET /api/v1/nodes/{id}/content`（支持 `Range`）与 `/derivatives/{profile}` |

### 上传与续传

- 服务端默认分片 4 MB（`POST /uploads` 返回 `chunk_size` / `part_count`），App 按会话分片读取文件并逐片 PUT，每片完成后把 `session_id` / `uploaded_parts` 写入 SQLite。
- App 重启后对未完成任务重新 `GET /uploads/{id}`：会话仍为 `initialized` 则从本地记录的分片继续；会话过期、不存在或分片校验失败时自动重建会话并从零重传一次；会话已完成则直接标记完成。
- 上传前调用 `check`：有同名冲突时弹出「保留两者 / 覆盖 / 取消」（仅同名目标是文件时允许覆盖）；无冲突直接 `complete?policy=strict`，服务端按 SHA-256 做 Blob 去重（`blob_reused`）。
- 网络异常 / 5xx 自动退避重试 2 次；并发 2 个任务；支持暂停、继续、取消。
- 相册备份上传使用 `autoPolicy=keep_both`，遇到同名文件自动保留两者，不阻塞批量备份。

### 下载与离线

- 目标文件为 `<app support>/offline/<node_id>/<name>`，先写 `.part` 临时文件。
- 断点续传依赖 `Range: bytes=<已下字节>-`：服务端返回 206 则追加写入，返回 200 则从头重写，416 且已完整则直接重命名。
- 下载完成后写入 `offline_files`，「我的空间」行显示云朵对勾，在「传输 → 离线缓存」中可直接打开本地文件预览。
- 目录列表会缓存到 `cached_nodes`：网络请求失败时回退显示已缓存目录，并提示“当前离线”。

## 预览能力

| 类型 | 在线 | 离线 | 说明 |
| --- | --- | --- | --- |
| 图片 | ✓ | ✓ | 双指缩放；HEIC/HEIF/TIFF/BMP 优先请求服务端 `preview_web` 衍生图，失败回退原图 |
| 实况照片 | ✓ | 仅静态图 | Apple Live Photo 与 Android Motion Photo 合并为单个资产展示；点击或长按播放 `motion_preview` 动态片段，支持静音切换，播完自动回到静态封面 |
| 视频 | ✓ | ✓ | `video_player`，自定义播放条、拖动进度；请求携带 Bearer Header |
| 音频 | ✓ | ✓ | 卡片式播放器，播放 / 暂停、进度拖动 |
| Markdown | ✓ | ✓ | 标题、列表、引用、表格等块级渲染；围栏代码块带语法高亮 |
| 代码 | ✓ | ✓ | 按扩展名选择语言，跟随明暗主题高亮，可横向滚动、可选择 |
| 纯文本 / CSV | ✓ | ✓ | 等宽字体、可选择、横向滚动 |
| PDF / Office / 压缩包等 | — | 仅缓存 | 提示离线保存后使用其他应用打开 |

## 相册备份

- 使用 `photo_manager`：进入「相册备份」Tab 后才检测 / 申请权限，不在启动时弹权限框；支持 iOS 受限访问（显示“管理”入口）。
- 首次备份自动在根目录创建或复用 `手机相册` 文件夹。
- 使用 `originFile` 获取原始素材，以原始文件名上传（MIME 自动推断，内容 SHA-256 由服务端去重）。
- iOS Live Photo 通过 `originFileWithSubtype` 同时备份配对 MOV，并保持与照片主文件同基名；服务端媒体层按 Apple Live Photo 规则配对后，列表只展示一条实况照片，不再露出独立 MOV。
- `photo_backup_state` 保存 `asset_id → node_id → backed_up`，网格中已备份素材显示绿色对勾且不可重复选择；“全部备份”会分页读完整个相册并跳过已备份项。
- 可切换是否包含视频；备份期间可切到「传输」查看实时进度。

## 平台配置

- **Android** (`android/app/src/main/AndroidManifest.xml`)：`INTERNET`、`READ_MEDIA_IMAGES`、`READ_MEDIA_VIDEO`、`READ_MEDIA_VISUAL_USER_SELECTED`、旧系统 `READ_EXTERNAL_STORAGE (maxSdkVersion=32)`；`usesCleartextTraffic="true"` 以支持局域网 HTTP。
- **iOS** (`ios/Runner/Info.plist`)：`NSPhotoLibraryUsageDescription`、`NSPhotoLibraryAddUsageDescription`；ATS 允许本地网络与 HTTP（`NSAllowsArbitraryLoads`）。生产环境建议使用 HTTPS 并移除例外。

## 运行与验证

```bash
flutter pub get
flutter run                 # 连接 Android / iOS 设备或模拟器后运行
flutter analyze
flutter test
```

已验证：

- `flutter analyze`：No issues found
- `flutter test`：24 项测试全部通过（含视图偏好、实况照片分组、弹层遮罩关闭、Markdown 渲染、代码高亮及格式化、文件分类、模型解析、登录页校验、底部导航、明暗主题令牌）
- `flutter build bundle`：完整 Dart 编译与字体资源打包通过
- `flutter build apk --debug`：Android Debug APK 构建通过，产物位于 `build/app/outputs/flutter-apk/app-debug.apk`
- Android API 35 模拟器安装并启动验证通过：登录页正常渲染，`MainActivity` 正常处于前台，无 Flutter / Android 崩溃日志

当前已配置 Android SDK 与构建依赖；连接 Android 设备或启动模拟器后可执行 `flutter run`，也可通过 `adb install build/app/outputs/flutter-apk/app-debug.apk` 安装调试包。Android 模拟器访问宿主机上的 rdrive 服务时，服务器地址使用 `http://10.0.2.2:7331`；真机使用电脑的局域网地址。iOS 构建仍需要完整 Xcode 与 CocoaPods 环境。

## 已知限制

- 上传源文件引用本地路径；系统清理缓存或素材被删除后任务会失败并提示重新选择（尚未复制到 App 沙盒）。
- 尚未接入后台下载 / 上传（iOS Background URLSession、Android WorkManager / 前台服务），App 被系统挂起时任务会暂停并在下次登录后续传。
- CSV 目前按等宽纯文本预览，尚未渲染为表格。
- HEIC 原图在 Android 端依赖服务端衍生图；实况动态离线时只保留静态封面，在线时可播放服务端生成的 `motion_preview`。
- 仅支持单账号 + 单服务器绑定。
