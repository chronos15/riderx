import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/theme_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/tax_document_utils.dart';
import '../../models/profile_model.dart';
import '../../models/ride_model.dart';
import '../../models/ride_request_model.dart';
import '../../services/auth_service.dart';
import '../../services/profile_service.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_skeleton.dart';
import '../auth/login_page.dart';
import 'payment_methods_page.dart';
import 'ride_detail_page.dart';
import 'ride_safety_page.dart';
import 'settings_page.dart';
import 'support_page.dart';

Color _surface(BuildContext context) => AppTheme.cardColor(context);
Color _soft(BuildContext context) => AppTheme.softCardColor(context);
Color _text(BuildContext context) => AppTheme.textColor(context);
Color _muted(BuildContext context) => AppTheme.mutedColor(context);
Color _border(BuildContext context) => AppTheme.borderColor(context);

class ClientOptionsTab extends StatelessWidget {
  final ValueChanged<String> onTrip;
  const ClientOptionsTab({super.key, required this.onTrip});

  @override
  Widget build(BuildContext context) {
    final items = <_OptionData>[
      _OptionData('Viagem', 'assets/vehicles/car_top.png', () => onTrip('x_compact')),
      _OptionData('Moto', 'assets/vehicles/moto_top.png', () => onTrip('x_moto')),
      _OptionData.icon('Reserve', Icons.calendar_month_rounded, () => onTrip('x_comfort')),
      _OptionData.icon('Enviar itens', Icons.local_shipping_outlined, () => _comingSoon(context, 'Envio de itens')),
      _OptionData.icon('Para empresas', Icons.business_center_outlined, () => _comingSoon(context, 'Perfil corporativo')),
    ];

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 130),
        children: [
          Text('Opções', style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 32),
          Text(
            'Vá para onde quiser, peça o que precisar',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(height: 1.28),
          ),
          const SizedBox(height: 30),
          Row(
            children: [
              Expanded(child: SizedBox(height: 160, child: _OptionCard(data: items[0]))),
              const SizedBox(width: 14),
              Expanded(child: SizedBox(height: 160, child: _OptionCard(data: items[2]))),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: SizedBox(height: 154, child: _OptionCard(data: items[1], compact: true))),
              const SizedBox(width: 12),
              Expanded(child: SizedBox(height: 154, child: _OptionCard(data: items[3], compact: true))),
              const SizedBox(width: 12),
              Expanded(child: SizedBox(height: 154, child: _OptionCard(data: items[4], compact: true))),
            ],
          ),
        ],
      ),
    );
  }
}

class _OptionData {
  final String label;
  final String? asset;
  final IconData? icon;
  final VoidCallback onTap;
  const _OptionData(this.label, this.asset, this.onTap) : icon = null;
  const _OptionData.icon(this.label, this.icon, this.onTap) : asset = null;
}

class _OptionCard extends StatelessWidget {
  final _OptionData data;
  final bool compact;
  const _OptionCard({required this.data, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _soft(context),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: data.onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Center(
                  child: data.asset != null
                      ? Image.asset(data.asset!, width: compact ? 62 : 96, height: compact ? 48 : 62, fit: BoxFit.contain)
                      : Icon(data.icon, size: compact ? 38 : 48, color: _text(context)),
                ),
              ),
              Text(data.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: compact ? Theme.of(context).textTheme.titleSmall : Theme.of(context).textTheme.titleMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class ClientActivityTab extends StatefulWidget {
  const ClientActivityTab({super.key});

  @override
  State<ClientActivityTab> createState() => _ClientActivityTabState();
}

class _ClientActivityTabState extends State<ClientActivityTab> {
  final RideService _service = RideService();
  final Set<String> _cancellingScheduled = <String>{};
  late Future<_ClientActivityData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_ClientActivityData> _load() async {
    final results = await Future.wait<dynamic>([
      _service.history(),
      _service.scheduledRides(),
    ]);
    final rides = List<RideModel>.from(results[0] as List)
      ..sort((a, b) {
        final aDate = a.finishedAt ??
            a.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final bDate = b.finishedAt ??
            b.createdAt ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return bDate.compareTo(aDate);
      });
    final scheduled =
        List<RideRequestModel>.from(results[1] as List)
          ..sort((a, b) {
            final aDate =
                a.scheduledFor ?? DateTime.fromMillisecondsSinceEpoch(0);
            final bDate =
                b.scheduledFor ?? DateTime.fromMillisecondsSinceEpoch(0);
            return bDate.compareTo(aDate);
          });
    return _ClientActivityData(rides: rides, scheduled: scheduled);
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  Future<void> _cancelScheduled(RideRequestModel request) async {
    if (_cancellingScheduled.contains(request.id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancelar agendamento?'),
        content: Text(
          'A viagem para ${request.destinationAddress ?? 'o destino escolhido'} '
          'será removida da sua agenda.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Cancelar viagem'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _cancellingScheduled.add(request.id));
    try {
      await _service.respondScheduledRide(
        rideRequestId: request.id,
        keep: false,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Agendamento cancelado.')),
      );
      await _refresh();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error.toString().replaceAll('Exception:', '').trim(),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _cancellingScheduled.remove(request.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: FutureBuilder<_ClientActivityData>(
        future: _future,
        builder: (context, snapshot) {
          final data = snapshot.data ?? const _ClientActivityData();
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 130),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Atividade',
                        style: Theme.of(context).textTheme.headlineLarge,
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: () => _refresh(),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 30),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const AppShimmer(
                    child: Column(
                      children: [
                        SkeletonBox(height: 176, radius: 22),
                        SizedBox(height: 14),
                        SkeletonBox(height: 88, radius: 18),
                        SizedBox(height: 14),
                        SkeletonBox(height: 88, radius: 18),
                      ],
                    ),
                  )
                else if (snapshot.hasError)
                  _MessageState(
                    icon: Icons.cloud_off_outlined,
                    title: 'Não foi possível carregar',
                    message: '${snapshot.error}',
                  )
                else if (data.rides.isEmpty && data.scheduled.isEmpty)
                  const _MessageState(
                    icon: Icons.navigation_outlined,
                    title: 'Nada ainda',
                    message:
                        'Suas viagens agendadas e anteriores aparecerão aqui.',
                  )
                else ...[
                  if (data.scheduled.isNotEmpty) ...[
                    Text(
                      'Agendadas',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 18),
                    for (final request in data.scheduled)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _ScheduledActivityCard(
                          request: request,
                          cancelling:
                              _cancellingScheduled.contains(request.id),
                          onCancel: request.status == 'scheduled'
                              ? () => _cancelScheduled(request)
                              : null,
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                  if (data.rides.isNotEmpty) ...[
                    Text(
                      'Anteriores',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 18),
                    ...List.generate(data.rides.length, (index) {
                      final ride = data.rides[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: index == 0
                            ? _FeaturedActivityRideCard(ride: ride)
                            : _ActivityRideListTile(ride: ride),
                      );
                    }),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ClientActivityData {
  final List<RideModel> rides;
  final List<RideRequestModel> scheduled;

  const _ClientActivityData({
    this.rides = const <RideModel>[],
    this.scheduled = const <RideRequestModel>[],
  });
}

class _ScheduledActivityCard extends StatelessWidget {
  final RideRequestModel request;
  final bool cancelling;
  final VoidCallback? onCancel;

  const _ScheduledActivityCard({
    required this.request,
    required this.cancelling,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final date = request.scheduledFor;
    final dateLabel = date == null
        ? 'Data não informada'
        : '${date.day.toString().padLeft(2, '0')}/'
            '${date.month.toString().padLeft(2, '0')}/${date.year} · '
            '${date.hour.toString().padLeft(2, '0')}:'
            '${date.minute.toString().padLeft(2, '0')}';
    final statusLabel = switch (request.status) {
      'scheduled' => 'Agendada',
      'cancelled' => 'Cancelada',
      'expired' => 'Expirada',
      _ => request.status,
    };

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surface(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  dateLabel,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: request.status == 'scheduled'
                      ? AppTheme.primary.withOpacity(.10)
                      : _soft(context),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  statusLabel,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ScheduledRouteLine(
            icon: Icons.trip_origin_rounded,
            label: request.pickupAddress ?? 'Origem não informada',
          ),
          const SizedBox(height: 8),
          _ScheduledRouteLine(
            icon: Icons.location_on_rounded,
            label: request.destinationAddress ?? 'Destino não informado',
          ),
          if ((request.passengerName ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            _ScheduledRouteLine(
              icon: Icons.person_outline_rounded,
              label: 'Passageiro: ${request.passengerName}',
            ),
          ],
          if (onCancel != null) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: cancelling ? null : onCancel,
                icon: cancelling
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.event_busy_rounded),
                label: const Text('Cancelar agendamento'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ScheduledRouteLine extends StatelessWidget {
  final IconData icon;
  final String label;

  const _ScheduledRouteLine({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, size: 17, color: AppTheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
}

class _FeaturedActivityRideCard extends StatelessWidget {
  final RideModel ride;
  const _FeaturedActivityRideCard({required this.ride});

  @override
  Widget build(BuildContext context) {
    final date = ride.finishedAt ?? ride.createdAt;
    final dateLabel = date == null
        ? 'Data não informada'
        : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')} · ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final price = ride.finalPrice == null
        ? 'Valor pendente'
        : 'R\$ ${ride.finalPrice!.toStringAsFixed(2).replaceAll('.', ',')}';
    final isMoto = (ride.vehicleCategory ?? '').contains('moto');

    return Material(
      color: _surface(context),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => RideDetailPage(rideId: ride.id)),
        ),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _border(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 150,
                decoration: BoxDecoration(
                  color: _soft(context),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(child: CustomPaint(painter: _MiniRoutePainter(isDark: AppTheme.isDark(context)))),
                    Center(
                      child: Icon(Icons.route_rounded, size: 44, color: _text(context)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                ride.destinationAddress ?? 'Destino não informado',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(dateLabel, style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 4),
              Text('$price · ${isMoto ? 'Moto' : 'Viagem'}', style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
      ),
    );
  }
}


class _ActivityRideListTile extends StatelessWidget {
  final RideModel ride;
  const _ActivityRideListTile({required this.ride});

  @override
  Widget build(BuildContext context) {
    final date = ride.finishedAt ?? ride.createdAt;
    final dateLabel = date == null
        ? 'Data não informada'
        : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')} · ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final price = ride.finalPrice == null
        ? 'Valor pendente'
        : 'R\$ ${ride.finalPrice!.toStringAsFixed(2).replaceAll('.', ',')}';
    final isMoto = (ride.vehicleCategory ?? '').toLowerCase().contains('moto');

    return Material(
      color: _surface(context),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => RideDetailPage(rideId: ride.id)),
        ),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _border(context)),
          ),
          child: Row(
            children: [
              Container(
                width: 70,
                height: 70,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _soft(context),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Image.asset(
                  isMoto ? 'assets/vehicles/moto_top.png' : 'assets/vehicles/car_top.png',
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ride.destinationAddress ?? 'Destino não informado',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(dateLabel, style: Theme.of(context).textTheme.bodyMedium),
                    const SizedBox(height: 4),
                    Text(
                      '$price · ${isMoto ? 'Moto' : 'Viagem'}',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: _muted(context)),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniRoutePainter extends CustomPainter {
  final bool isDark;
  const _MiniRoutePainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final road = Paint()
      ..color = isDark ? const Color(0xFF3B414B) : const Color(0xFFD5DAE2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (var i = 0; i < 7; i++) {
      final y = size.height * (i + 1) / 8;
      canvas.drawLine(Offset(0, y), Offset(size.width, y - 20), road);
    }
    for (var i = 0; i < 5; i++) {
      final x = size.width * (i + 1) / 6;
      canvas.drawLine(Offset(x, 0), Offset(x - 30, size.height), road);
    }
    final route = Paint()
      ..color = isDark ? Colors.white : Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(size.width * .28, size.height * .78)
      ..lineTo(size.width * .52, size.height * .58)
      ..lineTo(size.width * .48, size.height * .30)
      ..lineTo(size.width * .72, size.height * .18);
    canvas.drawPath(path, route);
  }

  @override
  bool shouldRepaint(covariant _MiniRoutePainter oldDelegate) => oldDelegate.isDark != isDark;
}

class ClientAccountTab extends StatefulWidget {
  const ClientAccountTab({super.key});

  @override
  State<ClientAccountTab> createState() => _ClientAccountTabState();
}

class _ClientAccountTabState extends State<ClientAccountTab> {
  late Future<ProfileModel?> _profile;

  @override
  void initState() {
    super.initState();
    _profile = ProfileService().getCurrentProfile();
  }

  void _reloadProfile() {
    setState(() {
      _profile = ProfileService().getCurrentProfile();
    });
  }

  Future<void> _openAccountManager({int initialTab = 0}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ClientAccountManagementPage(initialTab: initialTab),
      ),
    );
    if (mounted) _reloadProfile();
  }

  @override
  Widget build(BuildContext context) {
    final email = AuthService().currentUser?.email ?? 'cliente@email.com';
    return SafeArea(
      bottom: false,
      child: FutureBuilder<ProfileModel?>(
        future: _profile,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          final name = profile?.name?.trim().isNotEmpty == true ? profile!.name! : 'Cliente';
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 130),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: Theme.of(context).textTheme.headlineLarge),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: const [
                            _SmallBadge(icon: Icons.star_rounded, label: '5.0'),
                            _SmallBadge(icon: Icons.verified_rounded, label: 'Verificado'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  _Avatar(url: profile?.avatarUrl, size: 88),
                ],
              ),
              const SizedBox(height: 26),
              _ProfileSelector(name: 'Perfil Pessoal'),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(child: _QuickAccountCard(icon: Icons.support_agent_rounded, label: 'Ajuda', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SupportPage())))),
                  const SizedBox(width: 12),
                  Expanded(child: _QuickAccountCard(icon: Icons.account_balance_wallet_outlined, label: 'Carteira', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PaymentMethodsPage())))),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _QuickAccountCard(icon: Icons.shield_outlined, label: 'Segurança', onTap: () => _openAccountManager(initialTab: 2))),
                  const SizedBox(width: 12),
                  Expanded(child: _QuickAccountCard(icon: Icons.mail_outline_rounded, label: 'Mensagens', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SupportPage())))),
                ],
              ),
              const SizedBox(height: 22),
              _AccountFeatureCard(
                icon: Icons.health_and_safety_outlined,
                title: 'Checagem de segurança',
                subtitle: 'Revise informações e recursos para fazer viagens mais seguras.',
                trailing: const _ProgressRing(label: '1/5'),
                onTap: () => _openAccountManager(initialTab: 2),
              ),
              const SizedBox(height: 14),
              _AccountFeatureCard(
                icon: Icons.eco_outlined,
                title: 'Redução estimada de CO₂',
                subtitle: 'Acompanhe o impacto de viagens em categorias sustentáveis.',
                trailing: Text('0 g', style: Theme.of(context).textTheme.headlineSmall),
                onTap: () => _comingSoon(context, 'Sustentabilidade'),
              ),
              const SizedBox(height: 22),
              _AccountListTile(icon: Icons.family_restroom_rounded, title: 'Família', subtitle: 'Gerencie perfis e pessoas de confiança', onTap: () => _comingSoon(context, 'Família')),
              _AccountListTile(icon: Icons.settings_outlined, title: 'Configurações', subtitle: 'Tema, idioma e preferências do aplicativo', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()))),
              _AccountListTile(icon: Icons.phone_android_rounded, title: 'Modo simples', subtitle: 'Uma experiência com navegação simplificada', onTap: () => _comingSoon(context, 'Modo simples')),
              _AccountListTile(icon: Icons.card_giftcard_rounded, title: 'Enviar um presente', subtitle: 'Compartilhe créditos e viagens', onTap: () => _comingSoon(context, 'Presentes')),
              _AccountListTile(icon: Icons.drive_eta_rounded, title: 'Ganhe dinheiro dirigindo', subtitle: 'Conheça o aplicativo do motorista', onTap: () => _comingSoon(context, 'Seja motorista')),
              _AccountListTile(icon: Icons.group_outlined, title: 'Grupos salvos', subtitle: 'Organize pessoas e destinos recorrentes', onTap: () => _comingSoon(context, 'Grupos salvos')),
              _AccountListTile(icon: Icons.business_center_outlined, title: 'Perfil corporativo', subtitle: 'Gerencie viagens para empresas', onTap: () => _comingSoon(context, 'Perfil corporativo')),
              _AccountListTile(icon: Icons.emoji_events_outlined, title: 'Vantagens de parceiros', subtitle: 'Benefícios disponíveis para sua conta', onTap: () => _comingSoon(context, 'Vantagens')),
              _AccountListTile(icon: Icons.person_add_alt_rounded, title: 'Indique amigos', subtitle: 'Compartilhe o aplicativo', onTap: () => _comingSoon(context, 'Indicações')),
              _AccountListTile(icon: Icons.manage_accounts_outlined, title: 'Gerenciar conta', subtitle: email, onTap: () => _openAccountManager()),
              _AccountListTile(icon: Icons.info_outline_rounded, title: 'Jurídico', subtitle: 'Termos, privacidade e informações', onTap: () => _openAccountManager(initialTab: 3)),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () async {
                  await AuthService().signOut();
                  if (!context.mounted) return;
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const LoginPage()),
                    (_) => false,
                  );
                },
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Sair da conta'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class ClientAccountManagementPage extends StatefulWidget {
  final int initialTab;
  const ClientAccountManagementPage({super.key, this.initialTab = 0});

  @override
  State<ClientAccountManagementPage> createState() => _ClientAccountManagementPageState();
}

class _ClientAccountManagementPageState extends State<ClientAccountManagementPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late Future<ProfileModel?> _profile;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this, initialIndex: widget.initialTab.clamp(0, 3) as int);
    _profile = ProfileService().getCurrentProfile();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _reloadProfile() {
    setState(() {
      _profile = ProfileService().getCurrentProfile();
    });
  }

  Future<void> _editProfileField({
    required String title,
    required String initialValue,
    required bool phone,
  }) async {
    var draft = initialValue;
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initialValue,
          autofocus: true,
          keyboardType: phone ? TextInputType.phone : TextInputType.name,
          decoration: InputDecoration(labelText: title),
          onChanged: (text) => draft = text,
          onFieldSubmitted: (text) => Navigator.of(dialogContext).pop(text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(draft.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (value == null || value.trim().isEmpty || !mounted) return;
    try {
      await ProfileService().updateCurrentProfile(
        name: phone ? null : value.trim(),
        phone: phone ? value.trim() : null,
      );
      if (!mounted) return;
      _reloadProfile();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Dados atualizados.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _setTaxDocument() async {
    var draft = '';
    String? validationError;
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Cadastrar CPF ou CNPJ'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Esse dado será usado nos pagamentos e não poderá ser alterado depois de confirmado.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: const [TaxDocumentInputFormatter()],
                decoration: InputDecoration(
                  labelText: 'CPF ou CNPJ',
                  hintText: '000.000.000-00',
                  errorText: validationError,
                  prefixIcon: const Icon(Icons.badge_outlined),
                ),
                onChanged: (text) {
                  draft = text;
                  if (validationError != null) {
                    setDialogState(() => validationError = null);
                  }
                },
                onFieldSubmitted: (_) {
                  if (!TaxDocumentUtils.isValid(draft)) {
                    setDialogState(() => validationError = 'Documento inválido.');
                    return;
                  }
                  Navigator.of(dialogContext).pop(draft);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (!TaxDocumentUtils.isValid(draft)) {
                  setDialogState(() => validationError = 'Documento inválido.');
                  return;
                }
                Navigator.of(dialogContext).pop(draft);
              },
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ),
    );
    if (value == null || !mounted) return;
    try {
      await ProfileService().setTaxDocumentOnce(value);
      if (!mounted) return;
      _reloadProfile();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Documento cadastrado e protegido.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _editEmail(String initialValue) async {
    var draft = initialValue;
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Alterar e-mail'),
        content: TextFormField(
          initialValue: initialValue,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Novo e-mail'),
          onChanged: (text) => draft = text,
          onFieldSubmitted: (text) => Navigator.of(dialogContext).pop(text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(draft.trim()),
            child: const Text('Atualizar'),
          ),
        ],
      ),
    );
    if (value == null || value.trim().isEmpty || !mounted) return;
    try {
      await ProfileService().updateEmail(value.trim());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Confirme a alteração pelo e-mail enviado.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _editPassword() async {
    var draft = '';
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Alterar senha'),
        content: TextFormField(
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Nova senha'),
          onChanged: (text) => draft = text,
          onFieldSubmitted: (text) => Navigator.of(dialogContext).pop(text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(draft),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (value == null || value.isEmpty || !mounted) return;
    try {
      await ProfileService().updatePassword(value);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Senha atualizada.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Conta'),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: const [
            Tab(text: 'Página inicial'),
            Tab(text: 'Dados pessoais'),
            Tab(text: 'Segurança'),
            Tab(text: 'Privacidade e dados'),
          ],
        ),
      ),
      body: FutureBuilder<ProfileModel?>(
        future: _profile,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          final email = AuthService().currentUser?.email ?? '-';
          final name = profile?.name?.trim().isNotEmpty == true ? profile!.name! : 'Cliente';
          return TabBarView(
            controller: _tabs,
            children: [
              _AccountOverview(name: name, email: email, profile: profile, tabs: _tabs),
              _PersonalDataTab(
                name: name,
                email: email,
                profile: profile,
                onEditName: () => _editProfileField(title: 'Nome', initialValue: name, phone: false),
                onEditPhone: () => _editProfileField(title: 'Telefone', initialValue: profile?.phone ?? '', phone: true),
                onEditEmail: () => _editEmail(email),
                onSetTaxDocument: _setTaxDocument,
              ),
              _SecurityTab(onEditPassword: _editPassword),
              const _PrivacyTab(),
            ],
          );
        },
      ),
    );
  }
}

class _AccountOverview extends StatelessWidget {
  final String name;
  final String email;
  final ProfileModel? profile;
  final TabController tabs;
  const _AccountOverview({required this.name, required this.email, required this.profile, required this.tabs});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      children: [
        Center(child: _Avatar(url: profile?.avatarUrl, size: 112)),
        const SizedBox(height: 16),
        Text(name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(email, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 10),
        const Center(child: _SmallBadge(icon: Icons.verified_rounded, label: 'Verificado')),
        const SizedBox(height: 30),
        Row(
          children: [
            Expanded(child: _OverviewButton(icon: Icons.person_outline_rounded, label: 'Dados pessoais', onTap: () => tabs.animateTo(1))),
            const SizedBox(width: 10),
            Expanded(child: _OverviewButton(icon: Icons.shield_outlined, label: 'Segurança', onTap: () => tabs.animateTo(2))),
            const SizedBox(width: 10),
            Expanded(child: _OverviewButton(icon: Icons.lock_outline_rounded, label: 'Privacidade e dados', onTap: () => tabs.animateTo(3))),
          ],
        ),
        const SizedBox(height: 34),
        Text('Sugestões', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(color: _surface(context), borderRadius: BorderRadius.circular(18), border: Border.all(color: _border(context))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Conclua a confirmação da sua conta', style: Theme.of(context).textTheme.headlineSmall)),
                  const Icon(Icons.badge_outlined, size: 48),
                ],
              ),
              const SizedBox(height: 14),
              Text('Complete seus dados para aumentar a segurança da conta e das viagens.', style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: 18),
              FilledButton.tonal(onPressed: () => tabs.animateTo(1), child: const Text('Começar a verificação')),
            ],
          ),
        ),
      ],
    );
  }
}

class _PersonalDataTab extends StatelessWidget {
  final String name;
  final String email;
  final ProfileModel? profile;
  final VoidCallback onEditName;
  final VoidCallback onEditPhone;
  final VoidCallback onEditEmail;
  final VoidCallback onSetTaxDocument;

  const _PersonalDataTab({
    required this.name,
    required this.email,
    required this.profile,
    required this.onEditName,
    required this.onEditPhone,
    required this.onEditEmail,
    required this.onSetTaxDocument,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      children: [
        Text('Informações pessoais', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 24),
        _Avatar(url: profile?.avatarUrl, size: 112),
        const SizedBox(height: 24),
        _DetailRow(title: 'Nome', value: name, onTap: onEditName),
        _DetailRow(title: 'Gênero', value: 'Não informado', onTap: () => _comingSoon(context, 'Editar gênero')),
        _DetailRow(title: 'Número de telefone', value: profile?.phone ?? 'Adicionar telefone', verified: profile?.phone != null, onTap: onEditPhone),
        _DetailRow(title: 'E-mail', value: email, verified: true, onTap: onEditEmail),
        _DetailRow(
          title: profile?.taxDocumentType ?? 'CPF ou CNPJ',
          value: profile?.formattedTaxDocument ?? 'Cadastrar documento',
          verified: profile?.formattedTaxDocument != null,
          locked: profile?.formattedTaxDocument != null,
          onTap: profile?.formattedTaxDocument == null ? onSetTaxDocument : null,
        ),
        _DetailRow(title: 'Verificação de identidade', value: 'Adicione seu documento de identidade', onTap: () => _comingSoon(context, 'Verificação de identidade')),
        _DetailRow(title: 'Idioma', value: 'Idioma do dispositivo', onTap: () => _comingSoon(context, 'Idioma')),
      ],
    );
  }
}

class _SecurityTab extends StatelessWidget {
  final VoidCallback onEditPassword;
  const _SecurityTab({required this.onEditPassword});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      children: [
        Text('Segurança', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 34),
        Text('Fazer login', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 14),
        _DetailRow(title: 'Chaves de acesso', value: 'Configure uma chave de acesso', onTap: () => _comingSoon(context, 'Chaves de acesso')),
        _DetailRow(title: 'Senha', value: 'Alterar senha da conta', onTap: onEditPassword),
        _DetailRow(title: 'App de autenticação', value: 'Aumente a segurança da sua conta', onTap: () => _comingSoon(context, 'App de autenticação')),
        _DetailRow(title: 'Verificação em duas etapas', value: 'Adicione uma camada extra de segurança', onTap: () => _comingSoon(context, 'Verificação em duas etapas')),
        _DetailRow(title: 'Telefone para recuperação', value: 'Adicione um telefone alternativo', onTap: () => _comingSoon(context, 'Telefone de recuperação')),
        _DetailRow(title: 'Contatos de confiança', value: 'Gerencie pessoas para compartilhar viagens', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RideSafetyPage()))),
      ],
    );
  }
}

class _PrivacyTab extends StatelessWidget {
  const _PrivacyTab();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      children: [
        Text('Privacidade e dados', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 34),
        Text('Privacidade', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        _DetailRow(title: 'Central de privacidade', value: 'Controle seus dados pessoais e como são protegidos', onTap: () => _comingSoon(context, 'Central de privacidade')),
        _DetailRow(title: 'Preferências de comunicação', value: 'Gerencie como o aplicativo entra em contato com você', onTap: () => _comingSoon(context, 'Comunicação')),
        const SizedBox(height: 30),
        Text('Apps de terceiros com acesso à conta', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 14),
        Text('Aplicativos autorizados a acessar a conta aparecerão nesta seção.', style: Theme.of(context).textTheme.bodyLarge),
      ],
    );
  }
}

class ClientSettingsSheet extends StatelessWidget {
  const ClientSettingsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Aparência', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 14),
            SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_rounded), label: Text('Sistema')),
                ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_rounded), label: Text('Claro')),
                ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_rounded), label: Text('Escuro')),
              ],
              selected: {theme.mode},
              onSelectionChanged: (selection) => theme.setMode(selection.first),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  const _SmallBadge({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: _soft(context), borderRadius: BorderRadius.circular(7)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 15, color: _text(context)), const SizedBox(width: 5), Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: _text(context)))]),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String? url;
  final double size;
  const _Avatar({this.url, required this.size});

  @override
  Widget build(BuildContext context) {
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: _soft(context),
      backgroundImage: url != null && url!.isNotEmpty ? NetworkImage(url!) : null,
      child: url == null || url!.isEmpty ? Icon(Icons.person_rounded, size: size * .52, color: _muted(context)) : null,
    );
  }
}

class _ProfileSelector extends StatelessWidget {
  final String name;
  const _ProfileSelector({required this.name});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 88,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(color: _soft(context), borderRadius: BorderRadius.circular(18)),
      child: Row(children: [Expanded(child: Text(name, style: Theme.of(context).textTheme.titleLarge)), const Icon(Icons.person_rounded), const SizedBox(width: 10), const Icon(Icons.keyboard_arrow_down_rounded)]),
    );
  }
}

class _QuickAccountCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _QuickAccountCard({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _soft(context),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(height: 98, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, size: 28), const SizedBox(width: 10), Text(label, style: Theme.of(context).textTheme.titleMedium)])),
      ),
    );
  }
}

class _AccountFeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback onTap;
  const _AccountFeatureCard({required this.icon, required this.title, required this.subtitle, required this.trailing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _surface(context),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: _border(context))),
          child: Row(children: [Icon(icon, size: 28), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: Theme.of(context).textTheme.titleLarge), const SizedBox(height: 7), Text(subtitle, style: Theme.of(context).textTheme.bodyLarge)])), const SizedBox(width: 12), trailing]),
        ),
      ),
    );
  }
}

class _ProgressRing extends StatelessWidget {
  final String label;
  const _ProgressRing({required this.label});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 58,
      height: 58,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CircularProgressIndicator(value: .2, strokeWidth: 7, backgroundColor: _border(context), color: Theme.of(context).colorScheme.primary),
          Text(label, style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }
}

class _AccountListTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _AccountListTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 6),
      onTap: onTap,
      leading: Icon(icon, color: _text(context)),
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Icon(Icons.chevron_right_rounded, color: _muted(context)),
    );
  }
}

class _OverviewButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _OverviewButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _soft(context),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 18),
          child: Column(children: [Icon(icon, size: 30), const SizedBox(height: 10), Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelLarge)]),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String title;
  final String value;
  final bool verified;
  final bool locked;
  final VoidCallback? onTap;

  const _DetailRow({
    required this.title,
    required this.value,
    this.verified = false,
    this.locked = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _border(context))),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          value,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                      if (verified) ...[
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: Color(0xFF3F8F65),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              locked ? Icons.lock_outline_rounded : Icons.chevron_right_rounded,
              color: _muted(context),
              size: locked ? 19 : 24,
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  const _MessageState({required this.icon, required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 100, horizontal: 28),
      child: Column(children: [Icon(icon, size: 58), const SizedBox(height: 22), Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall), const SizedBox(height: 12), Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge)]),
    );
  }
}

void _comingSoon(BuildContext context, String feature) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('$feature será disponibilizado em uma próxima atualização.')));
}
