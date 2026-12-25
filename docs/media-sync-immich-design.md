# RDrive 移动端媒体同步与本地图库设计

状态：设计稿 v0.2（Phase 2 持续实施中）  
参考项目：Immich（借鉴产品思路与工程模式，不复制其代码、图标或 Material 视觉资产）  
适用端：RDrive Flutter App（Android / iOS）  
关联后端设计：`rdrive/docs/rdrive-architecture-design.md` 第 11 章

## 1. 结论摘要

RDrive App 的定位调整为 **“本地优先的私有云媒体客户端 + 相册备份器”**：

- **相册同步是 App 的主功能**：负责发现本机照片/视频、按条件自动备份到 RDrive、展示备份状态、浏览本机与云端媒体。
- **云盘是手动工作区**：`我的空间` 只负责手动上传、下载、目录管理和普通文件预览，不再承担自动扫描与备份调度。
- **默认采用单向备份**：手机 → 云端，只有服务端确认提交成功后才标记“已备份”。本地删除默认不删除云端，云端删除也不默认删除本地。
- **Live Photo / Motion Photo 是一个逻辑媒体资产**：由“静态图 + 动态文件”组成一组，任何一部分失败都不能显示为完整已备份。
- **同步引擎独立于 UI 和传输页**：持久化任务、可恢复、幂等、支持条件等待；手动传输和自动备份复用底层分片上传能力，但队列语义分开。
- **网络与同步策略使用可替换策略组件**：指定 Wi-Fi 走内网、其他网络走公网，URL 探测失败可回退或等待；条件不满足时任务进入“等待条件”，不是失败。
- **本机与云端共用一套媒体查看器**：支持双指缩放、双击放大、视频播放、实况长按播放、滑动切换、元数据滚动面板与内嵌地图。

不建议把 Immich 整套“服务器中心化图库”直接搬进 RDrive。RDrive 已经有自己的节点/Blob/媒体资产/设备同步模型，正确做法是保留 RDrive 的领域内核，只在移动端补齐：

1. 移动端扫描与备份编排；
2. 条件驱动的后台任务；
3. 内网/公网端点路由；
4. 本地与云端媒体统一展示；
5. 增量同步所需的少量通用服务端能力。

---

## 2. Immich 值得借鉴的部分与取舍

### 2.1 用户明确提到的能力

| Immich 思路 | RDrive 设计落地 | 说明 |
| --- | --- | --- |
| 后台自动备份 | 持久化 `BackupJob` + Android WorkManager/Foreground Service、iOS BGTask + background URLSession | 系统后台调度不可靠时仍可从本地数据库恢复，不依赖内存队列 |
| 内网/公网 URL 自动切换 | `ServerEndpointProfile` + `NetworkRouter` + 受信任 Wi-Fi 列表 | 连接指定 Wi-Fi 优先探测内网；其他网络走公网；支持健康检查与回退 |
| 备份条件 | `BackupCondition` 责任链：自动开关、照片/视频、充电、Wi-Fi、电量、配额、权限 | 条件不满足显示“等待：仅充电 / 仅 Wi-Fi”，而不是报错 |
| 相册筛选 | 只扫描用户选择的系统相册，支持“全部媒体”或“仅选中的相册” | 本地保存 OS 相册 ID，不上传相册列表给服务端 |
| 同步专属空间 vs 同名文件夹 | 两种目标策略：专属空间、按相册创建同名云端文件夹 | 目标父目录与映射保存在本地；跨相册媒体通过 Blob 复用避免重复存储 |
| 本机媒体备份状态 | 缩略图角标与查看器统一显示：未备份、排队、上传中、已备份、失败、云端缺失 | "已备份" 以服务端 finalize/verify 结果为准 |
| 本机图片视频查看 | 本地/云端统一查看器：缩放、双击、滑动、视频、Live Photo、元数据、地图 | 复用现有 `PreviewScreen` 的播放与液态玻璃视觉，但重构数据源 |
| 地图与 meta | 详情面板分组展示 EXIF/视频参数/位置，内嵌地图卡片；后续支持全局地图聚类 | 后端已有完整 `MediaMetadata`，App 目前未接入 |

### 2.2 其他值得借鉴的 Immich 思路

按优先级排列：

#### P0：会直接影响同步正确性与体验

1. **内容指纹优先于文件名**
   - 使用 SHA-256 + 文件大小判断内容身份，服务器按 Blob 去重。
   - 重装 App、换手机、多个相册中出现同一张图时，仍能识别为同一内容，避免重复上传。

2. **“已备份”是服务端事实，不是本地乐观状态**
   - 只有传入成功、服务端返回节点/媒体资产 ID，且后续对账仍存在时，才展示已备份。
   - 服务端把节点移入回收站后，本地角标要变成“云端缺失/需要重新备份”，不能继续显示云朵对勾。

3. **持久化任务 + 断点续传**
   - 上传会话、分片进度、重试次数、失败原因全部落盘。
   - App 被系统杀死、切网、重启手机后，能从原任务继续，不重新扫描全部照片、不重新传整个视频。

4. **保守的删除语义**
   - 本地删除不自动删云端。
   - 云端移入回收站不自动删本地。
   - 双向删除、镜像删除只能作为后续显式开启的高级策略，默认关闭。

5. **受限相册权限是一等状态**
   - Android 14 / iOS 的“仅允许访问部分照片”要明确显示。
   - 备份范围 = 用户授权的媒体 ∩ 用户选择的相册；不能假装全量扫描成功。

6. **缩略图和查看器使用独立缓存**
   - 缩略图按 `nodeId + profile + version` 缓存到磁盘，有 LRU 上限。
   - 查看大图时优先使用本地原图；云端按需请求 `preview_web`，不在列表阶段下载原文件。

7. **设备独立凭据与撤销**
   - 复用服务端已有的设备配对/设备令牌能力，后台同步使用可撤销的设备凭据，而不是把账号登录令牌长期用于后台任务。
   - Web 端可查看设备最后活跃时间并随时撤销。

#### P1：明显提升图库完成度

8. **资产组 / Stacks**
   - Live Photo 的图像和 MOV 是一个资产组。
   - 后续可将 RAW+JPEG、连拍序列、编辑版本组成 stack，主图展示封面，进入查看器后可切换组内成员。

9. **时间线视图与快速筛选**
   - 按日期分组的虚拟化网格，支持“全部 / 待备份 / 失败 / 已备份 / 仅视频”筛选。
   - 双指捏合调整网格密度（3～5 列），不改变排序。

10. **重复项管理**
    - 提供一个只读的“重复媒体”入口：相同 checksum 或跨设备重复上传的内容，允许合并映射或仅保留一份。
    - 不在后台自动删除用户文件。

11. **全局地图**
    - 在媒体列表按位置筛选，地图上以聚簇点展示带 GPS 的媒体缩略图。
    - 点击聚簇进入该区域时间线；单张媒体详情页也保留内嵌小地图。

12. **同步健康摘要**
    - 显示“上次成功扫描 / 上次完成备份 / 待备份 N / 失败 N / 正在等待的条件”。
    - 失败项按原因聚合，可一键重试或查看单条详情，而不是只给一个失败总数。

13. **本机缓存与智能释放**
    - 查看过的云端缩略图、预览图进入缓存，可设置上限并手动清理。
    - 离线下载仍独立于普通预览缓存，用户能区分“看过”和“主动离线保存”。

14. **备份相册封面/数量/最近备份时间**
    - 相册选择页展示每个系统相册的媒体数、已备份数、待备份数，便于用户判断范围。

#### P2：后续增强，首版不做

15. **Memories / 那年今日**
    - 依赖稳定的拍摄时间和本地时间线，适合在同步基础稳定后增加。

16. **语义搜索 / OCR / 人脸识别**
    - 需要服务端模型、向量索引与隐私策略，成本远高于相册同步。
    - 若未来实现，必须默认关闭、明确授权，并区分“只在本机索引”和“上传索引到服务器”。

17. **共享相册 / 家庭空间**
    - 可以复用 RDrive 的分享与集合能力，但权限、成员和冲突模型需要单独设计，不放进首版备份链路。

18. **双向相册同步**
    - 首版只做单向备份。
    - 后续若需要“云端新增照片也进入手机相册”，需要单独处理相册写权限、重复导入、删除墓碑和冲突副本。

### 2.3 明确不照搬的部分

- 不照搬 Immich 的 Material 3 视觉、布局和图标资产；继续使用 RDrive 的 Geist、Phosphor、设计令牌和液态玻璃风格。
- 不把图库改造成独立服务器图库；RDrive 的媒体资产是默认空间节点树的投影，仍与文件系统语义兼容。
- 不在客户端再造一套媒体解析流水线。服务器的元数据抽取、HEIC/视频派生、Live Photo 配对是权威结果；客户端只做快速预览与离线兜底。
- 不把自动同步绑定在“传输”页的临时列表里；备份任务和手动传输任务必须解耦。

> 许可证提示：Immich 使用 AGPL 系列许可证。这里只借鉴公开产品思路与交互模式，不复制其源码、图片或品牌资源；若后续需要直接复用代码，必须先单独做许可证评估。

---

## 3. 现状审查

### 3.1 App 当前能力

当前 `rdrive-app` 已有：

- `PhotoBackupScreen`：读取系统相册、缩略图网格、多选/全选、图片与视频筛选、Live Photo 图像+MOV 配对上传、本地 `photo_backup_state` 标记。
- `TransferController`：分片上传/断点续传、下载 Range、暂停/继续/取消/重试、同名冲突与 `keep_both` / `overwrite` 策略。
- `PreviewScreen`：云端/离线图片缩放、视频播放、HEIC 派生读取、Live Photo 云端正片播放、Markdown/音频预览、液态玻璃容器。
- `RDriveMediaAsset`：已能解析服务器媒体资产的部分信息（尺寸、Live Photo、处理状态、可用派生）。
- `LocalDatabase`：已缓存目录、离线文件、传输任务和 `photo_backup_state`。

### 3.2 当前主要缺口

| 问题 | 现状 | 影响 |
| --- | --- | --- |
| 备份只存在前台内存队列 | `_backingUp`、`_pending` 等状态在 `State` 内 | App 切后台/被杀后任务丢失，无法真正后台自动备份 |
| 备份目标写死 | 固定 `我的空间 / 手机相册` | 不能选择独立空间或同名文件夹，也不能按相册组织 |
| 扫描范围写死 | 只取 `allAssetsPath`，仅切换是否包含视频 | 不能只同步部分相册，大库扫描和缩略图请求成本高 |
| 备份状态只按 `asset.id` 记录 | 仅 `backed_up` 二值状态 | 无法区分排队、上传中、失败、云端已删除；重装 App 或系统相册 ID 变化时映射易失效 |
| Live Photo 不是原子任务 | 先创建 image task，再创建 motion task，任一失败就取消 image task | 失败边界可接受但缺少显式组状态与云端原子确认；依赖文件名 stem 配对 |
| 无后台调度器 | 无 WorkManager / BGTask / Foreground Service | 无法在充电、连接 Wi-Fi 时自动继续 |
| 无端点路由 | 只有单个 `serverUrl` | 不能在指定 Wi-Fi 切内网、其他网络切公网 |
| 无备份条件链 | 只有“同时备份视频”开关 | 充电、Wi-Fi、电量、配额等条件不可配置 |
| 本机查看器缺失 | 相册页点击缩略图只是选中；`PreviewScreen` 需要 `RDriveNode`/`localPath` | 不能直接放大本机照片、播放本机视频、查看本机 Live Photo |
| 元数据未接入 | App 模型未解析媒体列表里的 `capture_time` / `metadata`，详情面板也未请求 `/nodes/{id}/metadata` | 看不到相机、镜头、曝光、码率、地理位置，也没有地图 |
| 媒体列表无分页 | 后端 `GET /api/v1/media` 当前返回全部 `Items` | 云端相册大库时首屏和内存压力大 |
| 上传去重发生在上传后 | 现有流程先上传全部分片，再调用 `POST /uploads/{id}/check` | 手机重复扫描、重装或跨设备同图时仍会先浪费流量上传 |
| 手动与自动任务混在一起 | `TransferController` 是唯一上传队列 | 后台自动备份会污染传输页；两种任务的调度、重试、UI 语义不同 |

### 3.3 后端已有能力与最小缺口

后端已经具备很好的地基，不需要重写：

- `nodes` / `node_versions` / `blobs` / `media_assets` / `media_metadata` / `media_derivatives`；
- SHA-256 Blob 去重、分片上传、上传会话恢复、内容重复检测、命名冲突策略；
- HEIC 派生、图片缩略图、视频/音频探测、完整 `MediaMetadata`（相机、镜头、曝光、分辨率、码率、GPS 等）；
- Live Photo 按同目录同 stem 配对、Android Motion Photo 内嵌提取；
- `/api/v1/devices` 配对与撤销、`/devices/sync/bootstrap|delta|mutations` 设备同步协议；
- `/api/v1/nodes/{id}/metadata` 完整元数据接口；
- `/api/v1/collections` 相册集合模型。

需要补齐的通用能力（不是“手机专用接口”）：

1. 上传前按 checksum 预检，命中已有 Blob 时直接复用，不再先传完再告诉客户端重复；
2. 媒体列表分页、时间范围、位置范围、类型与相册过滤；
3. 显式的 Live Photo 资产组 finalize，避免只依赖文件名 stem 的竞态；
4. Blob 复用的云端链接/副本节点，支持同一媒体出现在多个同名相册文件夹中而不重复占空间；
5. 设备同步对媒体备份映射的轻量对账（至少能查询远端节点是否仍在回收站外）；
6. `/health` 或 `/capabilities` 增加稳定 `instance_id`，内网/公网切换前校验是同一台服务器，避免把令牌发给错误地址。

---

## 4. 产品信息架构与交互

### 4.1 底部导航建议

App 主功能是媒体同步，Phase 4 落地后提供四个一级入口，低频的离线缓存并入传输页：

| Tab | 职责 |
| --- | --- |
| **相册** | 默认入口。本机/云端媒体时间线、备份状态、查看器、备份入口 |
| **我的空间** | 手动云盘：目录、上传、下载、文件预览；离线下载可作为筛选项或二级入口 |
| **传输** | 手动上传/下载任务与离线缓存两个分段；自动备份有自己的进度抽屉/通知，不混在手动任务中 |
| **发现** | 时间线搜索与筛选、备份健康摘要、Memories、媒体地图、重复媒体、Stacks |

服务器与网络、备份设置、设备管理、外观、缓存等仍通过页面右上角设置入口进入。离线是媒体/文件的一种缓存状态，不是独立业务模块，因此不再占用一级 Tab；「发现」独立承载地图聚类、Stacks、重复项、Memories 与时间线搜索，不与离线混用。

### 4.2 主要页面

#### A. 相册主页

从上到下：

1. 顶栏：标题 `相册`，右侧 `搜索/筛选` 与 `备份设置`。
2. 备份状态卡片：
   - 自动备份开/关状态；
   - 上次备份时间；
   - 待备份数量、失败数量；
   - 当前阻塞原因（例如“等待连接家庭 Wi-Fi”“等待充电”）；
   - 主按钮：`立即备份` / `暂停自动备份`。
3. 范围与筛选：
   - 分段：`本机` / `云端`；
   - 筛选 chips：`全部`、`待备份`、`已备份`、`失败`、`仅视频`、`仅实况`；
   - 可选日期/位置过滤。
4. 日期时间线：
   - 按 `capturedAt`（缺失时 `createdAt`）分组；
   - 虚拟化网格，支持双指捏合调整 3～5 列；
   - 每张缩略图右上角显示小尺寸云状态角标。
5. 交互：
   - **单击打开查看器**；
   - **长按进入多选**；
   - 多选后底部操作条：`立即备份`、`取消`；已备份项不允许重复备份；
   - 下拉刷新：重新扫描当前相册并核对远端状态。

#### B. 备份设置页

分为几个独立卡片，避免全部堆在一个长列表：

1. **自动备份**
   - 自动备份总开关（默认关闭）；
   - 自动备份照片；
   - 自动备份视频；
   - 仅充电时备份；
   - 仅 Wi-Fi 时备份（不含热点/漫游）；
   - 仅在受信任网络/较低电量策略下备份（后续可加）。
2. **同步相册**
   - `全部媒体`；
   - `仅所选相册` → 进入系统相册选择器，显示每个相册总数/已备份/待备份；
   - 后续可增加排除相册，但首版保持“全部 / 仅所选”两种清晰模式。
3. **云端保存方式**
   - `同步专属空间`：所有备份进入 `我的空间 / 相册同步 / <设备名>`；
   - `按相册创建同名文件夹`：在指定云端父目录下，为每个本地相册创建同名文件夹；
   - 自定义专属空间名称与目标父目录（文件夹选择器）。
4. **网络**
   - 内网地址；
   - 公网地址；
   - 受信任 Wi-Fi 列表；
   - 内网探测策略：`仅指定 Wi-Fi` / `Wi-Fi 下自动探测`；
   - `测试连接` 显示当前命中端点、延迟、是否为同一服务器实例。
5. **存储与状态**
   - 服务器已用/配额；
   - 本地缩略图/预览缓存占用；
   - 设备标识与凭据状态；
   - 同步诊断日志入口。

#### C. 同步进度抽屉

从备份状态卡片进入，显示：

- 当前阶段：`扫描中 / 校验中 / 上传中 / 等待条件 / 对账中`；
- 进度：已完成 / 总计 / 字节进度 / 当前文件名；
- 可暂停/继续/取消本次批处理；
- 失败列表按原因聚合：网络、认证、配额、文件不存在、服务器处理失败；
- 不展示每张已备份文件的长期历史（可在诊断页查看最近记录）。

#### D. 设备配对与凭据

- 设置页显示当前设备名称、平台、App 版本、最后同步时间；
- 通过 Web 端生成的一次性配对码，或已登录状态下的“注册本机设备”换取设备凭据；
- 设备凭据存 `flutter_secure_storage`，只授予备份/同步所需 scope；
- Web 端撤销后，后台任务进入 `auth_revoked`，提示重新登录/重新配对，不无限重试。

#### E. 本机/云端查看器

- 与现有 `PreviewScreen` 视觉风格一致，但抽象成 `MediaViewer`：
  - 数据源可以是 `LocalMediaAsset`、`RDriveMediaAsset` 或二者合并视图；
  - 图片：`InteractiveViewer` + 双击 2x/4x 缩放；
  - 视频：`video_player`，点击画面中央播放/暂停，进度条可拖动；
  - Live Photo：移动端用“长按播放动态，松手回到静态图”，不额外占一个文件；
  - 左右滑动切换同日期/同筛选下一条，预加载相邻 1～2 张缩略图/预览；
  - 下滑关闭查看器；
  - 顶栏：文件名/日期、云备份状态、信息按钮、更多菜单；
  - 底部信息面板：可向上拖拽的滚动页，而不是平铺全部 meta。

### 4.3 备份状态图标规范

沿用 RDrive 的 Phosphor 图标与轻量玻璃标签风格：

| 状态 | 图标 | 视觉 | 说明 |
| --- | --- | --- | --- |
| 未备份 | `cloudArrowUp` | 半透明中性色 | 不抢眼；只在筛选/详情中突出 |
| 排队中 | `clock` | muted | 等待条件或等待批次 |
| 上传中 | `cloudArrowUp` | primary，可叠加小进度环 | 只显示在正在上传的项 |
| 已备份 | `cloudCheck` | success 或低饱和 primary | 小云朵常驻缩略图右上角 |
| 上传失败 | `cloudWarning` | destructive | 点击进入重试/详情 |
| 云端缺失 | `cloudSlash` | warning | 服务端媒体被移入回收站或删除 |
| 部分备份 | `cloudWarning` | warning | Live Photo 只有静态图成功、动态文件失败 |

> 图标尺寸建议 14～16dp，放在半透明圆角小胶囊内，避免遮挡缩略图主体。查看器详情页展示文字说明，不让用户只靠颜色判断。

---

## 5. 领域模型与本地数据

### 5.1 身份与不变量

1. **逻辑媒体资产**
   - 本机逻辑键：`deviceId + localAssetId`；
   - 一个逻辑资产可对应 1 个静态文件、1 个动态文件（Live Photo），未来可扩展 RAW/JPEG 或编辑版本；
   - `localAssetId` 只存在客户端，服务端不保存 OS 相册 ID、本地路径或设备文件 URI。

2. **文件内容身份**
   - `sha256 + sizeBytes` 是服务端 Blob 去重依据；
   - 快速扫描先用 `(localAssetId, sizeBytes, modifiedAt)` 判断是否变化；
   - 仅在候选任务需要预检/上传时计算 SHA-256，计算结果缓存。

3. **远端绑定**
   - `localAssetKey ↔ {primaryNodeId, motionNodeId?, mediaAssetId?, checksum, targetParentId, verifiedAt}`；
   - 远端绑定只在服务端确认提交且对账仍有效时标记为 `backedUp`。

4. **Live Photo 原子性**
   - 图像与动态文件必须位于同一云端文件夹、同一配对组；
   - 两者都成功且服务端确认配对后，逻辑资产才算 `backedUp`；
   - 任一失败时状态为 `partial`，保留已上传的文件并允许只重试失败部分，避免重复传静态图。

5. **相册成员关系**
   - 本机相册选择与相册成员关系只存在本地；
   - 一个本地媒体可属于多个选中相册；
   - 云端多文件夹展示优先使用“Blob 复用链接”，不重复上传文件字节，也不把同一媒体重复计入物理存储。

### 5.2 本地 SQLite 表设计

`LocalDatabase` 从 v1 升到 v2，新增以下表（字段为逻辑设计，具体名称实现时可微调）：

| 表 | 关键字段 | 用途 |
| --- | --- | --- |
| `sync_devices` | `device_id`, `server_instance_id`, `name`, `platform`, `credential_cipher`, `scope`, `last_seen_at` | 当前设备身份与设备凭据 |
| `endpoint_profiles` | `id`, `server_instance_id`, `internal_url`, `external_url`, `trusted_wifi_json`, `wifi_mode`, `updated_at` | 内网/公网配置；Wi-Fi 列表只在本地 |
| `backup_settings` | `key`, `value_json`, `updated_at` | 自动备份开关、照片/视频、充电、Wi-Fi、保存模式等 |
| `source_albums` | `album_id`, `display_name`, `asset_count`, `selected`, `last_seen_at` | 系统相册选择与本地映射 |
| `local_media_assets` | `asset_key`, `local_asset_id`, `kind`, `subtype`, `created_at`, `modified_at`, `captured_at`, `width`, `height`, `duration_ms`, `album_ids_json`, `latitude`, `longitude` | 逻辑媒体与本地快速元数据 |
| `local_media_files` | `asset_key`, `role(still/motion)`, `local_path_or_uri`, `size_bytes`, `mime_type`, `modified_at`, `sha256`, `hash_state` | 一个逻辑资产的文件组与哈希缓存 |
| `backup_records` | `asset_key`, `status`, `primary_node_id`, `motion_node_id`, `media_asset_id`, `checksum`, `target_parent_id`, `error_code`, `error_message`, `verified_at` | 本机↔云端权威映射 |
| `backup_jobs` | `job_id`, `asset_key`, `state`, `priority`, `attempt`, `next_retry_at`, `last_error`, `created_at`, `updated_at` | 持久化可恢复任务 |
| `remote_targets` | `source_album_id` / `mode`, `cloud_parent_id`, `cloud_name`, `updated_at` | 本地相册到云端目录的映射 |
| `metadata_cache` | `node_id`, `node_version_id`, `payload_json`, `fetched_at` | 云端完整元数据缓存 |
| `thumbnail_cache` | `cache_key`, `node_id_or_asset_key`, `profile`, `file_path`, `size_bytes`, `last_used_at` | 缩略图/预览磁盘 LRU 索引 |

索引建议：

- `backup_jobs(state, next_retry_at)`、`backup_jobs(asset_key)`；
- `backup_records(status, updated_at)`；
- `local_media_assets(captured_at DESC)`、`local_media_assets(modified_at)`；
- `local_media_files(sha256)`；
- `thumbnail_cache(last_used_at)`。

v1 → v2 迁移策略：

- 保留现有 `photo_backup_state` 数据，能对应到 `node_id` 的记录迁移为 `backup_records` 的已备份项；
- 旧表迁移完成后保留一个版本周期，确认无回滚需求再清理；
- 迁移失败时不清空旧表，记录迁移错误并在下次启动重试，避免丢失备份状态。

### 5.3 状态机

逻辑资产状态：

```text
discovered
  └─ filtered_out（照片/视频开关、相册范围、条件不满足）
  └─ hashing
       └─ checking_remote
            ├─ skipped_remote_exists → backed_up
            ├─ waiting_condition
            ├─ queued
            │    └─ uploading → finalizing → verifying → backed_up
            │         ├─ partial（Live Photo 仅一部分成功）
            │         └─ failed_retryable / failed_permanent
            └─ failed_retryable / failed_permanent
```

关键转换规则：

- `waiting_condition` 不是错误，条件满足时由调度器唤醒回 `queued`；
- `failed_retryable` 按指数退避重试（如 15s、1m、5m、30m、2h），达到上限后等待下次充电/Wi-Fi/手动重试；
- `failed_permanent`（401/403、配额满、源文件不存在、413）不自动循环重试，必须给出可操作提示；
- `backed_up` 在远端对账发现节点被移入回收站或删除时转为 `remote_missing`；
- 本地文件修改后，快速指纹变化，重新进入 `hashing/checking_remote`；旧云端记录不自动覆盖，按“保留新文件、旧文件保留在云端/回收站”的保守策略处理。

---

## 6. 客户端架构与设计模式

### 6.1 分层

```text
Screens / Widgets
  ├─ GalleryScreen / BackupSettingsScreen / MediaViewerScreen
  └─ BackupStatusSheet / MetadataSheet / MapCard
        ↓ 只订阅状态，不直接处理平台/网络
Controllers / State
  ├─ BackupController
  ├─ MediaLibraryController
  └─ NetworkController
        ↓
Application Services
  ├─ BackupEngine（扫描→过滤→预检→上传→提交→对账）
  ├─ MediaLibraryService（本机相册、缩略图、增量扫描）
  ├─ NetworkRouter（端点探测、策略选择、健康状态）
  ├─ MediaViewerService（本地/云端源统一）
  └─ MetadataService（本地快速 EXIF + 云端完整 metadata）
        ↓
Domain / Repositories
  ├─ BackupRepository
  ├─ MediaRepository
  ├─ SettingsRepository
  └─ EndpointProfileRepository
        ↓
Platform / Data Adapters
  ├─ PhotoManagerMediaAdapter（Android MediaStore / iOS PhotoKit）
  ├─ BackgroundSchedulerAdapter
  ├─ NativeHashAdapter / Dart Isolate 哈希
  ├─ ApiClient + UploadTransport（复用现有分片上传）
  ├─ LocalDatabase（sqflite）
  └─ Map / File Picker / Secure Storage
```

### 6.2 设计模式落地

| 模式 | 使用位置 | 目的 |
| --- | --- | --- |
| Strategy 策略 | `NetworkRouteStrategy`、`BackupDestinationStrategy`、`MetadataSourceStrategy` | 替换内网/公网切换、专属空间/同名文件夹、本地/云端元数据来源，不写 if/else 堆 |
| Chain of Responsibility 责任链 | `BackupCondition`：Permission → MediaType → Album → Charging → Network → Quota | 每个条件返回 `allow` 或 `blocked(reason)`，UI 可直接展示首个阻塞原因 |
| State Machine 状态机 | `BackupJobStateMachine`、资产状态转换 | 禁止 UI 随意改状态；所有转换可测试、可恢复 |
| Adapter 适配器 | `MediaLibraryAdapter`、`BackgroundScheduler`、`NativeHasher` | 隔离 Android/iOS 平台差异，测试可注入 Fake |
| Repository 仓库 | `BackupRepository`、`EndpointProfileRepository` | SQLite/SharedPreferences/Network 细节不进入业务逻辑 |
| Facade 外观 | `UploadTransport` / `TransferFacade` | 手动上传、下载和自动备份共用分片协议，但上层调度隔离 |
| Command / Unit of Work | `BackupAssetGroupCommand` | 把静态图+动态文件作为一次原子业务命令提交，失败可回滚/重试 |
| Observer / Stream | 相册变化、网络变化、任务状态 | UI 自动响应，不在页面里轮询数据库 |

### 6.3 与现有 `TransferController` 的关系

不建议把自动备份继续塞进现有 `TransferController`。建议拆成：

```text
TransferController（保留）
  └─ ManualTransferQueue：用户手动上传/下载/离线缓存

BackupEngine（新增）
  └─ BackupJobQueue：相册扫描、条件等待、自动备份、对账

二者共同依赖：
  UploadTransport
    ├─ initializeUpload / uploadPart / checkUpload / completeUpload
    ├─ 恢复 upload session
    ├─ 分片并行/暂停/取消
    └─ 端点切换时沿用同一 session，不重新开始
```

这样：

- `传输` 页只显示用户手动任务，不被数百个自动备份任务淹没；
- 后台自动备份可以使用独立的并发与重试策略；
- 未来桌面同步、CLI 同步也能复用 `UploadTransport`。

### 6.4 建议模块目录

保持当前 `lib/` 分层风格，新增目录不要做成大而全的框架：

```text
lib/
  data/
    backup_repository.dart
    endpoint_profile_store.dart
    media_cache_store.dart
    media_models.dart
  services/
    backup_engine.dart
    backup_condition_chain.dart
    network_router.dart
    media_library_service.dart
    background_scheduler.dart
    metadata_service.dart
  state/
    backup_controller.dart
    network_controller.dart
  screens/
    gallery_screen.dart
    media_viewer_screen.dart
    backup_settings_screen.dart
    sync_diagnostics_screen.dart
  widgets/
    backup_status_badge.dart
    media_grid_tile.dart
    media_metadata_sheet.dart
    map_card.dart
```

---

## 7. 同步引擎详细设计

### 7.1 扫描阶段

1. 检查相册权限与“受限访问”状态；
2. 读取本地 `backup_settings` 与 `source_albums`；
3. 使用平台增量查询：
   - Android：MediaStore 按 `DATE_MODIFIED` / `DATE_ADDED` 过滤；
   - iOS：PhotoKit `PHFetchOptions` 的 `modificationDate` 过滤；
   - 首次扫描或数据变化较大时回退分页全量扫描；
4. 每个系统相册只产生逻辑资产列表，不在这里计算 SHA-256、不下载缩略图、不发网络请求；
5. 将资产元数据 upsert 到 `local_media_assets`，更新 `source_albums` 计数；
6. 若系统相册被删除或 ID 失效：标记对应 `source_albums.last_seen_at` 并提示用户重新确认，不自动删除云端文件夹或云端文件。

扫描的批处理大小建议 200～500，事务批量写入；扫描期间不阻塞相册页滚动。

### 7.2 条件链与备份资格

每个候选资产进入责任链，返回：

```text
EligibilityDecision {
  allowed: bool,
  reasonCode: none | auto_disabled | photos_disabled | videos_disabled |
               album_not_selected | not_charging | not_wifi | quota_exceeded |
               permission_limited | server_unreachable | auth_revoked,
  detail?: string
}
```

条件优先级建议：

1. 自动备份总开关；
2. 权限与受限访问；
3. 照片/视频开关；
4. 相册选择范围；
5. 充电条件（后台任务）；
6. 网络类型与端点可用性；
7. 服务端配额预检。

手动“立即备份”默认忽略“仅充电”和“仅 Wi-Fi”限制（除非用户明确勾选“本次也遵守 Wi-Fi 条件”），并在点击前展示当前网络类型与预计流量提示。

### 7.3 指纹与哈希策略

移动端不要一开始为整个图库计算全量 SHA-256：

1. 先比较 `(localAssetId, sizeBytes, modifiedAt)` 与本地记录；
2. 未变化且 `backup_records.status == backed_up` 的资产直接跳过；
3. 需要备份/对账不确定的资产再计算 SHA-256；
4. 哈希在独立 Isolate/原生流式实现中执行，视频不一次性读入内存；
5. 哈希缓存写入 `local_media_files.sha256`，后续仅当文件大小或修改时间变化才重算；
6. 如需极限省电：大视频的哈希任务可推迟到充电/受信任 Wi-Fi 条件满足再执行，但“正在上传”前必须完成哈希。

### 7.4 远端预检与秒传

为了兼容现有上传协议，同时解决“先传完再查重”的浪费，设计一个通用预检能力：

```text
POST /api/v1/uploads/plan
{
  "checksum_sha256": "...",
  "size_bytes": 12345678,
  "mime_type": "image/heic",
  "name": "IMG_0001.HEIC",
  "parent_id": "target-folder-id",
  "group_hint": { "kind": "live_photo", "role": "still" }
}
```

响应二选一：

```json
{
  "mode": "reuse",
  "node": { "...": "已创建或复用的目标节点" },
  "media_asset": { "...": "服务端媒体投影" }
}
```

或：

```json
{
  "mode": "upload",
  "upload_session": { "...": "现有 UploadSession" }
}
```

客户端流程：

- `reuse`：不传字节，直接记录成功；若目标目录已有同内容同节点，返回既有结果（幂等）；
- `upload`：使用返回的 session 走现有分片断点续传；
- 服务端必须在同一事务中检查 Blob 是否存在、配额、目标目录权限和幂等键，并写媒体资产投影；
- 预检只需同一 owner 范围内查询 checksum，不返回其他用户数据。

### 7.5 上传执行

1. 规划阶段为每个逻辑资产生成一个 `BackupAssetGroupCommand`：
   - 静态图；
   - 动态文件（若为 Live Photo / Motion Photo）；
   - 可选后续 RAW/编辑版本。
2. 同一资产组内文件上传到同一个目标文件夹；
3. 动态文件命名保持与静态图同 stem（例如 `IMG_0001.HEIC` + `IMG_0001.MOV`），并附带 `group_id`；
4. 服务端 finalize：
   - 若支持显式 `group_id`，按 group 原子绑定；
   - 旧版本服务端可降级按同目录同 stem 配对；
5. 只有组内全部文件 `verified` 才写 `backed_up`；否则写 `partial`，记录失败 role；
6. 并发策略：
   - Wi-Fi：图片 2～3 并发，视频 1 个大文件并发，避免占满路由器/服务器；
   - 蜂窝：默认关闭自动上传；若用户明确允许，降到 1 并发并限制单次批处理字节数；
   - 服务端返回 429/503 时使用 `Retry-After` 与抖动退避。

### 7.6 断网、切网与进程恢复

- 上传 session 保存在服务端，客户端在 `backup_jobs`/`backup_records` 保存 `sessionId` 和已上传分片；
- Wi-Fi → 公网切换时，先更新网络路由，再继续同一 session；
- 若新端点返回 404/410，才视为 session 过期并重新初始化；
- App 被杀死后，下次启动读取未完成任务：
  - 有 session：查询 session 状态并继续上传缺少分片；
  - session 已完成：直接向服务端核对节点并补写 `backup_records`；
  - 无 session：重新预检，命中复用则秒传。

### 7.7 对账与远端变化

使用现有 `/devices/sync/delta` 或专用媒体 manifest 对账：

- 若 `backup_records.primary_node_id` 已在服务端移入回收站或删除：
  - 状态改为 `remote_missing`；
  - UI 显示“云端缺失”，提供“重新备份”；
  - 不自动在本机删除任何内容。
- 若用户在 Web 端移动了备份文件夹中的节点：
  - 映射仍保留 nodeId；
  - 不自动把它移回原目录，只更新远端位置缓存，避免和用户手工整理冲突。
- 若用户在云端重命名文件：
  - 以 nodeId 为准，不因文件名变化重新上传；
  - 本机显示名称仍用本机文件名，详情面板可显示云端名称。
- 若本地文件被编辑/替换：
  - 快速指纹变化 → 重新哈希 → 新 checksum；
  - 默认以新文件创建新节点（不覆盖旧备份），旧文件保留；
  - 后续可增加“托管备份覆盖旧版本”高级选项。

### 7.8 平台后台调度

定义统一接口：

```text
BackgroundScheduler {
  schedulePeriodic(reason, constraints)
  scheduleExpedited(reason)
  registerWorkCallback(callback)
  cancel(reason)
  currentConstraints()
}
```

Android：

- 使用 WorkManager + Constraints（`requiresCharging`、`requiredNetworkType=UNMETERED`）；
- 长批次/大视频上传时启动 Foreground Service（`dataSync` 类型）并显示可暂停通知；
- Android 13+ 请求通知权限；Android 14+ 检查前台服务类型声明；
- 应用前台时可用 ContentObserver/周期检查加速新照片发现；应用被杀死时依靠 WorkManager 周期/触发任务，不承诺秒级响应。

iOS：

- 使用 `BGAppRefreshTask` / `BGProcessingTask` 做扫描与任务规划；
- 大文件字节上传使用 `URLSession` background transfer，尽量让系统在 App 挂起后继续；
- 接受系统调度不确定性：首次大规模备份明确提示用户保持 App 在前台/充电，不承诺“锁屏后必定持续跑满”；
- App 恢复前台时立即做一次增量扫描与任务恢复。

触发源统一为：

- App 启动/恢复前台；
- 相册库变化（前台或前台服务期间）；
- 网络类型/端点变化；
- 充电状态变化；
- 系统后台任务唤醒；
- 用户手动点击“立即备份”或“重试”。

---

## 8. 网络环境检查与端点路由

### 8.1 配置模型

```text
EndpointProfile {
  serverInstanceId: string
  internalUrl: string?       // 例如 http://192.168.1.20:7331
  externalUrl: string        // 例如 https://drive.example.com
  trustedWifiSsids: string[] // 仅本地保存
  wifiMode: trustedOnly | probeOnAnyWifi
  allowExternalFallback: bool
  probeTimeoutMs: 2000
}
```

同一个 `EndpointProfile` 的内网与公网地址必须指向同一个 RDrive 实例。`GET /api/v1/health` 或 `/capabilities` 应返回稳定 `instance_id`，路由切换前核对；不一致则不发送登录令牌/设备凭据。

### 8.2 选择算法

在每次新任务批次开始、网络变化、App 恢复前台时执行：

```text
1. 读取当前网络状态（无网络 / Wi-Fi / 蜂窝 / 其他）
2. 无网络 → 返回 offline，等待网络回调
3. 若 Wi-Fi 已连接且能读取 SSID：
   a. SSID ∈ trustedWifiSsids → 用短超时探测 internalUrl
      - 成功且 instance_id 一致 → 选择 internal
      - 失败：
          allowExternalFallback=true → 探测 externalUrl
          否则 → waiting_for_internal_network
   b. SSID ∉ trustedWifiSsids → 直接按公网策略选择 externalUrl
4. 若 Wi-Fi 已连接但无法读取 SSID（权限不足/系统限制）：
   - wifiMode=trustedOnly → 视为非受信任，使用 externalUrl（并提示可开启“任意 Wi-Fi 探测内网”）
   - wifiMode=probeOnAnyWifi → 先短超时探测 internalUrl，失败再 externalUrl
5. 蜂窝/其他网络 → 选择 externalUrl；若“仅 Wi-Fi 备份”启用 → 返回 waiting_for_wifi
6. 探测结果缓存 30～60 秒；并发探测合并为 single-flight
```

### 8.3 关键细节

- **健康检查**：`GET /api/v1/health`，超时 2 秒，失败最多重试 1 次；登录态下可再检查 `/capabilities`。
- **避免抖动**：端点选择有 30 秒缓存和单飞锁；一次批次开始后不因瞬时探测失败立刻切网。
- **上传过程中切网**：当前请求失败后，重新探测新端点，但保留 `uploadSessionId` 和已上传分片，继续传输。
- **保存密码/令牌**：只保存在 `flutter_secure_storage`；绝不把令牌拼进 URL、日志、通知或分享文本。
- **外部地址强制 HTTPS**：公网地址只接受 `https://`；内网可允许明文 HTTP，但只在明确配置的内网地址且用户确认风险时使用。
- **Wi-Fi SSID 权限现实限制**：
  - Android 读取 SSID 可能需要定位/附近 Wi-Fi 权限，且系统可能对无权限应用返回 `<unknown ssid>`；
  - iOS 读取当前 SSID 也受定位权限/系统策略限制；
  - 因此必须提供“任意 Wi-Fi 下自动探测内网”的降级模式，不把读取 SSID 失败当作致命错误。
- **隐私**：SSID 列表只存本机，不上传服务器、不写入同步日志；网络诊断页只显示「受信任 Wi-Fi」/「其他 Wi-Fi」/「蜂窝」分类。

### 8.4 网络失败的用户反馈

| 状态 | 文案示例 | 行为 |
| --- | --- | --- |
| 无网络 | `等待网络连接` | 等待系统回调 |
| 未连接受信任 Wi-Fi | `等待连接家庭 Wi-Fi` | 不自动使用内网 |
| 内网不可达且不允许回退 | `内网暂时不可达，等待恢复` | 可点“改用公网” |
| 公网不可达 | `无法连接服务器，请检查地址或网络` | 指数退避 + 设置入口 |
| 实例不匹配 | `内网地址不是当前服务器的同一实例` | 拒绝发送凭据，要求检查配置 |

---

## 9. 同步相册选择与云端保存策略

### 9.1 源相册筛选

两种互斥模式，避免“全选 + 排除”造成用户误解：

1. **全部媒体**：使用系统 `all` 集合，按照片/视频开关筛选；
2. **仅所选相册**：列出系统相册（不含伪“最近项目”重复项可做合并），用户勾选需要自动扫描的相册。

细节：

- 每个相册项显示：名称、媒体总数、已备份数、待备份数、最近修改时间；
- 同一个媒体存在于多个选中相册时，只生成一个逻辑备份资产；上传一次到主目标目录；
- “仅所选相册”下取消某相册：不删除此前已经备份到云端的文件，只停止后续扫描；
- 系统相册 ID 不稳定时，以 `albumId + displayName` 共同匹配；匹配不到时提示用户重新确认，不静默切换范围。

### 9.2 云端保存方式

定义 `BackupDestinationStrategy` 两个实现：

#### 模式 A：同步专属空间 `dedicatedSpace`

云端目标：

```text
我的空间 / <自定义同步目录> / <设备名> /
```

推荐默认：

```text
我的空间 / 相册同步 / <设备名> /
```

- 所有选中相册的文件直接进入该设备的专属目录；
- 避免不同手机同名文件互相覆盖，也方便整台手机一起迁移/清理；
- 可在设置中自定义同步目录名，但修改名称只影响后续新目标，不自动移动已备份文件；
- 同一设备重复同步通过 checksum 与本地映射跳过。

#### 模式 B：同名文件夹 `mirrorAlbumFolders`

云端目标：

```text
<选择的目标父目录> / <本地相册名> /
```

推荐默认父目录：`我的空间`。

- 为每个被选中的本地相册确保一个同名云端文件夹；
- 若本地相册名与云端已有文件同名：
  - 若是文件夹：直接复用并绑定；
  - 若是文件或权限不允许：创建 `相册名 (2)` 并记住映射；
- 若本地相册名被修改：
  - 不自动重命名云端文件夹，保留原映射，避免破坏用户已有整理；
  - 设置中提供“同步相册名称到云端”的显式操作（后续可加）；
- 若一个媒体同时在多个选中相册：
  - 首选方案：服务端支持同一 Blob/节点版本创建多个逻辑节点链接（reflink），各相册文件夹都能看到它，不重复传字节，不计重复物理存储；
  - 在服务端 reflink 完成前，首版可退化为“只保存到主相册文件夹 + 在详情中列出所属相册”，禁止重复上传字节。

### 9.3 目标解析与本地映射

根据 RDrive 既有架构约束，**服务端不保存 Android/iOS 相册 ID 和本地路径**。因此：

```text
本地表 remote_targets
  source_album_id → { cloud_parent_id, cloud_name, mode, updated_at }
```

- 首次备份时，客户端通过现有 `POST /api/v1/nodes/folders` 查找或创建目标目录；
- 目录创建使用幂等语义，避免并发重复创建；
- 之后每次上传只发送 `parent_id`；
- App 重装后若丢失本地映射，可根据专属空间/同名文件夹配置重新解析，再通过 checksum 预检找回已有 Blob，不重复上传。

### 9.4 默认值

- 自动备份：**默认关闭**，首次开启必须明确确认；
- 自动备份照片：默认开启；
- 自动备份视频：默认开启，但蜂窝网络下不自动上传；
- 仅充电时备份：默认关闭（用户可在首次设置向导中开启）；
- 仅 Wi-Fi 时备份：默认开启；
- 保存方式：默认 `同步专属空间`；
- 同名文件夹模式的目标父目录：默认 `我的空间`。

---

## 10. 本机/云端查看器与元数据

### 10.1 时间线缩略图

- **本机**：使用 `photo_manager` 的缩略图接口；按 `AssetEntity.id` 做内存/磁盘缓存；滚动时预取相邻页。
- **云端**：优先使用服务端 `thumb_md`；点击/放大时加载 `preview_web`；原文件仅在下载或支持原图查看时按需加载。
- **统一网格项模型**：

```text
MediaGridItem {
  assetKey / remoteNodeId
  source: local | cloud
  kind: photo | video
  isLivePhoto
  capturedAt
  thumbnailProvider
  backupStatus
}
```

- 日期分组头使用拍摄时间；无拍摄时间使用文件创建时间，并标记“创建时间”。
- 默认按时间倒序；后续可加“最近备份优先”筛选。

### 10.2 本机查看器

本机查看器不依赖已登录服务器，离线可用：

1. 打开缩略图时直接传入 `LocalMediaAsset`（包含 still/motion 文件 URI），不伪造 `RDriveNode`；
2. 图片：
   - 初始 `BoxFit.contain`；
   - 双指缩放 1x～5x；
   - 双击在 1x 与 2.5x 间切换；
   - 双击位置作为缩放中心，不强行回到中心；
3. 视频：
   - 本地文件直接 `VideoPlayerController.file`；
   - 点击屏幕中央播放/暂停；底部进度条可拖动；
   - 进入查看器后可自动播放或点击播放（建议默认不自动播，尊重用户流量/电量）；
4. Live Photo：
   - 展示静态图，右上角有实况标识；
   - 长按画面播放动态片段（本地优先使用系统导出的 motion 文件）；
   - 松手停止并回到静态图；
   - 如果本机只有静态图，仍展示为普通图片并提示无动态片段；
5. 左右滑动切换相邻项，预加载下一项缩略图；
6. 顶部云状态图标：待备份/上传中/已备份/失败/云端缺失；可点击触发详情或重试；
7. 底部上拉详情面板，不把 meta 直接平铺遮住图片。

### 10.3 元数据展示

采用滚动式底部面板，结构参考现有 `showNodeDetailsSheet`，但分组：

1. **概览**：文件名、类型、大小、拍摄时间、分辨率、时长、云端路径、备份状态；
2. **设备与创作**：相机品牌/型号、镜头、创作者、版权、软件；
3. **拍摄参数**：快门、光圈、ISO、焦距、等效焦距、曝光补偿、闪光灯、测光、白平衡；
4. **视频/音频参数**：容器格式、视频编码、音频编码、码率、帧率、采样率、声道；
5. **位置**：经纬度、海拔、ISO6709、内嵌地图卡片、`打开系统地图`；
6. **文件与同步**：原文件大小、云端节点 ID、checksum（可复制）、上传时间。

数据来源策略：

- 云端已上传媒体：优先 `GET /api/v1/nodes/{id}/metadata`，按 `node_version_id` 缓存；
- 本机未上传/正在查看：先用 `AssetEntity` 可获得的快速信息（尺寸、时长、创建时间、经纬度），可选调用平台 EXIF/媒体探测适配器读取更多字段；
- 上传完成后以服务端元数据为准合并/替换本机估算值；
- 解析失败或 `unsupported` 不阻塞预览，只显示“该格式暂不支持完整元数据”。

### 10.4 地图

首版：

- 详情面板中显示一个内嵌小地图卡片；
- 只有用户打开详情且媒体有经纬度时才初始化地图，避免列表滚动时为每张图加载瓦片；
- 地图支持单指平移、双指缩放；不抢占整个查看器手势；
- 必须保留地图数据源要求的 attribution（署名），不要像网页端遗留问题那样被隐去；
- 提供“在系统地图打开”按钮。

后续：

- 全局地图：按 `bbox` 查询带位置媒体并聚合；
- 隐私提示：加载第三方地图瓦片会把大致位置/瓦片请求暴露给地图服务商，未来可提供代理瓦片或自托管地图源。

---

## 11. 服务端 API 与数据能力设计

### 11.1 设计原则

- 所有新增能力都是通用传输/同步/媒体能力，不出现“Android 相册专用表”；
- 复用现有节点、版本、Blob、上传会话、媒体资产、回收站、配额；
- 设备同步继续遵守既有架构：
  - 服务端只保存设备、云端目录/集合、同步游标与远端媒体资产；
  - OS 相册 ID、本地路径、受信任 Wi-Fi SSID 只保存在客户端；
- 所有上传/finalize 接口必须支持幂等键，重复请求不重复创建资产。

### 11.2 现有接口复用

| 接口 | 用途 |
| --- | --- |
| `GET /api/v1/health` / `capabilities` | 端点健康检查与能力协商；建议增加 `instance_id`、`sync_protocol_version` |
| `POST /api/v1/auth/login` | 首次登录；后台使用设备凭据 |
| `GET /api/v1/auth/me` | 配额与账户信息 |
| `POST /api/v1/nodes/folders` | 创建专属空间/同名文件夹 |
| `POST /api/v1/uploads...` | 分片上传、断点续传、完成上传 |
| `POST /api/v1/uploads/{id}/check` | 现有上传后冲突检查，保留兼容 |
| `GET /api/v1/media?kind=` | 云端媒体列表；需补分页与过滤 |
| `GET /api/v1/nodes/{id}/metadata` | 完整媒体元数据 |
| `GET /api/v1/nodes/{id}/derivatives/{profile}` | 缩略图/预览/动态派生 |
| `/api/v1/devices/pairing-codes`、`/devices/pair`、`/devices/{id}` | 设备配对、撤销 |
| `/api/v1/devices/sync/bootstrap`、`/delta`、`/mutations` | 设备同步与远端变更对账 |

### 11.3 新增/增强接口

#### 1. 上传预检（通用，优先）

`POST /api/v1/uploads/plan`

用途：上传前按 checksum 判断能否秒传；支持目标目录与 Live Photo group hint。  
幂等：请求头 `Idempotency-Key`，相同 key 返回相同结果。  
响应：

- `mode: "reuse"`：Blob 已存在，服务端创建/复用目标节点，返回 `node`、`media_asset`；
- `mode: "upload"`：返回 `upload_session`（可复用现有会话结构）。

服务端需要确认：

- 配额按最终节点/版本计算；
- 不同父目录的相同内容复用同一个 Blob，但节点和媒体资产仍是各自唯一的；
- 回收站中的节点不复用，必须新建；
- checksum 命中但大小不一致时拒绝复用，返回 `409 checksum_mismatch`。

#### 2. Live Photo / 资产组完成（通用扩展）

现有 `POST /api/v1/uploads/{id}/complete` 可向后兼容扩展，或新增：

`POST /api/v1/media/asset-groups/complete`

```json
{
  "group_kind": "live_photo",
  "primary_upload_id": "upl_...",
  "motion_upload_id": "upl_...",
  "parent_id": "folder-node-id",
  "conflict_policy": "keep_both",
  "idempotency_key": "uuid"
}
```

行为：

- 两个 upload session 都校验通过后，事务内创建两个节点、一个 `media_assets` 组（primary_file_id + motion_node_id + subtype=live_photo）；
- 任一部分失败则整组不进入 `ready`，返回可重试错误；
- 不依赖文件名 stem 做最终配对；文件命名仍保持同 stem，供旧版本服务端/Web 预览兼容。

#### 3. Blob 复用链接（支持同名文件夹多相册场景）

`POST /api/v1/nodes/link`

```json
{
  "source_node_id": "node_...",
  "target_parent_id": "folder_...",
  "name": "IMG_0001.HEIC",
  "idempotency_key": "uuid"
}
```

- 创建新的逻辑节点/版本引用同一 Blob，不复制对象存储字节；
- 受目标目录写权限、配额策略和命名冲突约束；
- 若后续产品决定“跨相册媒体只保留一份物理副本”，这是不重复占空间同时保持文件夹完整的最佳方案。

#### 4. 媒体列表分页与过滤（必须）

增强 `GET /api/v1/media`：

```text
GET /api/v1/media?
  kind=photo|video|music&
  cursor=<opaque>&
  limit=100&
  from=2024-01-01T00:00:00Z&
  to=2025-01-01T00:00:00Z&
  has_location=true&
  bbox=minLon,minLat,maxLon,maxLat&
  album_id=<collection-id>
```

响应：

```json
{
  "items": [],
  "next_cursor": null,
  "has_more": false
}
```

兼容旧客户端：未传 `cursor/limit` 时保持当前行为（短期限），新 App 始终传分页参数。

#### 5. 远端媒体对账

优先复用 `/api/v1/devices/sync/delta`。若通用节点 delta 对媒体备份过重，可增加轻量投影：

`GET /api/v1/devices/media/changes?after=<cursor>&limit=...`

只返回备份相关的远端媒体事件：

```json
{
  "cursor": 1234,
  "has_more": false,
  "changes": [
    {
      "node_id": "node_...",
      "media_asset_id": "media_...",
      "operation": "upsert | trash | delete | restore",
      "version": 3,
      "changed_at": "..."
    }
  ]
}
```

不返回本地相册 ID 或本地路径。

#### 6. 设备自助注册（建议）

现有配对码适合 Web 端主动配对。App 已登录时，可增加：

`POST /api/v1/devices/register`

- 使用当前用户访问令牌；
- 请求设备名称、平台、App 版本；
- 返回 `device_id` 与受限于 `sync:media:write` / `sync:read` 的设备凭据；
- Web 设备列表可查看并撤销；
- 后续后台同步只用设备凭据，不长期携带用户登录令牌。

### 11.4 服务端能力协商

`GET /api/v1/capabilities` 增加：

```json
{
  "instance_id": "srv_...",
  "sync_protocol_version": 1,
  "features": {
    "upload_plan": true,
    "media_asset_groups": true,
    "node_links": true,
    "media_pagination": true,
    "device_register": true,
    "live_photo_grouping": "explicit_with_stem_fallback"
  }
}
```

App 按 capability 降级：

- 无 `upload_plan` → 回退现有先上传后 check；
- 无 `media_asset_groups` → 回退同 stem 上传；
- 无 `node_links` → 同名文件夹模式下跨相册媒体只保存到主相册，并在 UI 标注；
- 无 `media_pagination` → 首版仍分页请求但提示服务器版本较旧。

---

## 12. 安全与隐私

1. **凭据分层**
   - 登录令牌：仅前台/首次配置使用；
   - 设备凭据：独立 scope、可撤销、存安全存储；仅用于设备同步和备份；
   - 设备撤销后：立即停止后台重试并提示重新授权。

2. **端点安全**
   - 公网地址强制 HTTPS；
   - 内网 HTTP 仅在用户确认的私有地址启用；
   - 切换前核对 `/health` 的 `instance_id`，防止 DNS/局域网劫持导致令牌泄露。

3. **本地隐私**
   - Wi-Fi SSID、相册 ID、本地路径永不上传；
   - 诊断日志对服务器 URL、令牌、文件名做脱敏；
   - 系统通知默认隐藏具体文件名，只显示“正在备份照片/有 N 项备份失败”。

4. **位置隐私**
   - GPS 元数据只在用户打开详情时展示；
   - 内嵌地图按需加载，并在设置/详情中说明第三方地图瓦片请求会暴露位置；
   - 未来可增加“仅在本机查看位置，不加载在线地图”。

5. **删除保护**
   - 自动备份不拥有删除云端/本地原文件的权限；
   - 未来镜像删除必须二次确认 + 默认关闭 + 可恢复（先进入 RDrive 回收站）。

6. **受限权限**
   - 用户只授权部分照片时，明确显示“仅能备份已授权项目”，并在系统设置入口引导扩大授权。

---

## 13. 可观测性、错误体验与验收标准

### 13.1 本地诊断页

在“我的 → 同步诊断”展示：

- 当前设备 ID/名称、服务端实例 ID、配置的端点；
- 最近一次网络探测结果与耗时（不含 SSID 明文）；
- 最近扫描时间、发现媒体数、待备份/失败/等待条件数量；
- 当前任务前 20 条状态；
- 本地数据库 schema 版本、缓存占用、可用空间；
- 手动“重新探测网络 / 重新扫描 / 重试全部失败项 / 清空预览缓存”按钮。

### 13.2 错误分类

| 类别 | 例子 | 处理 |
| --- | --- | --- |
| 可重试网络 | 超时、断网、5xx、429 | 退避重试；保留上传 session |
| 条件等待 | 仅 Wi-Fi、仅充电、受信任 Wi-Fi | 不记为失败，UI 显示原因 |
| 认证问题 | 401/403、设备撤销 | 停止批次，提示重新登录/配对 |
| 配额问题 | 402/413 quota_exceeded | 停止批次，显示已用/配额与清理入口 |
| 文件问题 | 源文件被删、权限丢失、读取失败 | 单项失败，不阻塞其它文件 |
| 服务端处理失败 | 媒体解析/派生失败 | 上传本身成功则标记已备份，元数据标注“解析失败” |

### 13.3 验收场景

1. 首次授权“仅所选相册”，只扫描选中相册；
2. 断开网络/杀死 App/重启后，未完成上传能从断点继续；
3. 指定 Wi-Fi 下走内网；切到蜂窝后按设置走公网或等待 Wi-Fi；切网不重复上传已完成分片；
4. 开启“仅充电”时插入电源才开始后台任务，拔掉电源进入等待条件；
5. 同一张图片重复出现在两个相册/两台设备，只上传一次 Blob；
6. Live Photo 图像成功、MOV 失败时显示“部分备份”，重试只补 MOV；
7. 云端把已备份媒体移入回收站后，本机角标变为“云端缺失”，不误显示已备份；
8. 本机删除照片后云端仍保留，云端删除也不影响本机；
9. 查看本机视频可播放、图片可缩放、Live Photo 可长按播放；
10. 云端/本机详情可看到尺寸、拍摄参数、码率、地理位置与内嵌地图；
11. 大库 10,000+ 项滚动流畅，首屏不触发全量网络请求和全量哈希；
12. 配额满时停止上传并给出明确提示，不无限重试。

---

## 14. 分阶段实施计划

### Phase 0：基础重构与数据模型

目标：把现有相册备份从页面状态升级为可复用服务。

- `LocalDatabase` v2 表与迁移；
- 提取 `UploadTransport`，让手动传输和备份引擎共用分片上传；
- `NetworkRouter` + `EndpointProfile` + `/health` 探测；
- App `RDriveMediaAsset` 增加 `capture_time`、`metadata` 摘要字段；
- 媒体缩略图磁盘缓存与 `metadata_cache`；
- 服务端补 `/capabilities`、`/uploads/plan`、`/media` 分页的第一版。

### Phase 1：媒体浏览与查看器

目标：先让“本机/云端媒体浏览”成为好用的主功能。

- 相册 Tab 改造：本机/云端时间线、日期分组、虚拟化网格、筛选；
- 本机查看器：缩放、视频播放、Live Photo 长按播放、滑动切换；
- 云端查看器复用现有液态玻璃预览与派生加载；
- 详情面板接入完整元数据与内嵌地图；
- 备份状态角标（先基于现有 `photo_backup_state` 映射）。

### Phase 2：可控的前台/近前台自动备份

- 备份设置页：照片/视频、充电/Wi-Fi、相册选择、保存模式；
- `BackupCondition` 责任链与持久化任务队列；
- 远端预检秒传、Live Photo 资产组 finalize、Blob 复用链接；
- 同步进度抽屉、失败分组、重试、对账；
- 设备自助注册/设备凭据与撤销；
- 本机相册增量扫描与哈希队列。

### Phase 3：系统后台能力

- Android WorkManager + Foreground Service + 通知权限；
- iOS BGTask + background URLSession 适配；
- 网络/充电/相册变化触发与 App 恢复恢复；
- 大批量首次备份的提示与节流策略；
- 真机长时间后台测试、耗电与流量测试。

### Phase 4：Immich 进阶体验

- 全局地图聚类与位置筛选；
- 资产组/Stacks（RAW+JPEG、连拍）；
- 重复项管理页；
- 备份健康摘要、Memories、时间线搜索；
- 共享相册/家庭空间、语义搜索按隐私与部署能力评估后决定。

### 首版明确不做

- 不在后台自动删除本地或云端文件；
- 不做双向相册文件同步；
- 不做人脸识别/CLIP/OCR；
- 不复制 Immich UI；
- 不把私密空间接入自动备份（需要单独解锁与授权策略）。

---

## 15. 需要产品确认的默认决策

建议先按下列默认值开发；如无异议，后续实现直接以此为准：

1. 底部导航为 `相册 / 我的空间 / 传输 / 发现`，相册为默认页；离线入口并入「传输 → 离线缓存」，「发现」承载时间线搜索、Memories、地图聚类、Stacks 与重复媒体。
2. 自动备份默认关闭；照片与视频默认都允许，默认只在 Wi-Fi 下自动备份。
3. 专属空间默认路径为 `我的空间 / 相册同步 / <设备名>`。
4. 同名文件夹模式默认在 `我的空间` 根目录下按本地相册名创建文件夹。
5. 跨相册媒体优先使用服务端 Blob 链接，不重复上传字节；旧服务端降级时只保存到主相册并显示提示。
6. 内网切换同时支持“指定 Wi-Fi 精确匹配”和“任意 Wi-Fi 自动探测”两种模式，默认采用两者可配置、以指定 Wi-Fi 为主。
7. 删除策略首版只做备份保护，不做任何自动删除。
8. iOS 后台首次大量备份不作为“锁屏必完成”承诺，UI 明确提示系统后台限制。

---

## 16. 实施进度

### 已落地（v0.2 首个垂直切片）

- 底部导航为 `相册 / 我的空间 / 传输 / 发现`，相册作为默认入口；离线缓存并入「传输 → 离线缓存」二级分段。
- 相册页收敛为纯媒体时间线：本机/云端分段、类型/状态筛选、日期分组网格；备份说明与条件控件移出相册页。
- 设置改为完整页面；相册备份设置包含自动备份、照片/视频范围、仅 Wi-Fi、仅充电、保存位置和手动备份入口。
- 长按进入多选，只有选中媒体后才出现底部 `备份` 操作条；备份过程中同位置显示进度。
- 本机查看器完成左右切换、双指/双击缩放、视频播放、Live Photo 长按动态播放。
- 云端媒体复用现有液态玻璃预览；媒体详情接入服务端元数据，并补齐本地 EXIF 解析。
- 详情面板接入 OpenStreetMap 内嵌地图、手势/滚轮缩放和外部地图跳转；Android 在打开详情时才申请 `ACCESS_MEDIA_LOCATION`。
- 服务端媒体处理补齐视频海报派生图（`preview_web`、`thumb_md`），供媒体网格复用。
- 本地数据库升级到 v2，持久化备份状态、错误、尝试次数和最近尝试时间；失败/部分备份可在相册筛选中查看。
- 备份执行抽离为控制器，设置页和相册多选共用同一上传链路；自动备份默认关闭，默认仅 Wi-Fi，在前台监听网络与电源状态并执行条件检查。
- 本地数据库升级到 v3，新增 `source_albums` 与 `remote_targets`，持久化系统相册选择与云端目标目录映射。
- 设置页新增完整“同步相册”页面：支持 `全部媒体 / 仅所选相册`，展示每个系统相册的总数、已备份数、待备份数、封面与勾选状态；取消相册不会删除云端已有文件。
- 备份控制器按同步范围扫描：`全部媒体`走系统全集，`仅所选相册`只扫描勾选相册并跨相册去重；手动多选备份仍可独立执行。
- 设置页新增云端保存策略：`专属空间`（`我的空间 / 相册同步 / 设备目录`，两个目录名均可修改）与`同名文件夹`（在根目录下按相册创建同名文件夹）。
- 同名文件夹模式使用本地 `remote_targets` 映射复用云端目录；同名冲突时优先复用文件夹，遇到同名文件则自动创建 `相册名 (2)`。
- 本地数据库升级到 v4，新增持久化 `backup_jobs`；扫描出的待备份资产落盘后按到期时间取出，App 重启后可继续恢复任务状态。
- 失败任务采用 15s / 1m / 5m / 30m / 2h 退避重试，最多自动尝试 5 次；认证、配额、源文件不存在或 Live Photo 部分成功等不可安全自动重试的情况标记为待人工处理，避免重复上传。
- 自动备份开启时按任务下一次重试时间安排前台定时器；网络/电源变化、App 恢复前台仍会触发条件检查与队列推进。
- 服务端新增稳定 `instance_id`、媒体游标分页、`POST /api/v1/media/reconcile`、`POST /api/v1/uploads/plan`，并在 `/capabilities` 声明同步协议版本与媒体能力。
- 服务端新增显式 Live Photo 资产组：`POST /api/v1/media/live-photo/finalize` 原子绑定图片与动态文件，并触发媒体重新处理；旧文件名配对继续作为降级路径。
- 服务端新增登录态设备注册接口 `POST /api/v1/devices/register`，返回独立设备凭据；App 可创建和移除本机后台同步凭据。
- App 新增 `EndpointProfile` / `NetworkRouter`：配置公网与内网地址、受信任 Wi-Fi、连接任意 Wi-Fi 时探测内网；切换前通过 `/health` 校验同一 `instance_id`，不一致时拒绝切换且不发送凭据。
- App 接入 Workmanager：Android 注册 15 分钟周期任务并启用 `dataSync` 前台服务通知；iOS 注册 BGAppRefresh + BGProcessing，受系统调度与执行时长限制。任务约束会随“仅 Wi-Fi / 仅充电”设置更新。
- 同步任务与手动传输通过 `TransferOrigin` 隔离；`传输`页只展示手动任务，自动备份进入独立`同步中心`，支持暂停本批次、恢复、立即备份、失败分类与分组重试。
- 本地数据库升级到 v6，新增跨相册目标、引用结果、媒体 SHA-256 指纹缓存与来源字段；指纹按大小和修改时间复用，重启后不再重复计算未变化文件。
- 远端对账会分批核对本地“已备份”节点；已移入回收站或删除的节点转为`云端缺失`，重新加入备份队列，并在相册筛选中单独展示。
- 同名文件夹模式会为同一媒体的全部系统相册目标建立服务端 Blob 引用；物理内容只存一份，主媒体与引用节点分别记录，Live Photo 引用完成后同样执行显式归组。
- 云端媒体改为 80 条一页的增量加载；缩略图写入 200 MB 磁盘 LRU 缓存，设置页可查看占用并清理。
- Phase 4：服务端媒体查询新增关键词、时间范围与带位置筛选；关键词同时匹配文件名与相机/镜头/创作者/标题/专辑/描述元数据，并匹配去重后同一文件实体的全部可见引用名。
- Phase 4：服务端新增 `/api/v1/media/map`（按 zoom + bbox 聚类并返回封面）、`/media/stacks`（RAW+JPEG 与连拍资产组）、`/media/duplicates`（相同内容的目录入口组，仅移除引用不删文件）、`/media/memories`（那年今日与往月回忆）；`/capabilities` 声明对应能力。
- Phase 4：App 新增「发现」主 Tab，承载搜索/时间与位置筛选、备份健康摘要（持久化上次扫描/成功时间与数量）、Memories、媒体地图、重复媒体管理以及 Stacks 画廊。
- Phase 4：App 媒体地图接入 OpenStreetMap，位置聚簇 marker 随缩放/拖动按 bbox + zoom 重新查询，单媒体 marker 可直接进入预览；重复媒体页通过既有回收站语义移除入口，不自动删除。
- Phase 4：新增通用媒体缩略图组件与数据层模型/API 封装（地图聚簇、资产组、重复组、回忆），供发现页、画廊与后续共享相册复用。

### 下一步

- 继续完成 Phase 3 的断点续传增强：iOS 超长分片上传接入 background URLSession，并处理 App 被系统终止后的原生任务回调恢复。
- 为同步中心补充逐任务详情与诊断日志导出；远端对账覆盖跨相册引用节点。
- 评估共享相册/家庭空间与反向地理编码；人脸识别、自动 Tag、OCR、语义搜索等依赖模型的能力与双向同步仍按既定原则后置。

