import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/theme/app_theme.dart';
import '../../services/driver_wallet_service.dart';
import '../../services/stripe_payment_service.dart';
import '../../widgets/app_skeleton.dart';

class DriverWalletPage extends StatefulWidget {
  const DriverWalletPage({super.key});

  @override
  State<DriverWalletPage> createState() => _DriverWalletPageState();
}

class _DriverWalletPageState extends State<DriverWalletPage>
    with WidgetsBindingObserver {
  final DriverWalletService service = DriverWalletService();
  bool loading = true;
  bool actionLoading = false;
  String? error;
  Map<String, dynamic> data = const {};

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
      final value = await service.summary();
      if (!mounted) return;
      setState(() {
        data = value;
        error = null;
      });
    } catch (exception) {
      if (mounted) {
        setState(() => error = _message(exception));
      }
    } finally {
      if (mounted && !silent) setState(() => loading = false);
    }
  }

  Future<void> _toggleRecovery(bool enabled) async {
    if (actionLoading) return;
    setState(() {
      actionLoading = true;
      error = null;
    });
    try {
      final value = await service.setRecoveryMode(enabled);
      if (!mounted) return;
      setState(() => data = value);
      _notice(enabled
          ? 'Modo de recuperação digital ativado.'
          : 'Modo de recuperação digital desativado.');
    } catch (exception) {
      if (mounted) setState(() => error = _message(exception));
    } finally {
      if (mounted) setState(() => actionLoading = false);
    }
  }

  Future<void> _createTopup(String method) async {
    if (actionLoading) return;
    final debt = _number(data['debt_balance']);
    final min = _number((data['limits'] as Map?)?['topup_min']);
    final stripeBalance = data['stripe_balance'] is Map
        ? Map<String, dynamic>.from(data['stripe_balance'] as Map)
        : <String, dynamic>{};
    if (debt <= 0) {
      _notice('Sua carteira não possui saldo devedor.');
      return;
    }
    final stripeAvailable = _number(stripeBalance['available']);
    if (method == 'stripe_balance' && stripeAvailable < .01) {
      _notice(stripeBalance['error']?.toString().trim().isNotEmpty == true
          ? stripeBalance['error'].toString()
          : 'Não há saldo Stripe disponível para regularização agora.');
      return;
    }
    final maximum = method == 'stripe_balance'
        ? (stripeAvailable < debt ? stripeAvailable : debt)
        : debt;
    final amount = await showModalBottomSheet<num>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _TopupAmountSheet(
        method: method,
        debt: debt,
        maximum: maximum,
        minimum: () {
          if (method == 'stripe_balance') return .01;
          final configured = debt < min ? debt : min;
          final provider = method == 'boleto' ? 5.0 : 0.5;
          return configured < provider ? provider : configured;
        }(),
      ),
    );
    if (amount == null) return;

    setState(() {
      actionLoading = true;
      error = null;
    });
    try {
      var topup = await service.createTopup(method: method, amount: amount);
      if (!mounted) return;
      if (method == 'card') {
        final paymentSheet = topup['payment_sheet'] is Map
            ? Map<String, dynamic>.from(topup['payment_sheet'] as Map)
            : <String, dynamic>{};
        final completed = await StripePaymentService.instance.presentPaymentSheet(
          publishableKey: '${paymentSheet['publishable_key'] ?? ''}',
          paymentIntentClientSecret:
              '${paymentSheet['payment_intent_client_secret'] ?? ''}',
          merchantDisplayName:
              '${paymentSheet['merchant_display_name'] ?? 'Rider X'}',
          merchantCountryCode:
              '${paymentSheet['merchant_country_code'] ?? 'BR'}',
          environment: '${paymentSheet['environment'] ?? 'test'}',
          appleMerchantId: paymentSheet['apple_merchant_id']?.toString(),
          darkMode: Theme.of(context).brightness == Brightness.dark,
        );
        if (!completed || !mounted) return;
        topup = await service.refreshTopup('${topup['id']}');
        _notice(topup['status'] == 'paid'
            ? 'Saldo regularizado com cartão.'
            : 'Pagamento enviado. A confirmação será atualizada automaticamente.');
      } else if (method == 'stripe_balance') {
        _notice('Saldo Stripe utilizado e carteira regularizada.');
      } else {
        await _showTopup(topup);
      }
      await _load(silent: true);
    } catch (exception) {
      if (mounted) setState(() => error = _message(exception));
    } finally {
      if (mounted) setState(() => actionLoading = false);
    }
  }

  Future<void> _showTopup(Map<String, dynamic> topup) async {
    final checkout = '${topup['checkout_url'] ?? ''}'.trim();
    final boletoUrl = '${topup['boleto_hosted_url'] ?? topup['boleto_pdf_url'] ?? ''}'.trim();
    if ('${topup['method']}' == 'boleto' && checkout.isNotEmpty) {
      await _openUrl(checkout);
      return;
    }
    if ('${topup['method']}' == 'boleto' && boletoUrl.isNotEmpty) {
      await _openUrl(boletoUrl);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TopupDetailsSheet(
        topup: topup,
        onOpen: _openUrl,
        onCopy: (value) async {
          await Clipboard.setData(ClipboardData(text: value));
          if (mounted) _notice('Código Pix copiado.');
        },
      ),
    );
  }

  Future<void> _openUrl(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme) {
      throw Exception('O provedor não devolveu um link válido.');
    }
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened) throw Exception('Não foi possível abrir o pagamento.');
  }

  void _notice(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Carteira da plataforma')),
        body: const AppDetailSkeleton(),
      );
    }

    if (data['enabled'] != true) {
      return Scaffold(
        appBar: AppBar(title: const Text('Carteira da plataforma')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: Text(
              'A carteira da plataforma ainda não está ativa para sua operação.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final wallet = data['wallet'] is Map
        ? Map<String, dynamic>.from(data['wallet'] as Map)
        : <String, dynamic>{};
    final status = '${data['status'] ?? wallet['status'] ?? 'normal'}';
    final debt = _number(data['debt_balance']);
    final balance = _number(data['balance']);
    final limits = data['limits'] is Map
        ? Map<String, dynamic>.from(data['limits'] as Map)
        : <String, dynamic>{};
    final methods = data['methods'] is Map
        ? Map<String, dynamic>.from(data['methods'] as Map)
        : <String, dynamic>{};
    final providers = data['providers'] is Map
        ? Map<String, dynamic>.from(data['providers'] as Map)
        : <String, dynamic>{};
    final entries = data['entries'] is List ? data['entries'] as List : const [];
    final topups = data['topups'] is List ? data['topups'] as List : const [];
    final recovery = data['recovery_mode_enabled'] == true;
    final recoveryAvailable = data['digital_recovery_available'] == true;
    final stripeBalance = data['stripe_balance'] is Map
        ? Map<String, dynamic>.from(data['stripe_balance'] as Map)
        : <String, dynamic>{};
    final stripeBalanceAvailable = _number(stripeBalance['available']);

    return Scaffold(
      appBar: AppBar(title: const Text('Carteira da plataforma')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 40),
          children: [
            _WalletHero(
              status: status,
              balance: balance,
              debt: debt,
              warningLimit: _number(limits['warning']),
              blockedLimit: _number(limits['blocked']),
            ),
            if (error != null) ...[
              const SizedBox(height: 14),
              _MessageCard(message: error!),
            ],
            const SizedBox(height: 18),
            _RecoveryCard(
              enabled: recovery,
              available: recoveryAvailable,
              blocked: status == 'blocked',
              loading: actionLoading,
              onChanged: _toggleRecovery,
            ),
            if (debt > 0) ...[
              const SizedBox(height: 18),
              Text('Regularizar saldo', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 10),
              if (methods['pix'] == true)
                _PaymentAction(
                  icon: Icons.pix_rounded,
                  title: 'Pagar com Pix',
                  subtitle: providers['pix'] == 'asaas'
                      ? 'Confirmação automática pelo Asaas'
                      : 'Confirmação automática pela Stripe',
                  loading: actionLoading,
                  onTap: () => _createTopup('pix'),
                ),
              if (methods['card'] == true) ...[
                const SizedBox(height: 10),
                _PaymentAction(
                  icon: Icons.credit_card_rounded,
                  title: 'Pagar com cartão',
                  subtitle: 'Pagamento seguro pelo Stripe PaymentSheet',
                  loading: actionLoading,
                  onTap: () => _createTopup('card'),
                ),
              ],
              if (methods['stripe_balance'] == true && providers['stripe_connect_ready'] == true) ...[
                const SizedBox(height: 10),
                _PaymentAction(
                  icon: Icons.account_balance_wallet_rounded,
                  title: 'Usar saldo da conta Stripe',
                  subtitle: stripeBalanceAvailable >= .01
                      ? '${_money(stripeBalanceAvailable)} disponível para regularização'
                      : '${stripeBalance['error'] ?? 'Sem saldo disponível no momento'}',
                  loading: actionLoading || stripeBalanceAvailable < .01,
                  onTap: () => _createTopup('stripe_balance'),
                ),
              ],
              if (methods['boleto'] == true) ...[
                const SizedBox(height: 10),
                _PaymentAction(
                  icon: Icons.receipt_long_rounded,
                  title: 'Gerar boleto',
                  subtitle: 'O saldo é atualizado após a compensação',
                  loading: actionLoading,
                  onTap: () => _createTopup('boleto'),
                ),
              ],
            ],
            if (topups.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('Pagamentos recentes', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 10),
              ...topups.take(5).map((item) => _TopupTile(
                    value: Map<String, dynamic>.from(item as Map),
                    onTap: () => _showTopup(Map<String, dynamic>.from(item as Map)),
                  )),
            ],
            const SizedBox(height: 24),
            Text('Movimentações', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 10),
            if (entries.isEmpty)
              const _EmptyEntries()
            else
              ...entries.take(20).map((item) => _EntryTile(
                    value: Map<String, dynamic>.from(item as Map),
                  )),
          ],
        ),
      ),
    );
  }
}

class _WalletHero extends StatelessWidget {
  final String status;
  final num balance;
  final num debt;
  final num warningLimit;
  final num blockedLimit;
  const _WalletHero({
    required this.status,
    required this.balance,
    required this.debt,
    required this.warningLimit,
    required this.blockedLimit,
  });

  @override
  Widget build(BuildContext context) {
    final blocked = status == 'blocked';
    final recovery = status == 'recovery_only';
    final warning = status == 'warning';
    final tone = blocked
        ? const Color(0xFFB91C1C)
        : recovery
            ? const Color(0xFFB45309)
            : warning
                ? const Color(0xFFC2410C)
                : const Color(0xFF15803D);
    final title = blocked
        ? 'Chamadas suspensas'
        : recovery
            ? 'Recuperação digital ativa'
            : warning
                ? 'Atenção ao saldo'
                : 'Carteira regular';
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: tone.withOpacity(.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: tone.withOpacity(.12), borderRadius: BorderRadius.circular(15)),
            child: Icon(blocked ? Icons.block_rounded : Icons.account_balance_wallet_rounded, color: tone),
          ),
          const SizedBox(width: 13),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 3),
            Text(_statusText(status), style: Theme.of(context).textTheme.bodyMedium),
          ])),
        ]),
        const SizedBox(height: 22),
        Text(debt > 0 ? 'Saldo devedor' : 'Saldo disponível', style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 7),
        Text(_money(debt > 0 ? debt : balance), style: Theme.of(context).textTheme.displaySmall),
        const SizedBox(height: 15),
        Text(
          'Aviso em ${_money(warningLimit)} · suspensão em ${_money(blockedLimit)}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ]),
    );
  }
}

class _RecoveryCard extends StatelessWidget {
  final bool enabled;
  final bool available;
  final bool blocked;
  final bool loading;
  final ValueChanged<bool> onChanged;
  const _RecoveryCard({required this.enabled, required this.available, required this.blocked, required this.loading, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.cardColor(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor(context)),
      ),
      child: Row(children: [
        const Icon(Icons.autorenew_rounded),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Recuperação por corridas digitais', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            available
                ? 'Aceita somente corridas online e desconta a dívida antes do repasse.'
                : 'Conclua a conta Stripe para usar esta opção.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ])),
        Switch(
          value: enabled,
          onChanged: loading || (!available && !enabled) || (!blocked && !enabled)
              ? null
              : onChanged,
        ),
      ]),
    );
  }
}

class _PaymentAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool loading;
  final VoidCallback onTap;
  const _PaymentAction({required this.icon, required this.title, required this.subtitle, required this.loading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.cardColor(context),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: loading ? null : onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: AppTheme.borderColor(context))),
          child: Row(children: [
            Icon(icon),
            const SizedBox(width: 13),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
            ])),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),
      ),
    );
  }
}

class _TopupAmountSheet extends StatefulWidget {
  final String method;
  final num debt;
  final num minimum;
  final num maximum;
  const _TopupAmountSheet({required this.method, required this.debt, required this.minimum, required this.maximum});

  @override
  State<_TopupAmountSheet> createState() => _TopupAmountSheetState();
}

class _TopupAmountSheetState extends State<_TopupAmountSheet> {
  late final TextEditingController controller;
  @override
  void initState() {
    super.initState();
    final initial = widget.maximum < widget.minimum ? widget.minimum : widget.maximum;
    controller = TextEditingController(text: initial.toStringAsFixed(2).replaceAll('.', ','));
  }
  @override
  void dispose() { controller.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 6, 24, 24 + bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_topupTitle(widget.method), style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text('Saldo devedor atual: ${_money(widget.debt)}', style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 18),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: 'Valor', prefixText: 'R\$ ', helperText: 'Mínimo ${_money(widget.minimum)} · máximo ${_money(widget.maximum)}'),
          ),
          const SizedBox(height: 18),
          SizedBox(width: double.infinity, child: FilledButton(
            onPressed: () {
              final value = num.tryParse(controller.text.replaceAll('.', '').replaceAll(',', '.')) ?? 0;
              final minimum = widget.minimum;
              final maximum = widget.maximum;
              if (value + .001 < minimum || value > maximum + .01) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Informe um valor entre ${_money(minimum)} e ${_money(maximum)}.')));
                return;
              }
              Navigator.pop(context, value);
            },
            child: Text(_topupButton(widget.method)),
          )),
        ]),
      ),
    );
  }
}

class _TopupDetailsSheet extends StatelessWidget {
  final Map<String, dynamic> topup;
  final Future<void> Function(String value) onOpen;
  final Future<void> Function(String value) onCopy;
  const _TopupDetailsSheet({required this.topup, required this.onOpen, required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final code = '${topup['pix_qr_code'] ?? ''}';
    final image = '${topup['pix_qr_code_image'] ?? ''}';
    final url = '${topup['checkout_url'] ?? topup['boleto_hosted_url'] ?? topup['boleto_pdf_url'] ?? ''}';
    return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 4, 24, 28), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Regularização da carteira', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      Text('${_money(_number(topup['amount']))} · ${_statusLabel('${topup['status']}')}', style: Theme.of(context).textTheme.bodyLarge),
      if (image.isNotEmpty) ...[
        const SizedBox(height: 18),
        Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: image.startsWith('http')
                ? Image.network(image, width: 220, height: 220, fit: BoxFit.contain)
                : Image.memory(
                    base64Decode(image.contains(',') ? image.split(',').last : image),
                    width: 220, height: 220, fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
          ),
        ),
      ],
      if (code.isNotEmpty) ...[
        const SizedBox(height: 16),
        SelectableText(code, maxLines: 4),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: () => onCopy(code), icon: const Icon(Icons.copy_rounded), label: const Text('Copiar código Pix'))),
      ],
      if (url.isNotEmpty) ...[
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: () => onOpen(url), icon: const Icon(Icons.open_in_new_rounded), label: const Text('Abrir pagamento'))),
      ],
    ])));
  }
}

class _TopupTile extends StatelessWidget {
  final Map<String, dynamic> value;
  final VoidCallback onTap;
  const _TopupTile({required this.value, required this.onTap});
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    leading: CircleAvatar(backgroundColor: AppTheme.softCardColor(context), child: Icon(_topupIcon('${value['method']}'))),
    title: Text(_topupMethodLabel('${value['method']}')),
    subtitle: Text('${_statusLabel('${value['status']}')} · ${value['provider'] == 'asaas' ? 'Asaas' : 'Stripe'}'),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [Text(_money(_number(value['amount']))), const Icon(Icons.chevron_right_rounded)]),
    onTap: onTap,
  );
}

class _EntryTile extends StatelessWidget {
  final Map<String, dynamic> value;
  const _EntryTile({required this.value});
  @override
  Widget build(BuildContext context) {
    final amount = _number(value['amount']);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: CircleAvatar(backgroundColor: AppTheme.softCardColor(context), child: Icon(amount < 0 ? Icons.remove_rounded : Icons.add_rounded)),
      title: Text('${value['description'] ?? _entryLabel('${value['entry_type']}')}'),
      subtitle: Text(_date(value['created_at'])),
      trailing: Text('${amount >= 0 ? '+' : '-'} ${_money(amount.abs())}', style: TextStyle(fontWeight: FontWeight.w600, color: amount >= 0 ? const Color(0xFF15803D) : const Color(0xFFB91C1C))),
    );
  }
}

class _MessageCard extends StatelessWidget {
  final String message;
  const _MessageCard({required this.message});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(color: const Color(0xFFB91C1C).withOpacity(.08), borderRadius: BorderRadius.circular(15)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.error_outline_rounded, color: Color(0xFFB91C1C)), const SizedBox(width: 10), Expanded(child: Text(message))]),
  );
}

class _EmptyEntries extends StatelessWidget {
  const _EmptyEntries();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(color: AppTheme.cardColor(context), borderRadius: BorderRadius.circular(18), border: Border.all(color: AppTheme.borderColor(context))),
    child: const Text('As taxas, retenções digitais e pagamentos aparecerão aqui.'),
  );
}

num _number(dynamic value) => num.tryParse('${value ?? 0}') ?? 0;
String _money(num value) => 'R\$ ${value.toStringAsFixed(2).replaceAll('.', ',')}';
String _message(Object value) => value.toString().replaceFirst('Exception:', '').trim();
String _date(dynamic value) {
  final parsed = DateTime.tryParse('${value ?? ''}')?.toLocal();
  if (parsed == null) return 'Agora';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(parsed.day)}/${two(parsed.month)}/${parsed.year} ${two(parsed.hour)}:${two(parsed.minute)}';
}
IconData _topupIcon(String method) => switch (method) {
  'pix' => Icons.pix_rounded,
  'boleto' => Icons.receipt_long_rounded,
  'card' => Icons.credit_card_rounded,
  'stripe_balance' => Icons.account_balance_wallet_rounded,
  _ => Icons.payments_rounded,
};
String _topupMethodLabel(String method) => switch (method) {
  'pix' => 'Pix',
  'boleto' => 'Boleto',
  'card' => 'Cartão',
  'stripe_balance' => 'Saldo Stripe',
  _ => 'Pagamento',
};
String _topupTitle(String method) => switch (method) {
  'pix' => 'Pagar com Pix',
  'boleto' => 'Gerar boleto',
  'card' => 'Pagar com cartão',
  'stripe_balance' => 'Usar saldo Stripe',
  _ => 'Regularizar saldo',
};
String _topupButton(String method) => switch (method) {
  'pix' => 'Gerar Pix',
  'boleto' => 'Continuar para o boleto',
  'card' => 'Abrir pagamento seguro',
  'stripe_balance' => 'Confirmar uso do saldo',
  _ => 'Continuar',
};
String _statusText(String value) => switch (value) {
  'warning' => 'Continue trabalhando, mas regularize antes de atingir o limite.',
  'blocked' => 'Regularize o saldo ou ative corridas digitais para voltar a receber chamadas.',
  'recovery_only' => 'Somente corridas online são oferecidas até a dívida ser compensada.',
  _ => 'Taxas físicas e retenções digitais estão conciliadas.',
};
String _statusLabel(String value) => switch (value) {
  'paid' => 'Pago', 'processing' => 'Aguardando pagamento', 'pending' => 'Pendente',
  'failed' => 'Falhou', 'expired' => 'Expirado', 'cancelled' => 'Cancelado', _ => value,
};
String _entryLabel(String value) => switch (value) {
  'physical_platform_fee' => 'Taxa de corrida física',
  'digital_debt_recovery' => 'Compensação por corrida digital',
  'digital_recovery_reversal' => 'Reversão de compensação',
  'topup_payment' => 'Pagamento de saldo',
  'admin_adjustment' => 'Ajuste administrativo',
  _ => 'Movimentação da carteira',
};
