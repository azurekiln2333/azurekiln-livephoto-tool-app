import 'package:flutter/material.dart';

import 'app.dart';
import 'platform/media_gateway.dart';
import 'state/app_state.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final MediaGateway gateway = createMediaGateway();
  final AppState state = AppState(gateway);
  runApp(LivePhotoApp(state: state));
}
