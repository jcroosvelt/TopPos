import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'app/app.dart';
import 'core/config/app_config.dart';
import 'features/system_status/presentation/system_status_providers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // URLs sans « # » sur le Web (nécessite la réécriture vers index.html, voir vercel.json).
  usePathUrlStrategy();

  final config = AppConfig.fromEnvironment(isReleaseMode: kReleaseMode);

  runApp(
    ProviderScope(
      overrides: [appConfigProvider.overrideWithValue(config)],
      child: const TopPosApp(),
    ),
  );
}
