import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../models/ride_model.dart';
import '../../models/ride_request_model.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/status_badge.dart';
import 'ride_detail_page.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final RideService service = RideService();
  late Future<_HistoryData> future;
  final Set<String> _cancelling = <String>{};

  @override
  void initState() {
    super.initState();
    future = _load();
  }

  Future<_HistoryData> _load() async {
    final results = await Future.wait<dynamic>([
      service.history(),
      service.scheduledRides(),
    ]);
    final rides = List<RideModel>.from(results[0] as List);
    final scheduled =
        List<RideRequestModel>.from(results[1] as List);
    scheduled.sort((a, b) {
      final aDate = a.scheduledFor ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bDate = b.scheduledFor ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bDate.compareTo(aDate);
    });
    return _HistoryData(rides: rides, scheduled: scheduled);
  }

  Future<void> _refresh() async {
    setState(() => future = _load());
    await future;
  }

  Future<void> _cancelScheduled(RideRequestModel request) async {
    if (_cancelling.contains(request.id)) return;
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

    setState(() => _cancelling.add(request.id));
    try {
      await service.respondScheduledRide(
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
      if (mounted) setState(() => _cancelling.remove(request.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico')),
      body: FutureBuilder<_HistoryData>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const AppListSkeleton(itemCount: 5);
          }

          if (snapshot.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Não foi possível carregar',
              message: snapshot.error.toString(),
            );
          }

          final data = snapshot.data ?? const _HistoryData();
          if (data.rides.isEmpty && data.scheduled.isEmpty) {
            return const EmptyState(
              icon: Icons.route_rounded,
              title: 'Nenhuma corrida por aqui',
              message:
                  'Suas viagens agendadas e anteriores aparecerão nesta tela.',
            );
          }

          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(18),
              children: [
                if (data.scheduled.isNotEmpty) ...[
                  Text(
                    'Agendadas',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  for (final request in data.scheduled) ...[
                    _ScheduledRideCard(
                      request: request,
                      cancelling: _cancelling.contains(request.id),
                      onCancel: request.status == 'scheduled'
                          ? () => _cancelScheduled(request)
                          : null,
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 14),
                ],
                if (data.rides.isNotEmpty) ...[
                  Text(
                    'Anteriores',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  for (final ride in data.rides) ...[
                    _RideHistoryCard(ride: ride),
                    const SizedBox(height: 10),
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

class _HistoryData {
  final List<RideModel> rides;
  final List<RideRequestModel> scheduled;

  const _HistoryData({
    this.rides = const <RideModel>[],
    this.scheduled = const <RideRequestModel>[],
  });
}

class _ScheduledRideCard extends StatelessWidget {
  final RideRequestModel request;
  final bool cancelling;
  final VoidCallback? onCancel;

  const _ScheduledRideCard({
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
            '${date.month.toString().padLeft(2, '0')}/'
            '${date.year} às '
            '${date.hour.toString().padLeft(2, '0')}:'
            '${date.minute.toString().padLeft(2, '0')}';
    return AppCard(
      padding: const EdgeInsets.all(15),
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
              StatusBadge(
                label: _scheduledStatusLabel(request.status),
                color: _scheduledStatusColor(request.status),
                icon: Icons.calendar_month_rounded,
              ),
            ],
          ),
          const SizedBox(height: 10),
          _RouteLine(
            icon: Icons.trip_origin_rounded,
            text: request.pickupAddress ?? 'Origem não informada',
          ),
          const SizedBox(height: 7),
          _RouteLine(
            icon: Icons.location_on_rounded,
            text: request.destinationAddress ?? 'Destino não informado',
          ),
          if ((request.passengerName ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 9),
            _RouteLine(
              icon: Icons.person_outline_rounded,
              text: 'Passageiro: ${request.passengerName}',
            ),
          ],
          if (onCancel != null) ...[
            const SizedBox(height: 14),
            AppButton(
              label: 'Cancelar agendamento',
              icon: Icons.event_busy_rounded,
              variant: AppButtonVariant.secondary,
              loading: cancelling,
              onPressed: cancelling ? null : onCancel,
            ),
          ],
        ],
      ),
    );
  }
}

class _RideHistoryCard extends StatelessWidget {
  final RideModel ride;

  const _RideHistoryCard({required this.ride});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => RideDetailPage(rideId: ride.id)),
      ),
      child: AppCard(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    ride.destinationAddress ?? 'Destino não informado',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                StatusBadge(
                  label: _rideStatusLabel(ride.status),
                  color: _rideStatusColor(ride.status),
                  icon: Icons.route_rounded,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              ride.pickupAddress ?? 'Origem não informada',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _Info(
                    icon: Icons.payments_rounded,
                    label: ride.finalPrice == null
                        ? 'Valor indisponível'
                        : 'R\$ ${ride.finalPrice!.toStringAsFixed(2).replaceAll('.', ',')}',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Info(
                    icon: Icons.credit_card_rounded,
                    label: _paymentLabel(
                      ride.paymentMethod,
                      ride.paymentStatus,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RouteLine extends StatelessWidget {
  final IconData icon;
  final String text;

  const _RouteLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, size: 17, color: AppTheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
}

String _scheduledStatusLabel(String status) {
  switch (status) {
    case 'scheduled':
      return 'Agendada';
    case 'cancelled':
      return 'Cancelada';
    case 'expired':
      return 'Expirada';
    default:
      return status;
  }
}

Color _scheduledStatusColor(String status) {
  switch (status) {
    case 'scheduled':
      return const Color(0xFF2563EB);
    case 'cancelled':
      return const Color(0xFFDC2626);
    case 'expired':
      return const Color(0xFFD97706);
    default:
      return AppTheme.primary;
  }
}

String _rideStatusLabel(String status) {
  switch (status) {
    case 'completed':
      return 'Finalizada';
    case 'cancelled':
      return 'Cancelada';
    case 'in_progress':
      return 'Em viagem';
    default:
      return status;
  }
}

Color _rideStatusColor(String status) {
  switch (status) {
    case 'completed':
      return const Color(0xFF16A34A);
    case 'cancelled':
      return const Color(0xFFDC2626);
    default:
      return AppTheme.primary;
  }
}

String _paymentLabel(String? method, String? status) {
  final m = switch (method) {
    'pix' => 'Pix',
    'card' => 'Cartão',
    _ => 'Dinheiro',
  };
  final s = status == 'paid' ? 'Pago' : 'Pendente';
  return '$m · $s';
}

class _Info extends StatelessWidget {
  final IconData icon;
  final String label;

  const _Info({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: AppTheme.primary.withOpacity(.055),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          children: [
            Icon(icon, size: 17, color: AppTheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppTheme.textColor(context),
                    ),
              ),
            ),
          ],
        ),
      );
}
