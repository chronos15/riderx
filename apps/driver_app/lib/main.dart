import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';
import 'app.dart';
import 'core/config/app_env.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'controllers/auth_controller.dart';
import 'controllers/driver_controller.dart';
import 'controllers/driver_setup_controller.dart';
import 'controllers/map_controller.dart';
import 'controllers/theme_controller.dart';
import 'services/supabase_service.dart';
import 'services/notification_service.dart';
import 'widgets/bootstrap_error_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
  ]);

  try {
    await dotenv.load(fileName: '.env');
  } catch (_) {
    // Permite executar apenas com --dart-define sem depender de FVM ou .env.
  }

  try {
    AppEnv.validateSupabase();
    MapboxOptions.setAccessToken(AppEnv.mapboxAccessToken);
    await SupabaseService.initialize();
    await NotificationService.instance.initialize(appType: 'driver');

    runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthController()),
          ChangeNotifierProvider(create: (_) => DriverController()),
          ChangeNotifierProvider(create: (_) => DriverSetupController()),
          ChangeNotifierProvider(create: (_) => MapController()),
          ChangeNotifierProvider(create: (_) => ThemeController()),
        ],
        child: const DriverApp(),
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
    debugPrint('Falha ao iniciar o Rider X Motorista: $error\n$stackTrace');
    runApp(
      const BootstrapErrorApp(
        title: 'Não foi possível iniciar o Rider X Motorista',
        message: 'Um serviço essencial não respondeu durante a inicialização.',
      ),
    );
  }
}
