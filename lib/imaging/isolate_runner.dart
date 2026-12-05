import 'dart:isolate';
import 'dart:typed_data';

import 'imaging_models.dart';

/// 把 CPU 密集的图片处理挪到后台 isolate，避免界面僵住。
///
/// 一张 12MP 的照片做一次 cubic 缩放要几百毫秒，同步跑在 UI isolate 上会让界面
/// 完全冻结 —— 连「正在处理…」的转圈都不会动，因为那一帧要等事件循环让出来才画。
///
/// **水印不能走这里**：文字水印要用 `dart:ui` 排版，而 `dart:ui` 只能在 UI
/// isolate 上使用。水印本身是异步的（要等 `Picture.toImage()`），
/// 它的耗时主要在光栅化上，留在主 isolate 是可以接受的。
///
/// 能否用 isolate 只探测一次：有些受限运行环境不允许创建 isolate，
/// 与其每次调用都失败一次再退回同步（会白白多跑一遍大图），不如先探一次并记住。
bool? _isolatesUsable;

/// 探测时真的传一个自定义对象过去再传回来。
///
/// 「能起 isolate」和「能把结果对象传回来」是两件事，所以探针要跑完整的往返，
/// 而不是简单地 `Isolate.run(() => true)`。
Future<bool> _probe() async {
  if (_isolatesUsable != null) return _isolatesUsable!;
  try {
    final ImagingResult probe = await Isolate.run(
      () => ImagingResult(
        bytes: Uint8List(4),
        outputName: 'probe',
        width: 1,
        height: 1,
        format: OutputFormat.jpeg,
        inputSize: 0,
      ),
    );
    _isolatesUsable = probe.outputName == 'probe';
  } catch (_) {
    _isolatesUsable = false;
  }
  return _isolatesUsable!;
}

/// 在后台 isolate 上执行 [body]；环境不支持时退回同步执行。
///
/// 业务异常会**原样抛出**，不会被当成「isolate 不可用」再跑一遍 ——
/// 那会让大图白跑两次，还会把真正的错误信息盖掉。
Future<T> offload<T>(T Function() body) async {
  if (await _probe()) return Isolate.run(body);
  return body();
}
