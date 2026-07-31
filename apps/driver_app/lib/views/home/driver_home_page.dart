import 'package:flutter/material.dart';
import 'package:uber_driver_app/core/maps/app_lat_lng.dart';
import 'package:provider/provider.dart';
import '../../controllers/driver_controller.dart';
import '../../controllers/driver_setup_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_map_view.dart';
import '../../services/native_mapbox_navigation_service.dart';
import 'driver_discover_page.dart';
import 'driver_documents_page.dart';
import 'driver_inbox_page.dart';
import 'driver_menu_page.dart';
import 'driver_operation_page.dart';
import 'earnings_page.dart';
import 'settings_page.dart';

class DriverHomePage extends StatefulWidget {
  const DriverHomePage({super.key});

  @override
  State<DriverHomePage> createState() => _DriverHomePageState();
}

class _DriverHomePageState extends State<DriverHomePage> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DriverController>().loadDriverState(silent: true);
      context.read<DriverSetupController>().load(silent: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();

    if (controller.activeRide != null || controller.incomingOffer != null) {
      return const DriverOperationPage();
    }

    final pages = <Widget>[
      DriverDashboardPage(onOpenTab: (index) => setState(() => _index = index)),
      const DriverDiscoverPage(),
      const EarningsPage(embedded: true),
      const DriverInboxPage(),
      DriverMenuPage(onOpenTab: (index) => setState(() => _index = index)),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) => setState(() => _index = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Página inicial',
          ),
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore_rounded),
            label: 'Descubra',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: 'Ganhos',
          ),
          NavigationDestination(
            icon: Icon(Icons.mail_outline_rounded),
            selectedIcon: Icon(Icons.mail_rounded),
            label: 'Caixa de entrada',
          ),
          NavigationDestination(
            icon: Icon(Icons.menu_rounded),
            selectedIcon: Icon(Icons.menu_open_rounded),
            label: 'Menu',
          ),
        ],
      ),
    );
  }
}

class DriverDashboardPage extends StatelessWidget {
  final ValueChanged<int> onOpenTab;
  const DriverDashboardPage({super.key, required this.onOpenTab});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final setup = context.watch<DriverSetupController>();
    final isDark = AppTheme.isDark(context);
    final current = controller.currentPosition?.toLatLng();
    final approved = controller.approved;
    final online = controller.online;

    return SafeArea(
      bottom: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 132),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _RoundIconButton(
                          icon: Icons.shield_outlined,
                          color: AppTheme.primary,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const DriverDocumentsPage(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _RoundIconButton(
                          icon: Icons.tune_rounded,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SettingsPage(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text(
                      approved
                          ? online
                              ? 'Você está online'
                              : 'Pronto para dirigir?'
                          : 'Não é possível ficar\nonline',
                      style: Theme.of(context).textTheme.displaySmall,
                    ),
                    const SizedBox(height: 22),
                    _RequirementCard(controller: controller, setup: setup),
                    if (controller.error != null) ...[
                      const SizedBox(height: 12),
                      _InlineMessage(
                        message: controller.error!,
                        error: true,
                      ),
                    ],
                    if (setup.error != null) ...[
                      const SizedBox(height: 12),
                      _InlineMessage(message: setup.error!, error: true),
                    ],
                    const SizedBox(height: 24),
                    _MapPreviewCard(current: current),
                    const SizedBox(height: 28),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Oportunidades',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                        _RoundIconButton(
                          icon: Icons.arrow_forward_rounded,
                          onTap: () => onOpenTab(1),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _OpportunityCard(
                      icon: Icons.schedule_rounded,
                      title: 'Horários com mais demanda',
                      subtitle: online
                          ? 'Continue online para receber chamadas próximas.'
                          : 'Fique online para visualizar oportunidades na região.',
                    ),
                    const SizedBox(height: 12),
                    _OpportunityCard(
                      icon: Icons.workspace_premium_outlined,
                      title: 'Mantenha seus documentos em dia',
                      subtitle: approved
                          ? 'Sua conta está apta para receber viagens.'
                          : setup.allRequirementsUploaded
                              ? 'Seu cadastro está aguardando análise.'
                              : 'Conclua ${setup.missingCount} pendência(s) para enviar à análise.',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const DriverDocumentsPage(),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ],
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 18,
            child: SafeArea(
              top: false,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(58),
                  backgroundColor: online
                      ? (isDark ? const Color(0xFFF0F0F0) : AppTheme.ink)
                      : AppTheme.primary,
                  foregroundColor: online
                      ? (isDark ? AppTheme.ink : Colors.white)
                      : Colors.white,
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                onPressed: controller.onlineLoading
                    ? null
                    : () async {
                        if (!approved) {
                          await showModalBottomSheet<void>(
                            context: context,
                            showDragHandle: true,
                            isScrollControlled: true,
                            builder: (_) => _ApprovalRequiredSheet(setup: setup),
                          );
                          return;
                        }
                        await context
                            .read<DriverController>()
                            .setOnline(!online);
                      },
                icon: controller.onlineLoading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: online
                              ? (isDark ? Colors.black : Colors.white)
                              : Colors.white,
                        ),
                      )
                    : Icon(
                        online
                            ? Icons.power_settings_new_rounded
                            : Icons.directions_car_filled_rounded,
                      ),
                label: Text(
                  controller.onlineLoading
                      ? controller.matchingMessage ?? 'Aguarde…'
                      : online
                          ? 'Ficar offline'
                          : 'Ficar online',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ApprovalRequiredSheet extends StatelessWidget {
  final DriverSetupController setup;
  const _ApprovalRequiredSheet({required this.setup});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Conclua seu cadastro',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 10),
            Text(
              setup.allRequirementsUploaded
                  ? 'Seus dados foram enviados. Aguarde a aprovação do administrador para ficar online.'
                  : 'Cadastre um veículo e envie os documentos obrigatórios para análise.',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 22),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const DriverDocumentsPage(),
                  ),
                );
              },
              child: const Text('Ver pendências'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RequirementCard extends StatelessWidget {
  final DriverController controller;
  final DriverSetupController setup;
  const _RequirementCard({required this.controller, required this.setup});

  @override
  Widget build(BuildContext context) {
    final approved = controller.approved;
    final online = controller.online;
    final isDark = AppTheme.isDark(context);
    final bg = approved
        ? (isDark ? const Color(0xFF132218) : const Color(0xFFEDF8F0))
        : (isDark ? const Color(0xFF241617) : const Color(0xFFFFF0F0));
    final accent =
        approved ? const Color(0xFF2A9D55) : const Color(0xFFC84A58);
    final actionCount = setup.missingCount + setup.pendingCount;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const DriverDocumentsPage()),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 18, 18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      approved
                          ? online
                              ? 'Recebendo solicitações'
                              : 'Conta pronta para dirigir'
                          : actionCount > 0
                              ? 'Ações necessárias ($actionCount)'
                              : 'Cadastro em análise',
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontSize: 18),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      approved
                          ? online
                              ? 'Sua localização está sendo atualizada em tempo real.'
                              : 'Você pode ficar online quando quiser.'
                          : setup.allRequirementsUploaded
                              ? 'Você será avisado após a análise.'
                              : 'Ficar online quando resolvido',
                      style: Theme.of(context)
                          .textTheme
                          .bodyLarge
                          ?.copyWith(color: accent),
                    ),
                  ],
                ),
              ),
              Icon(
                approved ? Icons.check_rounded : Icons.add_rounded,
                size: 34,
                color: AppTheme.textColor(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapPreviewCard extends StatelessWidget {
  final LatLng? current;
  const _MapPreviewCard({required this.current});

  Future<void> _openExpandedMap(BuildContext context) async {
    final navigation = const NativeMapboxNavigationService();

    if (!navigation.isSupportedPlatform || !await navigation.isAvailable()) {
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const DriverFullMapPage()),
      );
      return;
    }

    final controller = context.read<DriverController>();
    try {
      final result = await navigation.startFreeDrive(
        originLat: current?.latitude,
        originLng: current?.longitude,
        originBearing: controller.mapVehicleBearing,
        darkTheme: AppTheme.isDark(context),
      );
      if (!result.completed && result.reason != null) {
        throw NativeMapboxNavigationException(
          code: 'free_drive_failed',
          message: 'Não foi possível abrir o Free Drive (${result.reason}).',
        );
      }
    } on NativeMapboxNavigationException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Não foi possível abrir o Free Drive.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1.18,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: AppMapView(
                currentPosition: current,
                routePoints: const [],
                showRoute: false,
                showPickupMarker: false,
                showDestinationMarker: false,
                showVehicleMarker: false,
                bottomPadding: 0,
              ),
            ),
            Positioned(
              right: 16,
              top: 16,
              child: _RoundIconButton(
                icon: Icons.open_in_full_rounded,
                onTap: () => _openExpandedMap(context),
              ),
            ),
            if (current == null)
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppTheme.cardColor(context).withOpacity(.96),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Toque em expandir para abrir o Free Drive.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class DriverFullMapPage extends StatefulWidget {
  const DriverFullMapPage({super.key});

  @override
  State<DriverFullMapPage> createState() => _DriverFullMapPageState();
}

class _DriverFullMapPageState extends State<DriverFullMapPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.read<DriverController>().currentPosition == null) {
        context.read<DriverController>().refreshCurrentLocation();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DriverController>();
    final current = controller.currentPosition?.toLatLng();

    return Scaffold(
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            AppMapView(
              key: const ValueKey('full-driver-map'),
              currentPosition: current,
              vehiclePosition: current,
              vehicleBearing: controller.mapVehicleBearing,
              vehicleSpeedMps: controller.currentSpeedMps ?? 0,
              showVehicleMarker: current != null,
              vehicleType: 'car',
              followVehicle: true,
              bottomPadding: 110,
              showPickupMarker: false,
              showDestinationMarker: false,
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _RoundIconButton(
                    icon: Icons.arrow_back_rounded,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 18,
              bottom: 126,
              child: _RoundIconButton(
                icon: controller.locationLoading
                    ? Icons.hourglass_top_rounded
                    : Icons.my_location_rounded,
                onTap: controller.locationLoading
                    ? () {}
                    : () => context
                        .read<DriverController>()
                        .refreshCurrentLocation(),
              ),
            ),
            Positioned(
              left: 18,
              right: 18,
              bottom: 18,
              child: SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppTheme.cardColor(context),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppTheme.borderColor(context)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.gps_fixed_rounded),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          current == null
                              ? 'Obtendo sua localização…'
                              : controller.currentPosition?.address ??
                                  'Localização atual',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (controller.online)
                        const _OnlineDot(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OnlineDot extends StatelessWidget {
  const _OnlineDot();

  @override
  Widget build(BuildContext context) => Container(
        width: 12,
        height: 12,
        decoration: const BoxDecoration(
          color: Color(0xFF20B15A),
          shape: BoxShape.circle,
        ),
      );
}

class _OpportunityCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  const _OpportunityCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.cardColor(context),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.borderColor(context)),
          ),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: AppTheme.softCardColor(context),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineMessage extends StatelessWidget {
  final String message;
  final bool error;
  const _InlineMessage({required this.message, this.error = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: error
              ? (AppTheme.isDark(context)
                  ? const Color(0xFF2B1718)
                  : const Color(0xFFFFEEEE))
              : AppTheme.softCardColor(context),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(
              error ? Icons.error_outline_rounded : Icons.info_outline_rounded,
              color: error ? const Color(0xFFC84A58) : AppTheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
      );
}

class _RoundIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;
  const _RoundIconButton({required this.icon, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.softCardColor(context),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 54,
          height: 54,
          child: Icon(icon, color: color ?? AppTheme.iconColor(context)),
        ),
      ),
    );
  }
}
