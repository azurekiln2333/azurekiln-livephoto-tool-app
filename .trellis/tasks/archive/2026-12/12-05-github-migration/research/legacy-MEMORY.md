# livephoto 项目长期记忆

**图片工具箱**（MD3 风格）。动态照片的合成/拆分只是其中一块，另有压缩转格式、
尺寸裁剪、EXIF 查看清理、加水印四个图片工具。首页是工具宫格，工具用
`Navigator.push` 打开成独立页面。

## 硬约束

- **核心库零第三方依赖**：`lib/core/**` 只用 `dart:typed_data` 等标准库，
  这样同一份字节处理代码能同时跑在鸿蒙和桌面。新增依赖前先想清楚。
  （`lib/imaging/**` 是新增的一层，**允许**依赖 `package:image` 与 `dart:ui`；
  两层的边界不要打破 —— 动态照片的合成拆分必须是可逐字节验证的纯字节操作。）
- 目标平台 Flutter-OHOS 3.27.5（`D:\ProgramFiles\flutter_ohos`）。
- Flutter 3.27 用的是 `CardThemeData` / `DialogThemeData`，不是 `CardTheme` / `DialogTheme`。

## 图片处理层（lib/imaging/）

- `package:image` 是**纯 Dart、无 FFI**，鸿蒙可用。已验证：`archive` 的 FFI 只在
  `lib/src/io/posix_io.dart`，`image` 从不导入它，依赖树安全。
- **文字水印必须用 `dart:ui` 排版**：`package:image` 只带 Arial 点阵，中文全变方块。
  光栅化用 `ui.ImageByteFormat.rawStraightRgba`（**非预乘**），因为
  `package:image` 的 `BlendMode.alpha` 按 `dst·(1-a)+src·a` 合成。
- 处理顺序固定 **EXIF 方向 → 旋转 → 翻转 → 裁剪 → 缩放**。
- **`package:image` 的 JPEG 解码器已经会烘焙 EXIF 方向**并把方向标记清掉，
  所以自己那步方向校正对 JPEG 通常不触发（保留作兜底）。
- EXIF 策略：EXIF 工具走**字节级**增删（不重新编码，画质零损失）；几何变换默认清 EXIF
  （`TransformSpec.keepExif` 可开）；转换可选清；水印保留。
- 除「指定宽高」外默认**不放大**。
- 透明图存 JPEG 先压白底；GIF 只取首帧。
- 不要用 `copyResize` 的默认 `maintainAspect`（null 等价 false），要精确尺寸时
  自己算好宽高并显式传 `maintainAspect: false`。

## 后台 isolate（容易踩的两个坑）

- 压缩/尺寸/EXIF 清理跑在 `Isolate.run` 上（`lib/imaging/isolate_runner.dart`），
  带**一次性探测**（真的传自定义对象往返）与同步回退。业务异常要 `rethrow`，
  不能当成「isolate 不可用」再跑一遍 —— 大图会白跑两次还盖掉真错误。
- **`testWidgets` 里 `Isolate.run` 和 `Picture.toImage()` 都不会完成**，
  因为伪时钟不推进真实事件循环，`pumpAndSettle` 最后会报 "pumpAndSettle timed out"。
  必须借 `tester.runAsync(() => Future.delayed(...))` 跑真实事件循环。
  同理，`Image` 解码也不会完成 —— golden 预览里要 `precacheImage`（也在 runAsync 里）。
  文字水印因此**无法**在控件测试里端到端覆盖，只能用图片水印走流程。

## UI 架构要点

- **`AppScope` 必须在 `MaterialApp` 之上**。工具页是压栈打开的，而 Navigator 在
  MaterialApp 内部、`home` 之外；放在 `home` 里面的话压栈页面拿不到 AppScope，
  会直接渲染成 Flutter 红色错误页。
- `lib/tools/tool_registry.dart` 是唯一的工具清单，首页宫格由它生成。
- 图片工具共用一个脚手架 `ImageToolState`（`ui/widgets/image_tool_scaffold.dart`）：
  选图 → 预览 → 参数面板 → 执行 → 结果卡片 → 保存。子类只实现 `runTool` 与
  `buildToolPage(panels:)`。
- 首页宫格用 `SliverGridDelegateWithMaxCrossAxisExtent` + **`mainAxisExtent`**（固定行高），
  不要用 `childAspectRatio` —— 卡片高度会随屏宽一起放大，宽屏上会空出一大片。

## 容器格式速查

鸿蒙：`[JPEG][EOI 后的填充 + ctrace/DfxData 盒][MP4][40 字节尾标记]`
- 尾标记 = 20 字节采集 ID + 20 字节 `LIVE_<mp4字节数>`，空格右填充。
- `image_len = file_len - video_len - 40`。
- EOI 后那段附加数据**不能丢**，否则往返后长度对不上。大小**不固定**
  （实测 1208 B，云处理的样本 841,424 B），只能整段原样保留，不要写死长度。
- **找 EOI 必须限定范围**：`findImageEnd(bytes, limit: image_len)`。
  绝不能对整个文件 rfind `FF D9` —— MP4 码流没有字节填充，会命中视频内部的字节，
  偏移可能大出几 MB。先用描述符算出 image_len，再在边界内找。

Google：APP1 XMP 里声明 `GCamera:MotionPhoto` + `Container:Directory`
+ `Item:Semantic="MotionPhoto"` + `Item:Length`，视频裸拼、无尾标记。

默认用**双格式**（XMP + 尾标记都写）。

## 关键文件

- `lib/core/`：`byte_utils` / `jpeg_codec` / `containers` / `live_photo_engine` / `pairing`
  — `live_photo_engine.dart` 是合成与拆分的主入口。
- `lib/imaging/`：`image_codec` / `image_ops` / `watermark` / `text_raster` /
  `image_meta` / `isolate_runner` / `imaging_models`。
- `lib/platform/media_gateway.dart`：按 `Platform.operatingSystem == 'ohos'` 分发，
  鸿蒙走 MethodChannel `livephoto/native`，桌面走 `dart:io`。
- `ohos/entry/src/main/ets/plugins/LivePhotoPlugin.ets`：ArkTS 侧实现。
- `tool/livephoto_cli.dart`：命令行 `info` / `split` / `merge` / `scan`，
  用来跑真实样本验证。

## 选择素材的两条路（不要混淆）

**动态照片工具只有一个素材入口：选一张动态照片。** 图片和视频本来就是同一张动态照片的
两个部分，**刻意不提供分开选择**（用户明确要求过两次），也不支持自己搭配照片 + 视频。

- **`pickLivePhoto()`**：鸿蒙专用，选择器按 `MOVING_PHOTO_IMAGE_TYPE` 过滤，
  用户选一次就同时拿到 JPG 和 MP4。需要 API 12+，走 `requestMovingPhoto` +
  `onDataPrepared` 回调（返回的是 requestId 不是对象）。
- **桌面端**：`pickLivePhotos()` 选一个单文件 `.jpg`，内部用 `LivePhotoEngine.split()`
  拆出图片与视频，再 `merge` 回去。选到普通静态照片会抛 `LivePhotoException`。
- **图片工具**走 `picker.pickImages()`（`PickKind.image`），鸿蒙上是相册
  `IMAGE_TYPE` 选择器，桌面走内置文件浏览器。

引擎层和 CLI **仍然支持**图片 + 视频输入（导出功能本身就是 merge，
CLI 靠它验证字节层），只是界面不给入口。

## 验证方法（改动字节逻辑后必须重跑）

真实样本在 `D:\MyNewProject\LivePhotosSpilt\sample`（可用环境变量
`LIVE_PHOTO_SAMPLES` 覆盖）。方法：拆分结果与 Python 参考实现
`SplitOutput/` 做 SHA256 对比，必须逐字节一致。

界面预览图：`LIVEPHOTO_PREVIEW=1 flutter test test/ui_preview_test.dart --update-goldens`
→ 产物在 `build/preview/`（11 张）。默认 skip，因为字体渲染有机器差异。

## 环境

- 跑测试前必须 `export NO_PROXY=127.0.0.1,localhost,::1`，
  否则代理会劫持回环流量导致 flutter_tester WebSocket 失败。
- `flutter analyze` 也需要 `HOS_SDK_HOME`，否则报 "No Hmos SDK found" 直接退出。
- 鸿蒙相关命令需要 `HOS_SDK_HOME` / `DEVECO_SDK_HOME`
  指向 `D:\ProgramFiles\Huawei\DevEco Studio\sdk`。
- `wmic` / `reg` / `cmd.exe` 被沙箱策略拦截，别依赖它们。

## 已知阻塞（已查到根因，本机无法解决）

`flutter build hap` 卡在 `ohpm install`，报 `BATCH RECURSION exceeds STACK limits`
（Recursion Count=242）。**因此 ArkTS 代码从未过编译器，真机识别也未实测。**

已定位的确切原因（都与项目代码无关）：

1. 崩的是 DevEco 的包装脚本 `tools/ohpm/bin/ohpm.bat` 本身 ——
   `:calculateFirstParamLen` / `:removeFirstParam` 互相递归，每字符压一层栈。
   最小复现：`cmd /d /c ohpm -v` 也会崩，**任何参数都崩**。
2. **ohpm 本体是好的**：`node "<DevEco>/tools/ohpm/lib/index.js" -v` → `26.0.0.630`。
   （`pm-cli.js` 只有两行 `require('../lib/index.js')`。）
3. **环境变量绕不过**：`tools/hvigor/bin/hvigorw.js` 里
   `fs.existsSync(e) && (process.env.ohpmBin = e)`，`e = resolve(__dirname,"../../ohpm/bin/","ohpm.bat")`
   —— 无条件覆盖 `ohpmBin`。所以 `export ohpmBin=` 和改 PATH 都无效。
4. 把 `hvigorw.js` 复制到别处让相对路径指向自己的 shim，能绕过 ohpm，
   但会坏掉 hvigor 自己的工作区解析（`@ohos/hvigor/bin/hvigor.js` ENOENT），清
   `~/.hvigor/project_caches/<hash>/workspace` 也没用。此路不通。

**正确做法：用 DevEco Studio 打开 `ohos/` 构建**，它自带终端能正常执行 ohpm。

排查时的坑：Git Bash 会做 MSYS 路径转换（`D:\a\b` → `D://a//b`），
验证 `fs.existsSync` 要用正斜杠并设 `MSYS_NO_PATHCONV=1`。

## ArkTS 静态核对（构建进不去时的替代手段）

ArkTS 至今没过编译器，所以改用 SDK 的 `.d.ts` 声明逐项核对 API 调用。
声明位置：`<SDK>/default/openharmony/ets/api/`（`@ohos.*`）与 `ets/kits/`（`@kit.*` 转发桶）。
`.har` 是 **tar**（不是 zip），里面是真实 `.ets` 源码，可读 flutter_ohos 实现。

已查出并修掉两个真实编译错误（都在 `LivePhotoPlugin.ets`）：

1. `new photoAccessHelper.PhotoViewPicker(this.abilityContext)` → 必须无参。
   `PhotoViewPicker` 在 SDK 里**只声明了 `select()`，没有 constructor**。
   注意 `DocumentViewPicker` 反而**有** `constructor(context)`，别想当然对称。
2. `this.abilityContext.requestPermissionsFromUser(permissions)` → 该方法在
   `UIAbilityContext` 继承链上根本不存在，全 SDK 无单参数重载。
   改用 `abilityAccessCtrl.createAtManager().requestPermissionsFromUser(ctx, perms)`。

已排除的虚惊：`GeneratedPluginRegistrant.registerWith` 为空是正常的（只登记外部插件），
自己的通道在 `EntryAbility.configureFlutterEngine` 里手工注册，确实注册了。


