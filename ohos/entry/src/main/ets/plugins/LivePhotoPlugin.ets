/*
 * 动态照片工坊 —— 鸿蒙原生通道实现。
 *
 * 与 Dart 侧 `lib/platform/media_gateway.dart` 的 `kNativeChannel` 一一对应。
 * 职责：
 *   1. 用系统选择器挑选图片 / 视频，并复制到应用沙箱供 Dart 侧读取；
 *   2. 把合成好的单文件通过系统「另存为」写出；
 *   3. 尝试用官方 MOVING_PHOTO 接口把封面图 + 视频交给系统组装成动态照片资产。
 *
 * 说明：官方相册接口在部分系统版本上需要相册写入授权（或由「保存」安全控件触发），
 * 因此这里对失败做降级处理，由界面提示用户改用「导出单文件」。
 */

import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { dataSharePredicates } from '@kit.ArkData';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'LivePhotoPlugin';
const DOMAIN: number = 0xF100;
const CHANNEL_NAME: string = 'livephoto/native';
const SANDBOX_DIR: string = 'livephoto';
const READ_MEDIA_PERMISSION: Permissions = 'ohos.permission.READ_IMAGEVIDEO';

/** 选择器返回的文件信息。 */
interface PickedEntry {
  path: string;
  name: string;
  size: number;
}

/** 沙箱目录信息。 */
interface DirEntry {
  filesDir: string;
  cacheDir: string;
}

/** 从系统相册一次选中的动态照片：图片与视频同时带回。 */
interface LivePhotoPickEntry {
  imagePath: string;
  videoPath: string;
  name: string;
}

/**
 * requestMovingPhoto 的资源处理器。
 *
 * 官方接口只保证 `onDataPrepared` 会回调，所以用它把结果桥接回 Promise。
 */
class MovingPhotoHandler
  implements photoAccessHelper.MediaAssetDataHandler<photoAccessHelper.MovingPhoto> {
  private settle: ((value: photoAccessHelper.MovingPhoto) => void) | null = null;

  readonly ready: Promise<photoAccessHelper.MovingPhoto>;

  constructor() {
    this.ready = new Promise<photoAccessHelper.MovingPhoto>(
      (resolve: (value: photoAccessHelper.MovingPhoto) => void) => {
        this.settle = resolve;
      });
  }

  onDataPrepared(movingPhoto: photoAccessHelper.MovingPhoto): void {
    if (movingPhoto !== undefined && this.settle !== null) {
      const settle = this.settle;
      this.settle = null;
      settle(movingPhoto);
    }
  }
}

export default class LivePhotoPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private abilityContext: common.UIAbilityContext;
  private permissionRequested: boolean = false;

  constructor(context: common.UIAbilityContext) {
    this.abilityContext = context;
  }

  getUniqueClassName(): string {
    return TAG;
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    if (this.channel !== null) {
      this.channel.setMethodCallHandler(null);
      this.channel = null;
    }
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'getAppDirs':
        result.success(this.handleGetAppDirs());
        break;
      case 'pickMedia':
        this.handlePickMedia(call, result);
        break;
      case 'pickLivePhoto':
        this.handlePickLivePhoto(result);
        break;
      case 'readFile':
        this.handleReadFile(call, result);
        break;
      case 'writeTempFile':
        this.handleWriteTempFile(call, result);
        break;
      case 'saveFile':
        this.handleSaveFile(call, result);
        break;
      case 'writeToDirectory':
        this.handleWriteToDirectory(call, result);
        break;
      case 'saveToAlbum':
        this.handleSaveToAlbum(call, result);
        break;
      case 'clearTemp':
        this.handleClearTemp(result);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  // ------------------------------------------------------------------
  // 目录与文件
  // ------------------------------------------------------------------

  private handleGetAppDirs(): DirEntry {
    return {
      filesDir: this.abilityContext.filesDir,
      cacheDir: this.abilityContext.cacheDir,
    };
  }

  private workDir(): string {
    const dir = `${this.abilityContext.filesDir}/${SANDBOX_DIR}`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    return dir;
  }

  private handleReadFile(call: MethodCall, result: MethodResult): void {
    const path = call.argument('path') as string;
    try {
      const data = this.readBytes(path);
      result.success(data);
    } catch (err) {
      this.fail(result, 'read_failed', `读取文件失败：${this.messageOf(err)}`);
    }
  }

  private handleWriteTempFile(call: MethodCall, result: MethodResult): void {
    const name = call.argument('name') as string;
    const bytes = call.argument('bytes') as Uint8Array;
    try {
      const target = `${this.workDir()}/${this.safeName(name)}`;
      this.writeBytes(target, bytes);
      result.success(target);
    } catch (err) {
      this.fail(result, 'write_failed', `写入临时文件失败：${this.messageOf(err)}`);
    }
  }

  private handleWriteToDirectory(call: MethodCall, result: MethodResult): void {
    const dir = call.argument('dir') as string;
    const name = call.argument('name') as string;
    const bytes = call.argument('bytes') as Uint8Array;
    // 沙箱之外通常不可写，失败时返回 null，由 Dart 侧回落到「另存为」
    try {
      const target = `${dir}/${this.safeName(name)}`;
      this.writeBytes(target, bytes);
      result.success(target);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'writeToDirectory failed: %{public}s', this.messageOf(err));
      result.success(null);
    }
  }

  private handleSaveFile(call: MethodCall, result: MethodResult): void {
    const name = this.safeName(call.argument('name') as string);
    const bytes = call.argument('bytes') as Uint8Array;
    this.saveFileAs(name, bytes)
      .then((uri: string | null) => result.success(uri))
      .catch((err: BusinessError) => {
        this.fail(result, 'save_failed', `保存文件失败：${this.messageOf(err)}`);
      });
  }

  private async saveFileAs(name: string, bytes: Uint8Array): Promise<string | null> {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [name];
    const documentPicker = new picker.DocumentViewPicker(this.abilityContext);
    const uris = await documentPicker.save(options);
    if (uris === undefined || uris.length === 0) {
      return null;
    }
    const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
    try {
      fs.writeSync(file.fd, this.toArrayBuffer(bytes));
    } finally {
      fs.closeSync(file);
    }
    return uris[0];
  }

  private handleClearTemp(result: MethodResult): void {
    try {
      const dir = `${this.abilityContext.filesDir}/${SANDBOX_DIR}`;
      if (fs.accessSync(dir)) {
        fs.rmdirSync(dir);
      }
      result.success(true);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'clearTemp failed: %{public}s', this.messageOf(err));
      result.success(false);
    }
  }

  // ------------------------------------------------------------------
  // 选择媒体
  // ------------------------------------------------------------------

  private handlePickMedia(call: MethodCall, result: MethodResult): void {
    const kind = (call.argument('kind') as string) ?? 'image';
    const maxCount = (call.argument('maxCount') as number) ?? 1;
    this.ensureMediaPermission()
      .then(() => this.pickMedia(kind, maxCount))
      .then((entries: PickedEntry[]) => result.success(entries))
      .catch((err: BusinessError) => {
        this.fail(result, 'pick_failed', `选择文件失败：${this.messageOf(err)}`);
      });
  }

  /** 首次使用时申请媒体读取权限；被拒绝也不阻断流程（选择器自带临时授权）。 */
  private async ensureMediaPermission(): Promise<void> {
    if (this.permissionRequested) {
      return;
    }
    this.permissionRequested = true;
    try {
      const permissions: Permissions[] = [READ_MEDIA_PERMISSION];
      // UIAbilityContext 上没有 requestPermissionsFromUser（它继承的
      // application/Context 不声明这个方法），必须走 AtManager。
      const atManager = abilityAccessCtrl.createAtManager();
      const result = await atManager.requestPermissionsFromUser(this.abilityContext, permissions);
      hilog.info(DOMAIN, TAG, 'permission result: %{public}s',
        JSON.stringify(result.authResults));
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'requestPermissions failed: %{public}s', this.messageOf(err));
    }
  }

  private async pickMedia(kind: string, maxCount: number): Promise<PickedEntry[]> {
    const options = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = kind === 'video'
      ? photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE
      : photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = maxCount;
    // PhotoViewPicker 不提供带 context 的构造函数：SDK 里
    // @ohos.file.photoAccessHelper 的 PhotoViewPicker 只声明了 select()，
    // @ohos.file.picker 的那个也只有无参构造函数。传 context 过不了编译。
    const viewPicker = new photoAccessHelper.PhotoViewPicker();
    const selection = await viewPicker.select(options);
    const uris: string[] = selection.photoUris ?? [];

    const dir = this.workDir();
    const entries: PickedEntry[] = [];
    for (let i = 0; i < uris.length; i++) {
      const name = this.fileNameOf(uris[i]);
      const dest = `${dir}/pick_${Date.now()}_${i}_${name}`;
      const src = fs.openSync(uris[i], fs.OpenMode.READ_ONLY);
      try {
        fs.copyFileSync(src.fd, dest);
      } finally {
        fs.closeSync(src);
      }
      entries.push({
        path: dest,
        name: name,
        size: fs.statSync(dest).size,
      });
    }
    return entries;
  }

  // ------------------------------------------------------------------
  // 从系统相册一次性选择动态照片（同时拿到 JPG 与 MP4）
  // ------------------------------------------------------------------

  private handlePickLivePhoto(result: MethodResult): void {
    this.pickLivePhoto()
      .then((entry: LivePhotoPickEntry | null) => result.success(entry))
      .catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'pickLivePhoto failed: %{public}s', this.messageOf(err));
        result.error('pick_live_photo_failed', this.messageOf(err), null);
      });
  }

  /**
   * 选择器按「动态照片」过滤，一次选择即可同时拿到 JPG 与 MP4。
   *
   * 流程：URI → PhotoAsset → MovingPhoto → requestContent 导出图片与视频。
   * 与 pickMedia 的区别：pickMedia 只能按 IMAGE_TYPE / VIDEO_TYPE 各选一次，
   * 用户要手动挑两遍；这里由系统把动态照片的两个资源一起交给我们。
   */
  private async pickLivePhoto(): Promise<LivePhotoPickEntry | null> {
    const options = new photoAccessHelper.PhotoSelectOptions();
    // 关键：MOVING_PHOTO_IMAGE_TYPE 只列出动态照片
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.MOVING_PHOTO_IMAGE_TYPE;
    options.maxSelectNumber = 1;
    // 同上：无参构造
    const viewPicker = new photoAccessHelper.PhotoViewPicker();
    const selection = await viewPicker.select(options);
    const uris: string[] = selection.photoUris ?? [];
    if (uris.length === 0) {
      return null;
    }
    const uri: string = uris[0];

    // 1. URI → PhotoAsset
    const helper = photoAccessHelper.getPhotoAccessHelper(this.abilityContext);
    const predicates = new dataSharePredicates.DataSharePredicates();
    predicates.equalTo(photoAccessHelper.PhotoKeys.URI, uri);
    const fetchOption: photoAccessHelper.FetchOptions = {
      fetchColumns: [],
      predicates: predicates,
    };
    const fetchResult = await helper.getAssets(fetchOption);
    const asset = await fetchResult.getFirstObject();

    // 2. PhotoAsset → MovingPhoto
    // 官方接口返回的 requestId 只表示请求被受理，真正的对象走 onDataPrepared 回调，
    // 因此用 handler.ready 桥接。加超时是为了避免系统不回调时界面一直转圈。
    const handler = new MovingPhotoHandler();
    await photoAccessHelper.MediaAssetManager.requestMovingPhoto(
      this.abilityContext,
      asset,
      { deliveryMode: photoAccessHelper.DeliveryMode.FAST_MODE },
      handler,
    );
    let timer: number = -1;
    const timeout = new Promise<photoAccessHelper.MovingPhoto>(
      (resolve: (value: photoAccessHelper.MovingPhoto) => void,
        reject: (reason: Error) => void) => {
        timer = setTimeout(() => reject(new Error('请求动态照片超时')), 15000);
      });
    const movingPhoto =
      await Promise.race<photoAccessHelper.MovingPhoto>([handler.ready, timeout]);
    clearTimeout(timer);

    // 3. 一次性导出图片与视频到沙箱
    const stamp = Date.now();
    const base = this.baseNameOf(uri);
    const stem = base.length > 0 ? base : `live_${stamp}`;
    const imagePath = `${this.workDir()}/live_${stamp}_${stem}.jpg`;
    const videoPath = `${this.workDir()}/live_${stamp}_${stem}.mp4`;
    await movingPhoto.requestContent(imagePath, videoPath);

    return { imagePath: imagePath, videoPath: videoPath, name: stem };
  }

  // ------------------------------------------------------------------
  // 保存为系统相册中的动态照片
  // ------------------------------------------------------------------

  private handleSaveToAlbum(call: MethodCall, result: MethodResult): void {
    const imagePath = call.argument('imagePath') as string;
    const videoPath = call.argument('videoPath') as string;
    this.saveToAlbum(imagePath, videoPath)
      .then((uri: string | null) => result.success(uri))
      .catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'saveToAlbum failed: %{public}s', this.messageOf(err));
        // 权限不足等情况统一返回 null，由 Dart 侧提示改用单文件导出
        result.success(null);
      });
  }

  private async saveToAlbum(imagePath: string, videoPath: string): Promise<string | null> {
    const helper = photoAccessHelper.getPhotoAccessHelper(this.abilityContext);
    const createOptions: photoAccessHelper.CreateOptions = {
      title: this.baseNameOf(imagePath),
      subtype: photoAccessHelper.PhotoSubtype.MOVING_PHOTO,
    };
    const request = photoAccessHelper.MediaAssetChangeRequest.createAssetRequest(
      this.abilityContext,
      photoAccessHelper.PhotoType.IMAGE,
      'jpg',
      createOptions,
    );
    request.addResource(
      photoAccessHelper.ResourceType.IMAGE_RESOURCE,
      this.readArrayBuffer(imagePath),
    );
    request.addResource(
      photoAccessHelper.ResourceType.VIDEO_RESOURCE,
      this.readArrayBuffer(videoPath),
    );
    await helper.applyChanges(request);
    return request.getAsset().uri;
  }

  // ------------------------------------------------------------------
  // 工具方法
  // ------------------------------------------------------------------

  private readBytes(path: string): Uint8Array {
    const stat = fs.statSync(path);
    const buffer = new ArrayBuffer(stat.size);
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      fs.readSync(file.fd, buffer);
    } finally {
      fs.closeSync(file);
    }
    return new Uint8Array(buffer);
  }

  private readArrayBuffer(path: string): ArrayBuffer {
    const stat = fs.statSync(path);
    const buffer = new ArrayBuffer(stat.size);
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      fs.readSync(file.fd, buffer);
    } finally {
      fs.closeSync(file);
    }
    return buffer;
  }

  private writeBytes(path: string, bytes: Uint8Array): void {
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
    try {
      fs.writeSync(file.fd, this.toArrayBuffer(bytes));
    } finally {
      fs.closeSync(file);
    }
  }

  /** Uint8Array 可能只是某个大 ArrayBuffer 的视图，写出前裁成独立缓冲。 */
  private toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
    if (bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength) {
      return bytes.buffer as ArrayBuffer;
    }
    return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
  }

  private fileNameOf(uri: string): string {
    const parts = uri.split('/');
    const last = parts[parts.length - 1];
    return this.safeName(decodeURIComponent(last));
  }

  private baseNameOf(path: string): string {
    const name = this.fileNameOf(path);
    const dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /** 去掉路径分隔符与非法字符，避免拼接出越界路径。 */
  private safeName(name: string): string {
    const cleaned = name.replace(/[\\/:*?"<>|]+/g, '_').trim();
    return cleaned.length === 0 ? `file_${Date.now()}` : cleaned;
  }

  private messageOf(err: Object): string {
    const error = err as BusinessError;
    return error && error.message ? `${error.code}: ${error.message}` : JSON.stringify(err);
  }

  private fail(result: MethodResult, code: string, message: string): void {
    hilog.error(DOMAIN, TAG, '%{public}s', message);
    result.error(code, message, null);
  }
}
