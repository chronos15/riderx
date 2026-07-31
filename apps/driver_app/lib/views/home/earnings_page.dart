import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../models/ride_model.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_skeleton.dart';
import 'stripe_connect_page.dart';
import 'driver_wallet_page.dart';

class EarningsPage extends StatefulWidget {
  final bool embedded;
  const EarningsPage({super.key, this.embedded = false});

  @override
  State<EarningsPage> createState() => _EarningsPageState();
}

class _EarningsPageState extends State<EarningsPage> {
  final RideService service = RideService();
  late Future<Map<String, dynamic>> future;

  @override
  void initState() {
    super.initState();
    future = service.earningsSummary();
  }

  @override
  Widget build(BuildContext context) {
    final content = FutureBuilder<Map<String, dynamic>>(
      future: future,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState == ConnectionState.waiting;
        if (loading) {
          return AppDetailSkeleton(
            padding: EdgeInsets.fromLTRB(
              24,
              widget.embedded ? 24 : 8,
              24,
              44,
            ),
          );
        }
        final data = snapshot.data ?? const <String, dynamic>{};
        final total = num.tryParse('${data['today_total'] ?? 0}') ?? 0;
        final platform = num.tryParse('${data['today_platform_fee'] ?? 0}') ?? 0;
        final ridesCount = int.tryParse('${data['today_rides'] ?? 0}') ?? 0;
        final wallet = data['wallet'] is Map
            ? Map<String, dynamic>.from(data['wallet'] as Map)
            : <String, dynamic>{};
        final recent = data['recent_rides'] is List
            ? (data['recent_rides'] as List)
                .map((item) => RideModel.fromMap(Map<String, dynamic>.from(item as Map)))
                .toList()
            : <RideModel>[];
        final today = DateTime.now();
        final weekStart = today.subtract(Duration(days: today.weekday - 1));
        final weekEnd = weekStart.add(const Duration(days: 7));

        return RefreshIndicator(
          onRefresh: () async {
            setState(() => future = service.earningsSummary());
            await future;
          },
          child: ListView(
            padding: EdgeInsets.fromLTRB(24, widget.embedded ? 24 : 8, 24, 44),
            children: [
              Row(
                children: [
                  Expanded(child: Text('Ganhos', style: Theme.of(context).textTheme.displaySmall)),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      backgroundColor: AppTheme.softCardColor(context),
                      foregroundColor: AppTheme.textColor(context),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      showDragHandle: true,
                      builder: (_) => const SafeArea(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(24, 8, 24, 28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Sobre os ganhos', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500)),
                              SizedBox(height: 12),
                              Text('Os valores exibidos consideram as corridas concluídas e a taxa da plataforma. Puxe a tela para atualizar.'),
                            ],
                          ),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.help_rounded, size: 18),
                    label: const Text('Ajuda'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              _EarningsSummaryCard(
                range: '${weekStart.day} de ${_month(weekStart.month)}. - ${weekEnd.day} de ${_month(weekEnd.month)}.',
                total: total,
                loading: loading,
                ridesCount: ridesCount,
              ),
              const SizedBox(height: 28),
              Text('Carteira', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 14),
              if (wallet['enabled'] == true) ...[
                _PlatformWalletCard(
                  value: wallet,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DriverWalletPage()),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              _WalletCard(
                total: total - platform,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const StripeConnectPage()),
                ),
              ),
              const SizedBox(height: 18),
              _PriceBreakdownCard(platform: platform),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 28),
                Text('Últimas viagens', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 10),
                ...recent.take(5).map((ride) => _RecentRideTile(ride: ride)),
              ],
              if (snapshot.hasError) ...[
                const SizedBox(height: 18),
                Text(
                  'Não foi possível atualizar os ganhos agora. Puxe a tela para tentar novamente.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ],
          ),
        );
      },
    );

    if (widget.embedded) {
      return SafeArea(bottom: false, child: content);
    }
    return Scaffold(appBar: AppBar(), body: content);
  }

  static String _month(int month) {
    const months = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];
    return months[month - 1];
  }
}

class _EarningsSummaryCard extends StatelessWidget {
  final String range;
  final num total;
  final bool loading;
  final int ridesCount;
  const _EarningsSummaryCard({required this.range, required this.total, required this.loading, required this.ridesCount});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(range, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 18),
          Text(
            'R\$ ${total.toStringAsFixed(2).replaceAll('.', ',')}',
            style: Theme.of(context).textTheme.displaySmall,
          ),
          const SizedBox(height: 6),
          Text('$ridesCount viagens no período', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.softCardColor(context),
                foregroundColor: AppTheme.textColor(context),
                minimumSize: const Size.fromHeight(54),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                builder: (_) => SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Resumo do período', style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 16),
                        Text('Ganhos: R\$ ${total.toStringAsFixed(2).replaceAll('.', ',')}'),
                        const SizedBox(height: 8),
                        Text('Viagens concluídas: $ridesCount'),
                      ],
                    ),
                  ),
                ),
              ),
              child: const Text('Mais informações'),
            ),
          ),
        ],
      ),
    );
  }
}


class _PlatformWalletCard extends StatelessWidget {
  final Map<String, dynamic> value;
  final VoidCallback onTap;
  const _PlatformWalletCard({required this.value, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final debt = num.tryParse('${value['debt_balance'] ?? value['balance'] ?? 0}') ?? 0;
    final status = '${value['status'] ?? 'normal'}';
    final normalizedDebt = value['debt_balance'] == null && debt < 0 ? debt.abs() : debt;
    final blocked = status == 'blocked';
    final recovery = status == 'recovery_only';
    final warning = status == 'warning';
    final title = blocked
        ? 'Chamadas suspensas'
        : recovery
            ? 'Recuperação digital'
            : warning
                ? 'Saldo próximo do limite'
                : normalizedDebt > 0
                    ? 'Saldo da plataforma'
                    : 'Carteira regular';
    final subtitle = blocked
        ? 'Regularize o saldo ou ative corridas digitais.'
        : recovery
            ? 'Corridas online estão compensando seu saldo.'
            : normalizedDebt > 0
                ? 'Taxas de corridas físicas ainda não compensadas.'
                : 'Nenhum saldo devedor com a plataforma.';
    final tone = blocked
        ? const Color(0xFFB91C1C)
        : warning || recovery
            ? const Color(0xFFB45309)
            : const Color(0xFF15803D);
    return Material(
      color: AppTheme.cardColor(context),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: tone.withOpacity(.35)),
          ),
          child: Row(children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: tone.withOpacity(.12), borderRadius: BorderRadius.circular(15)),
              child: Icon(blocked ? Icons.block_rounded : Icons.account_balance_wallet_rounded, color: tone),
            ),
            const SizedBox(width: 13),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
              if (normalizedDebt > 0) ...[
                const SizedBox(height: 8),
                Text(
                  'Saldo devedor: R\$ ${normalizedDebt.toStringAsFixed(2).replaceAll('.', ',')}',
                  style: TextStyle(fontWeight: FontWeight.w600, color: tone),
                ),
              ],
            ])),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),
      ),
    );
  }
}

class _WalletCard extends StatelessWidget {
  final num total;
  final VoidCallback onTap;
  const _WalletCard({required this.total, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Saldo', style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 18),
          Text('R\$ ${total.toStringAsFixed(2).replaceAll('.', ',')}', style: Theme.of(context).textTheme.displaySmall),
          const SizedBox(height: 12),
          Text('Acompanhe a conta bancária e os repasses automáticos da Stripe', style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 20),
          Material(
            color: AppTheme.softCardColor(context),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(14),
              child: const Padding(
                padding: EdgeInsets.all(18),
                child: Row(
                  children: [
                    Icon(Icons.account_balance_outlined),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Recebimentos e conta bancária',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PriceBreakdownCard extends StatelessWidget {
  final num platform;
  const _PriceBreakdownCard({required this.platform});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.isDark(context) ? const Color(0xFF151A24) : const Color(0xFFF1F5FF),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Detalhamento do preço pago pelo usuário', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text('Veja como o valor é dividido e acompanhe as taxas da plataforma.', style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 18),
                Text('Consulte o detalhamento →', style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Container(
            width: 86,
            height: 86,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.primary, width: 10),
            ),
            child: Text('${platform.toStringAsFixed(0)}%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }
}

class _RecentRideTile extends StatelessWidget {
  final RideModel ride;
  const _RecentRideTile({required this.ride});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppTheme.borderColor(context)))),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.route_rounded),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ride.destinationAddress ?? 'Destino', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
                Text(ride.status == 'completed' ? 'Finalizada' : ride.status, style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
          Text(ride.driverEarning == null ? '—' : 'R\$ ${ride.driverEarning!.toStringAsFixed(2).replaceAll('.', ',')}', style: const TextStyle(fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}
