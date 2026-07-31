import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../models/ride_model.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/status_badge.dart';
import 'ride_rating_page.dart';
import 'payment_receipt_page.dart';
import 'support_page.dart';

class RideDetailPage extends StatefulWidget {
  final String rideId;
  const RideDetailPage({super.key, required this.rideId});

  @override
  State<RideDetailPage> createState() => _RideDetailPageState();
}

class _RideDetailPageState extends State<RideDetailPage> {
  final RideService service = RideService();
  late Future<Map<String, dynamic>> future;
  late Future<List<Map<String, dynamic>>> timelineFuture;

  @override
  void initState() {
    super.initState();
    future = service.rideDetail(widget.rideId);
    timelineFuture = service.rideTimeline(widget.rideId);
  }

  Future<void> _openPayment() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaymentReceiptPage(rideId: widget.rideId),
      ),
    );
    if (!mounted) return;
    setState(() {
      future = service.rideDetail(widget.rideId);
      timelineFuture = service.rideTimeline(widget.rideId);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Detalhe da corrida')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const AppDetailSkeleton();
          }
          if (snapshot.hasError || snapshot.data == null) {
            return EmptyState(icon: Icons.cloud_off_rounded, title: 'Não foi possível carregar', message: snapshot.error?.toString() ?? 'Tente novamente.');
          }
          final data = snapshot.data!;
          final ride = RideModel.fromMap(Map<String, dynamic>.from(data['ride'] as Map));
          final driverProfile = data['driver_profile'] is Map ? Map<String, dynamic>.from(data['driver_profile'] as Map) : <String, dynamic>{};
          final vehicle = data['vehicle'] is Map ? Map<String, dynamic>.from(data['vehicle'] as Map) : <String, dynamic>{};
          final rated = data['my_rating'] is Map && (data['my_rating'] as Map).isNotEmpty;

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(children: [
                Expanded(child: Text('Resumo da viagem', style: Theme.of(context).textTheme.titleLarge)),
                StatusBadge(label: _statusLabel(ride.status), color: _statusColor(ride.status), icon: Icons.route_rounded),
              ]),
              const SizedBox(height: 14),
              AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _RouteLine(icon: Icons.radio_button_checked_rounded, title: ride.pickupAddress ?? 'Origem', color: AppTheme.primary),
                Padding(padding: const EdgeInsets.only(left: 10), child: Container(height: 24, width: 1, color: AppTheme.primary.withOpacity(.25))),
                _RouteLine(icon: Icons.location_on_rounded, title: ride.destinationAddress ?? 'Destino', color: AppTheme.iconColor(context)),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: _Metric(label: 'Valor', value: ride.finalPrice == null ? '—' : 'R\$ ${ride.finalPrice!.toStringAsFixed(2).replaceAll('.', ',')}')),
                  const SizedBox(width: 10),
                  Expanded(child: _Metric(label: 'Pagamento', value: _paymentLabel(ride.paymentMethod, ride.paymentStatus))),
                ]),
                if ((ride.cancellationFee ?? 0) > 0) ...[
                  const SizedBox(height: 10),
                  _Metric(label: 'Taxa de cancelamento', value: 'R\$ ${ride.cancellationFee!.toStringAsFixed(2).replaceAll('.', ',')} · ${ride.cancellationFeeStatus ?? 'pendente'}'),
                ],
              ])),
              const SizedBox(height: 12),
              AppCard(child: Row(children: [
                Container(height: 48, width: 48, decoration: BoxDecoration(color: AppTheme.primary.withOpacity(.08), borderRadius: BorderRadius.circular(16)), child: const Icon(Icons.person_rounded, color: AppTheme.primary)),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(driverProfile['name']?.toString() ?? 'Motorista', style: Theme.of(context).textTheme.titleMedium),
                  Text('${vehicle['brand'] ?? 'Veículo'} ${vehicle['model'] ?? ''} · ${vehicle['plate'] ?? 'Placa'}', style: Theme.of(context).textTheme.bodyMedium),
                ])),
              ])),
              if (ride.earlyFinish) ...[
                const SizedBox(height: 12),
                AppCard(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.flag_outlined, color: Color(0xFFD97706)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Finalização antes do destino',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${ride.distanceToDestinationM?.toStringAsFixed(0) ?? '—'} m restantes · ${_finishReason(ride.finishReasonCode)}'
                              '${ride.finishReasonText?.isNotEmpty == true ? '\n${ride.finishReasonText}' : ''}',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text('Linha do tempo', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: timelineFuture,
                builder: (context, timelineSnapshot) {
                  final items = timelineSnapshot.data ?? const <Map<String, dynamic>>[];
                  if (timelineSnapshot.connectionState == ConnectionState.waiting) {
                    return const AppShimmer(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(height: 14),
                          SizedBox(height: 10),
                          SkeletonBox(width: 230, height: 12),
                          SizedBox(height: 16),
                          SkeletonBox(height: 14),
                        ],
                      ),
                    );
                  }
                  if (items.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return AppCard(
                    child: Column(
                      children: [
                        for (var i = 0; i < items.length; i++) ...[
                          _TimelineItem(item: items[i]),
                          if (i < items.length - 1) const Divider(height: 20),
                        ],
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              if (ride.status == 'completed')
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppButton(
                      label: ride.paymentStatus == 'paid'
                          ? 'Ver comprovante'
                          : 'Resolver pagamento',
                      icon: ride.paymentStatus == 'paid'
                          ? Icons.verified_rounded
                          : Icons.account_balance_wallet_outlined,
                      onPressed: _openPayment,
                    ),
                    const SizedBox(height: 10),
                    AppButton(
                      label: rated ? 'Avaliação enviada' : 'Avaliar motorista',
                      icon: rated ? Icons.check_rounded : Icons.star_rounded,
                      variant: AppButtonVariant.secondary,
                      onPressed: rated ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RideRatingPage(rideId: ride.id))),
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              AppButton(label: 'Ajuda com esta corrida', icon: Icons.support_agent_rounded, variant: AppButtonVariant.secondary, onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupportPage(rideId: ride.id)))),
            ],
          );
        },
      ),
    );
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'completed': return 'Finalizada';
      case 'cancelled': return 'Cancelada';
      case 'in_progress': return 'Em andamento';
      case 'driver_arrived': return 'Motorista chegou';
      case 'driver_arriving': return 'Motorista a caminho';
      default: return 'Ativa';
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'completed': return const Color(0xFF16A34A);
      case 'cancelled': return const Color(0xFFDC2626);
      default: return AppTheme.primary;
    }
  }

  String _paymentLabel(String? method, String? status) {
    final m = switch (method) { 'pix' => 'Pix', 'card' => 'Cartão', _ => 'Dinheiro' };
    final s = switch (status) {
      'paid' => 'pago',
      'refunded' => 'estornado',
      'failed' => 'não aprovado',
      'pending_cash' => 'aguardando motorista',
      _ => 'pendente',
    };
    return '$m · $s';
  }

  String _finishReason(String? code) => switch (code) {
    'client_requested' => 'Cliente solicitou',
    'other' => 'Outros',
    _ => 'Motivo não informado',
  };
}

class _TimelineItem extends StatelessWidget {
  final Map<String, dynamic> item;
  const _TimelineItem({required this.item});

  @override
  Widget build(BuildContext context) {
    final status = item['new_status']?.toString() ?? '';
    final createdAt = DateTime.tryParse('${item['created_at'] ?? ''}')?.toLocal();
    final time = createdAt == null
        ? ''
        : '${createdAt.hour.toString().padLeft(2, '0')}:${createdAt.minute.toString().padLeft(2, '0')}';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppTheme.primary.withOpacity(.09),
            shape: BoxShape.circle,
          ),
          child: Icon(_icon(status), color: AppTheme.primary, size: 16),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_label(status), style: const TextStyle(fontWeight: FontWeight.w400)),
              if (time.isNotEmpty) Text(time, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }

  static String _label(String status) {
    switch (status) {
      case 'searching': return 'Corrida solicitada';
      case 'driver_arriving': return 'Motorista aceitou';
      case 'driver_arrived': return 'Motorista chegou';
      case 'in_progress': return 'Embarque confirmado';
      case 'completed': return 'Corrida finalizada';
      case 'finish_audit': return 'Finalização e distância registradas';
      case 'cancelled': return 'Corrida cancelada';
      case 'safety_incident': return 'Incidente de segurança registrado';
      case 'cancellation_details': return 'Motivo e taxa de cancelamento registrados';
      case 'expired': return 'Busca expirada';
      default: return status;
    }
  }

  static IconData _icon(String status) {
    switch (status) {
      case 'searching': return Icons.radar_rounded;
      case 'driver_arriving': return Icons.local_taxi_rounded;
      case 'driver_arrived': return Icons.person_pin_circle_rounded;
      case 'in_progress': return Icons.route_rounded;
      case 'completed': return Icons.check_rounded;
      case 'finish_audit': return Icons.flag_outlined;
      case 'cancelled': return Icons.close_rounded;
      case 'safety_incident': return Icons.shield_outlined;
      case 'cancellation_details': return Icons.receipt_long_outlined;
      default: return Icons.circle_outlined;
    }
  }
}

class _RouteLine extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color color;
  const _RouteLine({required this.icon, required this.title, required this.color});

  @override
  Widget build(BuildContext context) => Row(children: [
    Icon(icon, color: color, size: 20),
    const SizedBox(width: 12),
    Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w300, fontSize: 14, color: AppTheme.textColor(context)))),
  ]);
}

class _Metric extends StatelessWidget {
  final String label;
  final String value;
  const _Metric({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: AppTheme.primary.withOpacity(.055), borderRadius: BorderRadius.circular(16)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 3),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w400)),
    ]),
  );
}
