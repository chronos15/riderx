import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:provider/provider.dart';
import 'app.dart';
import 'core/config/app_env.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'controllers/auth_controller.dart';
import 'controllers/ride_controller.dart';
import 'controllers/map_controller.dart';
import 'controllers/theme_controller.dart';
import 'services/supabase_service.dart';
import 'services/notification_service.dart';
import 'services/ride_tracking_activity_service.dart';
import 'widgets/bootstrap_error_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FirebaseMessaging.onBackgroundMessage(riderXClientFirebaseBackgroundHandler);
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
  ]);
  await SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: SystemUiOverlay.values,
  );

  try {
    try {
      await dotenv.load(fileName: '.env');
    } catch (_) {
      // Permite executar com --dart-define e mantém uma tela de erro amigável
      // quando o arquivo local não está presente.
    }

    AppEnv.validate();
    MapboxOptions.setAccessToken(AppEnv.mapboxAccessToken);
    await SupabaseService.initialize();
    await NotificationService.instance.initialize(appType: 'client');
    await RideTrackingActivityService.instance.initialize();

    runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthController()),
          ChangeNotifierProvider(create: (_) => RideController()),
          ChangeNotifierProvider(create: (_) => MapController()),
          ChangeNotifierProvider(create: (_) => ThemeController()),
        ],
        child: const ClientApp(),
      ),
    );
  } on AppConfigurationException catch (error) {
    runApp(
      BootstrapErrorApp(
        title: 'Configuração do Rider X ausente',
        message: error.message,
      ),
    );
  } catch (error, stackTrace) {
    debugPrint('Falha ao iniciar o Rider X Cliente: $error\n$stackTrace');
    runApp(
      const BootstrapErrorApp(
        title: 'Não foi possível iniciar o Rider X',
        message: 'Um serviço essencial não respondeu durante a inicialização.',
      ),
    );
  }
}
