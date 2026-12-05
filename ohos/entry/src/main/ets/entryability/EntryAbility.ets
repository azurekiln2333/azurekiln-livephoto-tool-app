
import { FlutterAbility, FlutterEngine, MethodChannel } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import LivePhotoPlugin from '../plugins/LivePhotoPlugin';

export default class EntryAbility extends FlutterAbility {
  private livePhotoChannel: MethodChannel | null = null;

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)

    // 注册动态照片原生通道（文件选择 / 另存为 / 相册接口）
    this.livePhotoChannel = new MethodChannel(flutterEngine.dartExecutor, 'livephoto/native');
    this.livePhotoChannel.setMethodCallHandler(new LivePhotoPlugin(this.context));
  }

  onDestroy() {
    if (this.livePhotoChannel != null) {
      this.livePhotoChannel.setMethodCallHandler(null);
      this.livePhotoChannel = null;
    }
    super.onDestroy();
  }
}
