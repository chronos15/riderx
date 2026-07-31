import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/theme/app_theme.dart';
import '../../services/driver_service.dart';
import '../../widgets/app_skeleton.dart';

class StripeConnectPage extends StatefulWidget {
  const StripeConnectPage({super.key});

  @override
  State<StripeConnectPage> createState() => _StripeConnectPageState();
}

class _StripeConnectPageState extends State<StripeConnectPage>
    with WidgetsBindingObserver {
  final DriverService service = DriverService();
  bool loading = true;
  bool actionLoading = false;
  String? error;
  Map<String, dynamic> account = const {};
  Map<String, dynamic> transfers = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => loading = true);
    try {
      final results = await Future.wait([
        service.connectStatus(),
        service.driverTransfers(),
      ]);
      final connect = results[0];
      if (!mounted) return;
      setState(() {
        account = connect['account'] is Map
            ? Map<String, dynamic>.from(connect['account'] as Map)
            : const {};
        transfers = results[1];
        error = null;
      });
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = exception.toString().replaceAll('Exception:', '').trim();
        });
      }
    } finally {
      if (mounted && !silent) setState(() => loading = false);
    }
  }

  Future<void> _openAction(String action) async {
    if (actionLoading) return;
    setState(() {
      actionLoading = true;
      error = null;
    });
    try {
      final result = action == 'dashboard'
          ? await service.connectDashboardLink()
          : await service.connectOnboardingLink();
      final uri = Uri.tryParse('${result['url'] ?? ''}');
      if (uri == null || !uri.hasScheme) {
        throw Exception('A Stripe não devolveu um link válido.');
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) throw Exception('Não foi possível abrir a configuração segura.');
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = exception.toString().replaceAll('Exception:', '').trim();
        });
      }
    } finally {
      if (mounted) setState(() => actionLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Recebimentos')),
        body: const AppDetailSkeleton(),
      );
    }
    final status = '${account['onboarding_status'] ?? 'not_started'}';
    final enabled = account['transfers_enabled'] == true && status == 'enabled';
    final pending = num.tryParse('${transfers['pending_amount'] ?? 0}') ?? 0;
    final transferred = num.tryParse('${transfers['transferred_amount'] ?? 0}') ?? 0;
    final requirements = account['requirements_currently_due'] is List
        ? account['requirements_currently_due'] as List
        : const [];

    return Scaffold(
      appBar: AppBar(title: const Text('Recebimentos')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 38),
          children: [
            Text(
              'Conta para repasses',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'O Rider X prepara sua conta Stripe. Você apenas confirma sua identidade e informa a conta bancária em uma página segura.',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppTheme.cardColor(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTheme.borderColor(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: (enabled
                                  ? const Color(0xFF15803D)
                                  : AppTheme.primary)
                              .withOpacity(.12),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Icon(
                          enabled
                              ? Icons.verified_rounded
                              : Icons.account_balance_rounded,
                          color: enabled
                              ? const Color(0xFF15803D)
                              : AppTheme.primary,
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _statusTitle(status),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _statusSubtitle(status),
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (requirements.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      '${requirements.length} informação(ões) ainda precisam ser confirmadas.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: actionLoading
                          ? null
                          : () => _openAction(enabled ? 'dashboard' : 'onboarding'),
                      icon: actionLoading
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(enabled
                              ? Icons.open_in_new_rounded
                              : Icons.arrow_forward_rounded),
                      label: Text(enabled
                          ? 'Abrir área de repasses'
                          : status == 'not_started'
                              ? 'Configurar recebimentos'
                              : 'Continuar configuração'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: _AmountCard(
                    label: 'A processar',
                    value: pending,
                    icon: Icons.schedule_rounded,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _AmountCard(
                    label: 'Enviado à Stripe',
                    value: transferred,
                    icon: Icons.check_circle_outline_rounded,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.softCardColor(context),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded),
                  SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      'Depois que uma corrida online é concluída, o Rider X envia automaticamente seu ganho para esta conta. A Stripe deposita na conta bancária conforme o calendário de repasses disponível.',
                    ),
                  ),
                ],
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 14),
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _statusTitle(String status) => switch (status) {
        'enabled' => 'Recebimentos ativados',
        'pending' => 'Configuração em andamento',
        'restricted' => 'Existem dados pendentes',
        'disabled' => 'Conta indisponível',
        _ => 'Configure para receber',
      };

  static String _statusSubtitle(String status) => switch (status) {
        'enabled' => 'Sua conta está pronta para receber os ganhos.',
        'pending' => 'Continue de onde parou na página segura da Stripe.',
        'restricted' => 'A Stripe precisa confirmar algumas informações.',
        'disabled' => 'Entre na área segura para verificar o motivo.',
        _ => 'Leva poucos minutos e não exige conhecimento técnico.',
      };
}

class _AmountCard extends StatelessWidget {
  final String label;
  final num value;
  final IconData icon;
  const _AmountCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 21),
          const SizedBox(height: 12),
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 4),
          Text(
            'R\$ ${value.toStringAsFixed(2).replaceAll('.', ',')}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ],
      ),
    );
  }
}
