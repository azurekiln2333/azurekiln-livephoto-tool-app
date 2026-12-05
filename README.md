# 图片工具箱 · Live Photo Studio

一个 MD3 风格的本地图片处理工具。**动态照片的合成与拆分只是其中一块**——
压缩转格式、尺寸裁剪、EXIF 查看与清理、加水印都在同一个应用里，共用一套选图与保存流程。

- 界面：Material Design 3（深浅色、5 套取色种子、工具宫格 + 大圆角卡片）
- 目标平台：HarmonyOS（Flutter for OpenHarmony），同时可在 Windows / macOS / Linux 桌面上运行
- 全部处理都在本机完成，不联网、不上传
- 动态照片部分：**纯 Dart 字节级实现，不重新编码**，图片和视频原样搬运

---

## 1. 功能总览

首页是工具宫格，分两组共六个工具：

### 动态照片

| 工具 | 说明 |
| --- | --- |
| 导出动态照片 | 选一张动态照片 → 重新打包成**一个** `.jpg`，可选三种容器策略 |
| 拆分动态照片 | 识别鸿蒙容器 / Motion Photo / MicroVideo，拆回 `.jpg` + `.mp4`，可裁剪 EOI、移除 XMP |

### 图片工具

| 工具 | 说明 |
| --- | --- |
| 压缩与格式转换 | JPEG / PNG / WebP / BMP / TIFF 互转，可调质量、可顺手清 EXIF |
| 尺寸与裁剪 | 缩放（长边 / 宽 / 高 / 百分比 / 指定宽高）、比例居中裁剪、旋转 90° 步进、水平垂直翻转 |
| EXIF 查看与清理 | 先看清照片里藏了什么（GPS / 序列号 / 拍摄时间），再**字节级**抹掉 |
| 加水印 | 文字或图片水印，五个定位点 + 网格平铺，位置按短边比例摆放 |

### 共用能力

- **一次选中**：鸿蒙上相册选择器一次就带回动态照片里的图片与视频，不需要分别挑两遍
- **格式互转**：鸿蒙原生容器 ↔ Google Motion Photo 双向转换
- **附加数据沿用**：源图带鸿蒙 `ctrace` / `DfxData` 元数据盒时原样保留
- **批量导出**：桌面端选文件夹，自动识别目录里的动态照片并逐个重新导出
- **结构预览**：动态照片导出结果实时回读校验，并展示容器结构、EXIF、采集标识
- **变更说明**：每个图片工具都会列出「做了什么」，例如「裁剪为 300×300（正方形 1:1）」「已清除原图 EXIF」

---

## 2. 动态照片容器格式

动态照片本质是一个「容器文件」：静态图 + 短视频塞进同一个文件，再写一点元数据告诉系统
「视频从哪开始、有多长」。不同生态的元数据写法不同：

### 鸿蒙 / 华为原生容器（本工具默认输出）

```text
┌──────────────────────────────────────┐
│ JPEG 图像（SOI … EOI）                │
├──────────────────────────────────────┤
│ 填充 + ctrace / DfxData 元数据盒       │  ← 可选的厂商附加数据
├──────────────────────────────────────┤
│ MP4 视频（ftyp …）                    │
├──────────────────────────────────────┤
│ 40 字节 trailer                       │
│   偏移 0  : 采集标识，20 字节空格补齐    │
│   偏移 20 : "LIVE_" + MP4 字节数        │
└──────────────────────────────────────┘
```

系统相册靠末尾的 `LIVE_<数字>` 反推视频长度：`图片长度 = 文件长度 − 视频长度 − 40`。
只要这三段字节的位置和长度对得上，合成出来的单文件就会被识别为动态照片，不需要任何私有接口。

> **一个必须小心的坑**：JPEG 的熵编码数据里 `0xFF` 必须后跟 `0x00` 做字节填充，所以
> `FF D9`（EOI）不会出现在扫描数据内部 —— 但**后面拼接的 MP4 没有这个约束**，它天然可能
> 包含 `FF D9`。因此「找最后一个 `FF D9`」这种写法在动态照片上会命中视频内部，
> 得到偏大几 MB 的错误偏移。正确做法是先用 trailer / XMP 算出图片长度，再限定范围搜索。
> 代码里对应 `JpegCodec.findImageEnd(bytes, limit:)`，并有一条专门的回归测试。

### Google Motion Photo（可选同时写入）

视频长度写在 JPEG 的 APP1 XMP 段里（`GCamera:MotionPhoto="1"` +
`Item:Semantic="MotionPhoto"` + `Item:Length`），视频本身没有任何尾部标记。
早期版本用 `GCamera:MicroVideoOffset`，本工具也能识别。

**默认策略是「双格式兼容」**：同时写 XMP 和 trailer，鸿蒙相册与 Google / 微软相册都能识别，
代价是元数据多占约 1KB。

---

## 3. 图片处理模块

### 3.1 分层

```text
core/      纯 Dart 字节层：JPEG 段结构、EXIF 解析、容器读写。零第三方依赖。
imaging/   图片处理层：依赖 package:image（纯 Dart）与 dart:ui（文字光栅化）。
ui/        界面层：只负责收集参数与展示结果，不碰像素。
```

`core/` 保持零依赖是刻意的：动态照片的合成拆分必须是字节级、可逐字节验证的操作，
任何图像库的介入都会引入不可控的重新编码。

### 3.2 为什么选 `package:image`

它是**纯 Dart 实现，没有 FFI**。这一点在鸿蒙上很关键：`archive` 的 FFI 只出现在
`lib/src/io/posix_io.dart`，而 `image` 从不导入该文件，因此整个依赖树在鸿蒙上安全。
编码能力覆盖 JPEG / PNG / WebP / BMP / GIF / TIFF，够用且不需要任何原生插件。

### 3.3 文字水印为什么用 `dart:ui`

`package:image` 自带的点阵字体只有 Arial，中文会整片变成方块。文字水印改用 Flutter
引擎的排版能力（也就是设备上的系统字体），中英混排、字重、阴影都正常，且**不需要打包
任何字体文件**。渲染出的位图用 `rawStraightRgba`（直通 alpha，非预乘），因为
`package:image` 的 `BlendMode.alpha` 按 `dst·(1-a) + src·a` 合成，要求源颜色非预乘。

### 3.4 处理顺序

几何变换固定为 **EXIF 方向校正 → 旋转 → 翻转 → 裁剪 → 缩放**。

先烘焙方向，是为了让后面的尺寸计算都建立在「用户看到的那张图」上；
裁剪放在缩放之前，让「裁成 16:9 再压到 1920」这类组合一次到位。
尺寸工具里的预览条（`480 × 360 → 360 × 360`）按同一顺序推演，所见即所得。

> 顺带一个发现：`package:image` 的 JPEG 解码器**已经**会在解码阶段读掉方向标记并把像素
> 摆正，所以「EXIF 方向校正」这一步对 JPEG 通常不会触发。代码里仍然保留它作为兜底，
> 避免将来换库或换版本后几何计算悄悄错位。

### 3.5 默认不放大

除「指定宽高」外，所有缩放模式默认不会把图放大 —— 把 800px 的照片拉到 4000px 只会
得到一张糊的大图。真的需要时打开「允许放大」开关。

### 3.6 EXIF 的两种处理方式

| 场景 | 做法 | 结果 |
| --- | --- | --- |
| EXIF 工具「清理元数据」 | **字节级**摘掉 EXIF / XMP 段 | 不重新编码，画质与熵编码数据零损失 |
| 几何变换后 | 默认清掉 EXIF | 变换后尺寸与方向标记已过期，留着反而会让看图软件显示错乱 |
| 格式转换 | 可选「顺带清除 EXIF 与 XMP」 | 默认保留；分享前建议打开 |
| 加水印 | 保留 EXIF | 只改像素，元数据仍然有效 |

EXIF 工具还提供「保留方向标记」：把 GPS、序列号、拍摄时间全部丢掉，只写回一个
32 字节的最小 EXIF 段（仅含 `Orientation`），避免部分看图软件因为丢了方向而把竖拍照片
横过来显示。方向本来就是 1（正常）时不会多写这一段。

### 3.7 其它细节

- **不卡界面**：压缩 / 尺寸 / EXIF 清理这些 CPU 密集操作跑在后台 isolate 上，
  大图处理时界面依然能转圈响应。能否使用 isolate 会先探测一次（有些受限环境不允许
  创建 isolate），探测失败就退回同步执行，结果一致，只是会卡一下。
  探测时会真的传一个自定义对象过去再传回来 —— 「能起 isolate」和
  「能把结果对象传回来」是两件事。
- **透明图存 JPEG**：先压到白底，否则透明区域会变成黑块。
- **动图（GIF）**：各工具都是「单张进、单张出」，所以只取首帧，并在变更说明里告知。
- **JPEG 质量**：`quality >= 90` 用 4:4:4 色度采样，低于 90 用 4:2:0（相机与社交平台的常见做法）。
- **WebP**：`package:image` 默认无损，有损必须显式关掉 `lossless`。

---

## 4. 目录结构

```text
lib/
  core/                     纯 Dart 字节层（零第三方依赖，可独立复用）
    byte_utils.dart         查找 / 定长 ASCII 字段 / 整数读写
    jpeg_codec.dart         JPEG 段遍历、EOI 定位、XMP / EXIF 增删与解析
    containers.dart         鸿蒙 40 字节 trailer、Google XMP 读写
    live_photo_engine.dart  导出 / 拆分 / 结构探测引擎
    pairing.dart            扩展名约定（图片 / 视频 / 同名后缀）
    models.dart             数据模型与参数
  imaging/                  图片处理层
    imaging_models.dart     OutputFormat / ResizeMode / CropMode / 各种 Spec 与结果模型
    isolate_runner.dart     把 CPU 密集处理挪到后台 isolate（带可用性探测与同步回退）
    image_codec.dart        格式嗅探、解码、按格式编码、形态归一化
    image_ops.dart          缩放 / 裁剪 / 旋转 / 翻转 / 格式转换
    watermark.dart          文字与图片水印、定位、平铺、透明度
    text_raster.dart        dart:ui 文字光栅化（中文水印的关键）
    image_meta.dart         元数据读取、可展示字段、EXIF 清理
  platform/
    media_gateway.dart      平台能力抽象（鸿蒙 MethodChannel / 桌面 dart:io）
    file_picker_service.dart 统一文件选择入口
  tools/tool_registry.dart  工具注册表（首页宫格由它生成）
  state/app_state.dart      设置与持久化
  theme/app_theme.dart      MD3 主题
  ui/
    home_shell.dart         外壳（首页即工具宫格，工具用 Navigator 压栈打开）
    pages/                  home / compose / split / convert / resize / exif / watermark / settings / format_guide
    widgets/                通用卡片、媒体条目、图片工具脚手架
  app.dart  main.dart
ohos/entry/src/main/ets/
  plugins/LivePhotoPlugin.ets   鸿蒙原生通道（选择器 / 另存为 / 相册接口）
  entryability/EntryAbility.ets 通道注册
tool/livephoto_cli.dart     命令行验证工具
test/                       单元测试 + 真实样本回归 + 控件测试 + 预览渲染
```

新增一个工具只需要在 `ToolRegistry.all` 里加一条，首页宫格会自动多出一张卡片。

---

## 5. 运行

### 5.1 桌面（用于验证核心逻辑与界面）

```bash
flutter run -d windows      # 或 macos / linux
```

桌面端使用内置文件浏览器选择素材与输出目录，不依赖任何第三方文件选择插件。
图片工具的保存动作写入「设置 → 输出目录」，路径会显示在结果卡片上。

### 5.2 鸿蒙

用 DevEco Studio 打开 `ohos/` 目录直接构建运行，或在已配置好环境的终端里：

```bash
flutter build hap --debug
```

需要的环境变量（DevEco Studio 自带终端里通常已经配好）：

```text
DEVECO_SDK_HOME = <DevEco Studio>/sdk
HOS_SDK_HOME    = <DevEco Studio>/sdk
PATH            包含 <DevEco Studio>/tools/ohpm/bin 与 <DevEco Studio>/tools/node
```

#### 已知环境问题：`ohpm install` 递归崩溃

在受限终端里构建会在依赖安装阶段中断，错误是：

```text
> hvigor start to execute ohpm install
******  B A T C H   R E C U R S I O N  exceeds STACK limits ******
Recursion Count=242, Stack Usage=90 percent
> hvigor ERROR: 00306053 Specification Limit Violation
Error Message: ohpm install failed.
```

已定位到的事实（都与项目代码无关，失败发生在 ArkTS 编译之前）：

1. **触发点是 DevEco 自带的批处理包装脚本**，不是 ohpm 本体。
   `tools/ohpm/bin/ohpm.bat` 里的 `:calculateFirstParamLen` / `:removeFirstParam`
   互相递归，每处理一个字符就压一层栈，最终撞上 cmd 的栈上限。
   用一个最小脚本复现 `cmd /d /c ohpm -v` 也会 242 层递归崩掉 —— **任何参数都崩**，
   连 `ohpm -v` 这种无意义调用也不例外。
2. **ohpm 本体是好的**。绕开批处理直接跑底层入口即可正常输出：
   ```bash
   node "<DevEco Studio>/tools/ohpm/lib/index.js" -v     # → 26.0.0.630
   ```
3. **没法用环境变量绕过**。`tools/hvigor/bin/hvigorw.js` 里有这么一段：
   ```js
   const e = path.resolve(__dirname, "../../ohpm/bin/", isWindows() ? "ohpm.bat" : "ohpm");
   fs.existsSync(e) && (process.env.ohpmBin = e);
   ```
   它**无条件覆盖** `ohpmBin`，所以无论 `export ohpmBin=...` 还是把自定义 `ohpm` 放到
   `PATH` 前面都不生效 —— 最终调用的仍然是那个会递归的 `ohpm.bat`。
   把 `hvigorw.js` 复制到别处、让 `../../ohpm/bin/` 指向自己的脚本可以绕过 ohpm，
   但会破坏 hvigor 自身的工作区解析（`@ohos/hvigor/bin/hvigor.js` 找不到）。

**结论**：请用 DevEco Studio 打开 `ohos/` 目录直接构建/运行 —— 它自带的终端与
工具链能正常执行 `ohpm`。本机的命令行构建因此未能完成，ArkTS 侧至今未被编译过，
详见第 7 节的「未验证」部分。

### 5.3 命令行工具（不启动界面）

```bash
dart run tool/livephoto_cli.dart info  <文件>
dart run tool/livephoto_cli.dart split <文件> [输出目录]
dart run tool/livephoto_cli.dart merge <图片> <视频> [输出文件]
dart run tool/livephoto_cli.dart scan  <目录> [输出目录]
```

> 命令行工具直接操作字节层，因此仍保留「图片 + 视频」的输入方式与同名配对扫描，
> 用于验证引擎、以及在没有相册的环境里手工组装。**界面刻意不提供这些入口**，见 6.1。

### 5.4 生成界面预览图

```bash
LIVEPHOTO_PREVIEW=1 flutter test test/ui_preview_test.dart --update-goldens
```

产物写在 `build/preview/` 下（首页 × 3 种形态 + 六个工具页 + 设置 + 格式说明，共 11 张）。
默认跳过，因为不同机器的字体渲染存在像素级差异，预览图不适合当断言。

---

## 6. 鸿蒙侧能力与边界

`ohos/entry/src/main/ets/plugins/LivePhotoPlugin.ets` 通过方法通道 `livephoto/native` 提供：

| 方法 | 作用 |
| --- | --- |
| `getAppDirs` | 返回沙箱 `filesDir` / `cacheDir` |
| `pickLivePhoto` | **一次选中动态照片，同时返回其中的 JPG 与 MP4**（见下） |
| `pickMedia` | 系统选择器（PhotoViewPicker），按类型挑选文件；图片工具用 `IMAGE_TYPE` |
| `readFile` / `writeTempFile` / `clearTemp` | 沙箱读写与清理 |
| `saveFile` | 系统「另存为」（DocumentViewPicker），无需任何权限 |
| `saveToAlbum` | 官方 `PhotoSubtype.MOVING_PHOTO` 接口，把图片 + 视频交给系统组装 |

### 6.1 从相册一次选中动态照片

鸿蒙相册里已有的动态照片不需要手动挑两遍。选择器可以按「动态照片」过滤，
选中后由系统把内嵌的图片与视频两个资源一起交出来：

```
PhotoSelectOptions.MIMEType = MOVING_PHOTO_IMAGE_TYPE   // 只列动态照片
        ↓ 用户选一张
URI → PhotoAsset（getAssets）→ MovingPhoto（MediaAssetManager.requestMovingPhoto）
        ↓
MovingPhoto.requestContent(imagePath, videoPath)        // 一次导出 JPG + MP4
```

导出页只有这一个素材入口：点一次，图片与视频一起读出来，下面只做只读展示。
桌面端没有相册概念，改为选择一个单文件动态照片（`.jpg`），内部拆出图片与视频后同样处理。

> **界面刻意不提供「分别选封面图和视频」的入口。** 图片和视频本来就是同一张动态照片的
> 两个部分，摆两个「选择」按钮只会让人以为要挑两样东西。因此也不支持自己搭配
> 一张照片和一段视频。

> 该能力要求 **API 12+**。系统或设备不支持时原生侧返回错误，
> 界面会提示「系统相册接口不可用」。

关于「保存到相册」：鸿蒙官方接口在部分系统版本上需要相册写入授权，或需要通过系统「保存」安全控件
（`SaveButton`）触发，而安全控件必须由 ArkUI 声明、无法从 Flutter 界面里创建。
因此本工具把它作为**实验性**能力：失败时返回 `null`，界面会明确提示改用
「导出单文件」——导出的 `.jpg` 本身就是完整可用的动态照片，保存到手机后即可被相册识别。

权限：`ohos.permission.READ_IMAGEVIDEO`（读取用户选择的照片视频）。写入走系统选择器，
不申请 `WRITE_IMAGEVIDEO` 这类受限权限。

---

## 7. 验证情况

已在本机实际执行：

```bash
flutter analyze          # No issues found!
flutter test             # 85 个测试通过，1 个跳过（需显式开启的预览渲染）
```

测试覆盖：

| 模块 | 覆盖内容 |
| --- | --- |
| JPEG 结构 | 段遍历、EOI 定位、含 `FF D9` 的视频拼接后的限界搜索（回归测试） |
| 容器引擎 | 合成 / 拆分 / 往返一致 / 三种策略 / 附加数据保留 |
| 真实样本回归 | HarmonyOS 2 / 4 / 6 三种来源，与独立 Python 检查脚本交叉比对 |
| 格式嗅探 | JPEG / PNG / WebP / GIF / BMP / TIFF 魔数识别与扩展名映射 |
| 编解码 | 六种输出格式可被重新解码、质量影响体积、透明图压白底、动图取首帧 |
| 尺寸与裁剪 | 五种缩放模式、五种裁剪比例、自定义区域夹取、竖图不误算 |
| 几何变换 | 旋转换宽高、翻转像素镜像、缩放尺寸、不放大保护、方向烘焙 |
| EXIF | 手写字节块解析出厂商 / 型号 / 时间 / 序列号 / 镜头 / GPS；只含方向的 32 字节块可被自己读回 |
| EXIF 清理 | 保留方向、连方向一起清、像素逐点不变、方向为 1 时不写多余段 |
| 水印 | 五处定位、边距、居中、平铺、透明度（含 3 通道图）、文字光栅化、端到端 |
| 后台 isolate | 与同步实现逐字节一致、业务异常原样抛回、探测失败时退回同步 |
| 控件 | 宫格首页、六个工具可打开、未选图时按钮禁用、四个图片工具端到端、主题切换 |

真实样本（`D:\MyNewProject\LivePhotosSpilt\sample`）的验证结果：

| 验证项 | 结果 |
| --- | --- |
| 解析鸿蒙实况照片容器边界 | ✅ 图片 4123916 B / 视频 8060540 B / trailer 40 B 全部正确 |
| 拆分结果与参考实现（Python）逐字节对比 | ✅ JPEG、MP4 的 SHA256 完全一致 |
| 导出 → 再拆分往返 | ✅ 视频逐字节一致；图片部分剥离 XMP 后逐字节一致 |
| 用参考实现反向拆分本工具产物 | ✅ 提取出的 MP4 与原视频 SHA256 完全一致 |
| 与独立 Python 检查脚本交叉比对三个样本 | ✅ 视频偏移 / 附加数据长度 / 采集标识完全一致 |
| 附加数据长度差异（1208 vs 841424 字节） | ✅ 说明它不是固定值，必须原样保留而不能重建 |

未验证：HarmonyOS 真机 / 模拟器上的运行表现（本机无法完成 HAP 构建，原因见 5.2），
以及系统相册对导出文件的识别效果。

### 7.1 ArkTS 侧的静态核对

`ohos/entry/src/main/ets/` 下的代码**从未经过编译器**，所以在真机之前先做了一轮静态核对：
拿 DevEco SDK 里权威的 `.d.ts` 声明逐个对照每个 API 调用
（`<SDK>/default/openharmony/ets/api/` 与 `ets/kits/`）。
这一步查出并修掉了两个真实编译错误：

| 问题 | 原写法 | 修正 | 依据 |
| --- | --- | --- | --- |
| `PhotoViewPicker` 构造函数 | `new PhotoViewPicker(this.abilityContext)`（两处） | `new PhotoViewPicker()` | SDK 里 `PhotoViewPicker` 只声明了 `select()`，**没有任何 constructor**；`@ohos.file.picker` 的那个也只有无参构造。对照之下 `DocumentViewPicker` 确实有 `constructor(context)`，不能想当然 |
| 申请权限 | `this.abilityContext.requestPermissionsFromUser(permissions)` | `abilityAccessCtrl.createAtManager().requestPermissionsFromUser(ctx, permissions)` | `common.UIAbilityContext` 继承链（`application/Context` → `BaseContext`）里**都没有**这个方法；全 SDK 只有 `AtManager(context, permissions)` 和 FA 模型的 `Context(permissions, requestCode)`，不存在单参数重载 |

其余 API 已逐项核对通过：`MediaAssetDataHandler.onDataPrepared(data, map?)`、
`MediaAssetManager.requestMovingPhoto(context, asset, requestOptions, handler)`、
`MovingPhoto.requestContent(imageUri, videoUri)`、`PhotoViewMIMETypes`（四个枚举值齐全）、
`BaseSelectOptions.MIMEType/maxSelectNumber`、`createAssetRequest(context, photoType, extension, options?)`、
`addResource(type, ArrayBuffer)`、`ResourceType`/`PhotoSubtype.MOVING_PHOTO`、
`DocumentSaveOptions.newFileNames`、`MethodChannel(messenger, name)`（`DartExecutor implements BinaryMessenger`），
以及六个 `@kit.*` 导入是否真的导出了对应符号。

> 静态核对能挡住「API 用错」，挡不住「类型推断细节」。所以真机验证仍然必要 ——
> 但至少不会再因为构造函数参数这种问题浪费一次装机。

建议在真机上按下面步骤确认：

1. 在相册里选一张已有的动态照片，确认图片与视频一次读入；
2. 选择「双格式兼容」策略，导出单文件；
3. 把文件保存到手机相册目录，或在「文件管理」里移动到相册扫描路径；
4. 打开系统相册确认出现「动态照片」角标并能播放；
5. 另外确认「图片工具」的四个工具都能正常选图、处理并保存。

如果相册未识别，请把该样本文件反馈回来——`tool/livephoto_cli.dart info <文件>` 的输出足以定位问题。

---

## 8. 边界与限制

**动态照片**

- 输入必须是动态照片（含视频的容器）。**不支持**自己搭配一张照片和一段视频——
  这是刻意的：图片与视频本就是同一张动态照片的两个部分。
- 图片必须是 JPEG。HEIC / PNG 需要先用「压缩与格式转换」转成 JPG。
- 视频必须是 MP4 / MOV（ISO-BMFF，含 `ftyp` 特征码）。
- 不重新编码：画质与体积零损失，但也意味着无法压缩或转码。

**图片工具**

- 输入支持 JPEG / PNG / WebP / GIF / BMP / TIFF；动图只处理首帧。
- EXIF 的**清理**目前只对 JPEG 生效（因为走的是字节级段结构操作）。其它格式会明确拒绝，
  不会悄悄改格式。**查看**对所有格式都可用。
- 裁剪只提供比例居中裁剪，没有自由拖拽选框；自定义区域参数在模型层已支持
  （`CropMode.custom`），界面暂未开放。
- 平铺水印是正交网格，不做斜向旋转 —— 斜向需要对覆盖层做插值旋转，
  会在透明边缘留下灰边。
- 缩放插值固定用 cubic，没有开放给用户选择。

**平台**

- 鸿蒙沙箱之外不可直接写文件，导出统一走系统选择器。
- 文字水印要用 `dart:ui` 排版，必须在 UI isolate 上跑，因此**不能**走后台 isolate。
  它的耗时主要在光栅化上，留在主 isolate 是可以接受的；图片水印与其它工具都在后台跑。
