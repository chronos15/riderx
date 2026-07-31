import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../controllers/ride_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ride_service.dart';
import '../../services/pix_payment_launcher.dart';
import '../../services/stripe_payment_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_skeleton.dart';

class PaymentReceiptPage extends StatefulWidget {
  final String? rideId;
  final String? rideRequestId;
  const PaymentReceiptPage({
    super.key,
    this.rideId,
    this.rideRequestId,
  }) : assert(rideId != null || rideRequestId != null);

  @override
  State<PaymentReceiptPage> createState() => _PaymentReceiptPageState();
}

class _PaymentReceiptPageState extends State<PaymentReceiptPage> {
  final RideService service = RideService();
  Map<String, dynamic>? data;
  bool loading = true;
  bool checkoutLoading = false;
  bool syncing = false;
  String? error;
  RealtimeChannel? channel;
  Timer? refreshTimer;
  String? _dataFingerprint;

  Map<String, dynamic> get ride =>
      data?['ride'] is Map ? Map<String, dynamic>.from(data!['ride'] as Map) : {};
  Map<String, dynamic> get request =>
      data?['ride_request'] is Map
          ? Map<String, dynamic>.from(data!['ride_request'] as Map)
          : {};
  Map<String, dynamic> get transaction =>
      data?['transaction'] is Map ? Map<String, dynamic>.from(data!['transaction'] as Map) : {};

  @override
  void initState() {
    super.initState();
    _load();
    channel = service.subscribePayment(
      rideId: widget.rideId,
      rideRequestId: widget.rideRequestId,
      onChange: (_) => _load(silent: true),
    );
    refreshTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _syncAndLoad(),
    );
  }

  @override
  void dispose() {
    refreshTimer?.cancel();
    channel?.unsubscribe();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => loading = true);
    try {
      final next = await service.paymentStatus(
        rideId: widget.rideId,
        rideRequestId: widget.rideRequestId,
      );
      final fingerprint = jsonEncode(next);
      if (mounted && (_dataFingerprint != fingerprint || error != null)) {
        setState(() {
          data = next;
          error = null;
          _dataFingerprint = fingerprint;
        });
      }
    } catch (exception) {
      if (mounted && !silent) {
        setState(() => error = exception.toString().replaceAll('Exception:', '').trim());
      }
    } finally {
      if (mounted && !silent) setState(() => loading = false);
    }
  }

  Future<void> _openCheckout(String method) async {
    if (checkoutLoading) return;
    setState(() { checkoutLoading = true; error = null; });
    try {
      if (method == 'pix') {
        await _createPixPayment();
      } else {
        await _createCardPayment();
      }
      await _load(silent: true);
    } catch (exception) {
      if (mounted) {
        setState(() => error = exception.toString().replaceAll('Exception:', '').trim());
      }
    } finally {
      if (mounted) setState(() => checkoutLoading = false);
    }
  }

  Future<void> _createPixPayment() async {
    final result = await service.createPixPayment(
      rideId: widget.rideId,
      rideRequestId: widget.rideRequestId,
    );
    if (result['already_paid'] == true) return;
    final paymentStatus = '${result['payment_status'] ?? ''}';
    if (paymentStatus == 'failed') {
      final transaction = result['transaction'] is Map
          ? Map<String, dynamic>.from(result['transaction'] as Map)
          : <String, dynamic>{};
      throw Exception(
        '${transaction['status_detail'] ?? 'Não foi possível gerar o PIX.'}',
      );
    }
  }

  Future<void> _createCardPayment() async {
    await _createStripePayment();
  }

  Future<void> _createStripePayment() async {
    final result = await service.createStripePaymentSheet(
      rideId: widget.rideId,
      rideRequestId: widget.rideRequestId,
    );
    if (result['already_paid'] == true) return;

    final completed = await StripePaymentService.instance.presentPaymentSheet(
      publishableKey: '${result['publishable_key'] ?? ''}',
      paymentIntentClientSecret:
          '${result['payment_intent_client_secret'] ?? ''}',
      merchantDisplayName: '${result['merchant_display_name'] ?? 'Rider X'}',
      merchantCountryCode: '${result['merchant_country_code'] ?? 'BR'}',
      environment: '${result['environment'] ?? 'test'}',
      darkMode: Theme.of(context).brightness == Brightness.dark,
      appleMerchantId: '${result['apple_merchant_id'] ?? ''}',
      customerEmail: '${result['customer_email'] ?? ''}',
      customerId: '${result['customer_id'] ?? ''}',
      customerEphemeralKeySecret:
          '${result['customer_ephemeral_key_secret'] ?? ''}',
    );
    if (!completed) return;

    final synced = await service.syncOnlinePayment(
      rideId: widget.rideId,
      rideRequestId: widget.rideRequestId,
      method: 'card',
    );
    final status = '${synced['payment_status'] ?? ''}'.toLowerCase();
    if (['failed', 'rejected', 'cancelled'].contains(status)) {
      final syncedTransaction = synced['transaction'] is Map
          ? Map<String, dynamic>.from(synced['transaction'] as Map)
          : <String, dynamic>{};
      throw Exception(
        '${syncedTransaction['status_detail'] ?? 'A Stripe não aprovou o pagamento.'}',
      );
    }
    if (mounted && !['paid', 'approved'].contains(status)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Pagamento enviado. A confirmação será atualizada automaticamente.',
          ),
        ),
      );
    }
  }

  Future<void> _changePaymentMethod() async {
    if (checkoutLoading) return;
    final currentMethod =
        '${request['payment_method'] ?? ride['payment_method'] ?? 'cash'}';
    final currentTiming =
        '${request['payment_timing'] ?? ride['payment_timing'] ?? 'prepaid'}';
    final currentChannel =
        '${request['payment_channel'] ?? ride['payment_channel'] ?? 'online'}';
    final selected = await _selectPaymentOption(
      currentMethod: currentMethod,
      currentTiming: currentTiming,
      currentChannel: currentChannel,
    );
    if (selected == null || !mounted) return;

    final hasAttempt = '${transaction['provider_payment_id'] ?? ''}'.isNotEmpty ||
        '${transaction['pix_qr_code'] ?? ''}'.isNotEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Alterar pagamento?'),
        content: Text(
          hasAttempt
              ? (['paid', 'approved'].contains('${request['payment_status'] ?? ''}')
                  ? 'A busca será pausada e o pagamento aprovado será estornado integralmente antes da troca. A busca só recomeça quando a nova forma estiver segura.'
                  : 'A tentativa atual será cancelada e deixará de ser válida.')
              : 'A busca será pausada durante a troca. Depois que um motorista aceitar, essa opção não poderá mais ser alterada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Confirmar troca'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      checkoutLoading = true;
      error = null;
    });
    try {
      final result = await service.changePendingPayment(
        rideRequestId: widget.rideRequestId!,
        method: '${selected['method']}',
        timing: '${selected['timing']}',
        channel: '${selected['channel']}',
      );
      if (!mounted) return;
      await context.read<RideController>().loadActiveRide(silent: true);
      if (!mounted) return;
      if (result['requires_payment'] == true) {
        await _load(silent: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Forma de pagamento alterada.')),
          );
        }
      } else {
        Navigator.of(context).pop();
      }
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = exception.toString().replaceAll('Exception:', '').trim();
        });
      }
    } finally {
      if (mounted) setState(() => checkoutLoading = false);
    }
  }

  Future<Map<String, String>?> _selectPaymentOption({
    required String currentMethod,
    required String currentTiming,
    required String currentChannel,
  }) {
    const options = <Map<String, String>>[
      {
        'method': 'pix',
        'timing': 'prepaid',
        'channel': 'online',
        'title': 'Pix online',
        'subtitle': 'Pague antes da busca pelo app',
      },
      {
        'method': 'card',
        'timing': 'prepaid',
        'channel': 'online',
        'title': 'Cartão online',
        'subtitle': 'Cartão, Google Pay ou Apple Pay pela Stripe',
      },
      {
        'method': 'pix',
        'timing': 'postpaid',
        'channel': 'physical',
        'title': 'Pix com o motorista',
        'subtitle': 'Pague no destino',
      },
      {
        'method': 'card',
        'timing': 'postpaid',
        'channel': 'physical',
        'title': 'Cartão na maquininha',
        'subtitle': 'Pague no destino',
      },
      {
        'method': 'cash',
        'timing': 'postpaid',
        'channel': 'physical',
        'title': 'Dinheiro',
        'subtitle': 'Pague no destino',
      },
    ];

    return showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .78,
        minChildSize: .5,
        maxChildSize: .92,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                margin: const EdgeInsets.only(bottom: 18),
                decoration: BoxDecoration(
                  color: Theme.of(context).dividerColor,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            Text(
              'Alterar pagamento',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 7),
            Text(
              'A troca é permitida enquanto a corrida ainda não foi aceita por um motorista.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 18),
            ...options.map((option) {
              final selected = option['method'] == currentMethod &&
                  option['timing'] == currentTiming &&
                  option['channel'] == currentChannel;
              final method = option['method'];
              return Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 7,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: AppTheme.primary.withOpacity(.09),
                      child: Icon(
                        method == 'pix'
                            ? Icons.pix_rounded
                            : method == 'card'
                                ? Icons.credit_card_rounded
                                : Icons.payments_rounded,
                        color: AppTheme.primary,
                      ),
                    ),
                    title: Text('${option['title']}'),
                    subtitle: Text('${option['subtitle']}'),
                    trailing: selected
                        ? const Icon(
                            Icons.check_circle_rounded,
                            color: Color(0xFF15803D),
                          )
                        : const Icon(Icons.chevron_right_rounded),
                    enabled: !selected,
                    onTap: selected
                        ? null
                        : () => Navigator.of(sheetContext).pop(option),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Future<void> _syncAndLoad() async {
    if (syncing || checkoutLoading || !mounted || data == null) return;
    final method =
        '${request['payment_method'] ?? ride['payment_method'] ?? ''}';
    final paymentChannel =
        '${request['payment_channel'] ?? ride['payment_channel'] ?? ''}';
    final status =
        '${request['payment_status'] ?? ride['payment_status'] ?? transaction['status'] ?? ''}';
    if (paymentChannel != 'online' ||
        !['pending', 'in_process'].contains(status)) {
      return;
    }
    syncing = true;
    try {
      await service.syncOnlinePayment(
        rideId: widget.rideId,
        rideRequestId: widget.rideRequestId,
        method: method,
      );
      await _load(silent: true);
    } catch (_) {
      // O polling e um fallback do webhook. Falhas temporarias ficam silenciosas.
    } finally {
      syncing = false;
    }
  }

  Future<void> _dismissCompletedPayment() async {
    final rideId = widget.rideId;
    if (rideId == null || rideId.isEmpty || checkoutLoading) return;
    setState(() {
      checkoutLoading = true;
      error = null;
    });
    try {
      await service.dismissCompletedPayment(rideId);
      if (!mounted) return;
      context.read<RideController>().resetFlow();
      Navigator.of(context).pop();
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = exception.toString().replaceAll('Exception:', '').trim();
        });
      }
    } finally {
      if (mounted) setState(() => checkoutLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final method = '${request['payment_method'] ?? ride['payment_method'] ?? 'cash'}';
    final timing = '${request['payment_timing'] ?? ride['payment_timing'] ?? (widget.rideRequestId != null ? 'prepaid' : 'postpaid')}';
    final paymentChannel = '${request['payment_channel'] ?? ride['payment_channel'] ?? (method == 'cash' ? 'physical' : 'online')}';
    final preRide = timing == 'prepaid';
    final status = '${request['payment_status'] ?? ride['payment_status'] ?? transaction['status'] ?? 'pending'}';
    final requestStatus = '${request['status'] ?? ''}';
    final physicalSnapshot = ride['physical_payment_snapshot'] is Map
        ? Map<String, dynamic>.from(ride['physical_payment_snapshot'] as Map)
        : <String, dynamic>{};
    final refundProcessing = status == 'refund_pending';
    final canChangePayment = widget.rideRequestId != null &&
        ['awaiting_payment', 'searching'].contains(requestStatus) &&
        !['refunded', 'partially_refunded', 'charged_back'].contains(status) &&
        !refundProcessing;
    final canCheckout = !_isSettled(status) &&
        !refundProcessing &&
        paymentChannel == 'online' &&
        preRide &&
        !['cancelled', 'expired'].contains(requestStatus);
    final amount = num.tryParse(
      '${request['estimated_price'] ?? ride['final_price'] ?? transaction['amount'] ?? 0}',
    ) ?? 0;
    final refundedAmount = num.tryParse(
      '${request['payment_refunded_amount'] ?? transaction['refunded_amount'] ?? 0}',
    ) ?? 0;
    final retainedAmount = num.tryParse(
      '${request['payment_retained_amount'] ?? transaction['retained_amount'] ?? 0}',
    ) ?? 0;
    final pixCode = '${transaction['pix_qr_code'] ?? ''}';
    final pixBase64 = '${transaction['pix_qr_code_base64'] ?? ''}';
    final hasPixCharge =
        method == 'pix' && pixCode.isNotEmpty && !_isSettled(status);

    return Scaffold(
      appBar: AppBar(title: const Text('Pagamento da corrida')),
      body: loading
          ? const AppDetailSkeleton()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                children: [
                  _PaymentHero(
                    status: status,
                    amount: amount,
                    preRide: preRide,
                  ),
                  const SizedBox(height: 14),
                  AppCard(
                    child: Column(
                      children: [
                        _InfoRow(label: 'Forma', value: _methodLabel(method)),
                        const Divider(height: 24),
                        _InfoRow(
                          label: 'Momento',
                          value: timing == 'prepaid' ? 'Pré-pagamento' : 'Pós-pagamento',
                        ),
                        const Divider(height: 24),
                        _InfoRow(
                          label: 'Canal',
                          value: paymentChannel == 'online'
                              ? 'Online no app'
                              : 'Direto com o motorista',
                        ),
                        const Divider(height: 24),
                        _InfoRow(label: 'Situação', value: _statusLabel(status)),
                        if (paymentChannel == 'online' && '${transaction['provider'] ?? ''}'.isNotEmpty) ...[
                          const Divider(height: 24),
                          _InfoRow(
                            label: 'Processado por',
                            value: '${transaction['provider']}' == 'asaas' ? 'Asaas' : 'Stripe',
                          ),
                        ],
                        if ('${request['payment_reference'] ?? ride['payment_reference'] ?? transaction['provider_payment_id'] ?? ''}'.isNotEmpty) ...[
                          const Divider(height: 24),
                          _InfoRow(
                            label: 'Referência',
                            value: '${request['payment_reference'] ?? ride['payment_reference'] ?? transaction['provider_payment_id']}',
                          ),
                        ],
                        if (refundedAmount > 0) ...[
                          const Divider(height: 24),
                          _InfoRow(
                            label: 'Valor estornado',
                            value: 'R\$ ${refundedAmount.toStringAsFixed(2).replaceAll('.', ',')}',
                          ),
                        ],
                        if (retainedAmount > 0) ...[
                          const Divider(height: 24),
                          _InfoRow(
                            label: 'Taxa de cancelamento',
                            value: 'R\$ ${retainedAmount.toStringAsFixed(2).replaceAll('.', ',')}',
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDC2626).withOpacity(.08),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(error!, style: const TextStyle(color: Color(0xFFB91C1C))),
                    ),
                  ],
                  const SizedBox(height: 18),
                  if (refundProcessing)
                    AppCard(
                      child: Row(
                        children: [
                          const Icon(Icons.sync_rounded),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'O estorno foi solicitado e está sendo conciliado. Atualize esta tela em alguns instantes.',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (!_isSettled(status) && paymentChannel == 'physical')
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                method == 'pix'
                                    ? Icons.pix_rounded
                                    : method == 'card'
                                        ? Icons.point_of_sale_rounded
                                        : Icons.payments_outlined,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  preRide
                                      ? 'Pague ao motorista no embarque. A corrida só começa depois que ele confirmar o recebimento.'
                                      : 'Pague diretamente ao motorista no destino. Ele confirmará o recebimento no aplicativo.',
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                          if (method == 'pix' &&
                              '${physicalSnapshot['pix_key'] ?? ''}'.isNotEmpty) ...[
                            const Divider(height: 26),
                            Text('Chave PIX do motorista', style: Theme.of(context).textTheme.bodySmall),
                            const SizedBox(height: 5),
                            SelectableText(
                              '${physicalSnapshot['pix_key']}',
                              style: TextStyle(
                                color: AppTheme.textColor(context),
                                fontWeight: FontWeight.w500,
                                fontSize: 16,
                              ),
                            ),
                          ],
                          if (method == 'card' &&
                              '${physicalSnapshot['card_machine_label'] ?? ''}'.isNotEmpty) ...[
                            const Divider(height: 26),
                            _InfoRow(
                              label: 'Maquininha',
                              value: '${physicalSnapshot['card_machine_label']}',
                            ),
                          ],
                          const SizedBox(height: 10),
                          Text(
                            method == 'cash'
                                ? 'Entregue o valor somente ao motorista vinculado a esta corrida.'
                                : 'Confira o nome do motorista e mostre o comprovante. Para PIX/cartão ele registrará o TxID ou NSU.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    )
                  else if (canCheckout && hasPixCharge) ...[
                    _PixChargeCard(
                      key: ValueKey(
                        '${transaction['id'] ?? transaction['provider_payment_id'] ?? pixCode.hashCode}',
                      ),
                      code: pixCode,
                      qrCodeBase64: pixBase64,
                      expiresAt: DateTime.tryParse(
                        '${transaction['expires_at'] ?? ''}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Após pagar em qualquer banco, a confirmação acontece automaticamente. Não feche a corrida até o status mudar para pago.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ] else if (canCheckout) ...[
                    Text(
                      'Pague para buscar motorista',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'A busca por motoristas só começa após a confirmação do pagamento. O preço acima ficará travado para esta corrida.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 16),
                    AppButton(
                      label: method == 'pix'
                          ? 'Gerar PIX'
                          : status == 'failed'
                              ? 'Tentar outro cartão'
                              : 'Pagar com cartão',
                      icon: method == 'pix' ? Icons.pix_rounded : Icons.credit_card_rounded,
                      loading: checkoutLoading,
                      onPressed: () => _openCheckout(method == 'pix' ? 'pix' : 'card'),
                    ),
                  ] else if (preRide && status == 'paid') ...[
                    AppCard(
                      child: Row(
                        children: [
                          const Icon(Icons.radar_rounded, color: Color(0xFF15803D)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              requestStatus == 'searching'
                                  ? 'Pagamento confirmado. Estamos buscando motoristas próximos.'
                                  : 'Pagamento confirmado para esta corrida.',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    AppButton(
                      label: 'Acompanhar busca',
                      icon: Icons.arrow_back_rounded,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                  if (canChangePayment) ...[
                    const SizedBox(height: 10),
                    AppButton(
                      label: 'Alterar forma de pagamento',
                      icon: Icons.swap_horiz_rounded,
                      variant: AppButtonVariant.secondary,
                      loading: checkoutLoading,
                      onPressed: _changePaymentMethod,
                    ),
                    const SizedBox(height: 7),
                    Text(
                      'Disponível enquanto nenhum motorista tiver aceitado. Pagamentos online já aprovados são estornados antes da troca.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 14),
                  AppButton(
                    label: 'Atualizar situação',
                    icon: Icons.refresh_rounded,
                    variant: AppButtonVariant.ghost,
                    onPressed: _load,
                  ),
                  if (widget.rideId != null &&
                      '${ride['status'] ?? ''}' == 'completed' &&
                      !_isSettled(status) &&
                      !refundProcessing) ...[
                    const SizedBox(height: 10),
                    AppButton(
                      label: 'Pagar depois e fazer nova corrida',
                      icon: Icons.schedule_rounded,
                      variant: AppButtonVariant.secondary,
                      loading: checkoutLoading,
                      onPressed: _dismissCompletedPayment,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'A pendência continuará registrada no histórico. Nenhuma cobrança ou estorno será criado ao sair desta tela.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  static bool _isSettled(String status) =>
      ['paid', 'approved', 'refunded', 'partially_refunded', 'charged_back'].contains(status);

  static String _methodLabel(String method) => switch (method) {
    'pix' => 'Pix',
    'card' => 'Cartão',
    _ => 'Dinheiro',
  };

  static String _statusLabel(String status) => switch (status) {
    'paid' || 'approved' => 'Pago',
    'pending_cash' => 'Aguardando confirmação do motorista',
    'pending_driver_confirmation' => 'Aguardando confirmação do motorista',
    'pending_postpaid' => 'Aguardando pagamento pós-corrida',
    'in_process' => 'Em análise',
    'failed' || 'rejected' => 'Não aprovado',
    'cancelled' => 'Cancelado',
    'refunded' => 'Estornado',
    'partially_refunded' => 'Estorno parcial',
    'refund_pending' => 'Estorno em processamento',
    'charged_back' => 'Contestado',
    _ => 'Pendente',
  };
}

class _PixChargeCard extends StatefulWidget {
  final String code;
  final String qrCodeBase64;
  final DateTime? expiresAt;

  const _PixChargeCard({
    super.key,
    required this.code,
    required this.qrCodeBase64,
    required this.expiresAt,
  });

  @override
  State<_PixChargeCard> createState() => _PixChargeCardState();
}

class _PixChargeCardState extends State<_PixChargeCard> {
  ImageProvider? _qrImage;
  String? _qrSource;

  @override
  void initState() {
    super.initState();
    _prepareQrImage();
  }

  @override
  void didUpdateWidget(covariant _PixChargeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.qrCodeBase64 != widget.qrCodeBase64) {
      _prepareQrImage();
    }
  }

  void _prepareQrImage() {
    if (_qrSource == widget.qrCodeBase64) return;
    _qrSource = widget.qrCodeBase64;
    final source = widget.qrCodeBase64.trim();
    if (source.startsWith('https://') || source.startsWith('http://')) {
      _qrImage = NetworkImage(source);
      return;
    }
    try {
      final raw = source.contains(',') ? source.split(',').last : source;
      final bytes = raw.isEmpty ? null : base64Decode(raw);
      _qrImage = bytes == null || bytes.isEmpty ? null : MemoryImage(bytes);
    } catch (_) {
      _qrImage = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.pix_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'PIX aguardando pagamento',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (widget.expiresAt != null)
                _PixExpiryCountdown(expiresAt: widget.expiresAt!),
            ],
          ),
          if (_qrImage != null) ...[
            const SizedBox(height: 18),
            RepaintBoundary(
              child: Container(
                width: 220,
                height: 220,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Image(
                  image: _qrImage!,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.none,
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          SelectableText(
            widget.code,
            maxLines: 3,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          AppButton(
            label: 'Copiar e abrir Google Pay',
            icon: Icons.copy_rounded,
            variant: AppButtonVariant.secondary,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.code));
              final opened = await PixPaymentLauncher.openGooglePay(widget.code);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    opened
                        ? 'Código PIX enviado ao Google Pay. Se necessário, use Colar.'
                        : 'Código PIX copiado. Abra seu banco e use Pix Copia e Cola.',
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PixExpiryCountdown extends StatefulWidget {
  final DateTime expiresAt;

  const _PixExpiryCountdown({required this.expiresAt});

  @override
  State<_PixExpiryCountdown> createState() => _PixExpiryCountdownState();
}

class _PixExpiryCountdownState extends State<_PixExpiryCountdown> {
  Timer? _timer;
  Duration _remaining = Duration.zero;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didUpdateWidget(covariant _PixExpiryCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expiresAt != widget.expiresAt) _tick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _tick() {
    final next = widget.expiresAt.difference(DateTime.now().toUtc());
    final normalized = next.isNegative ? Duration.zero : next;
    if (mounted && normalized.inSeconds != _remaining.inSeconds) {
      setState(() => _remaining = normalized);
    }
  }

  @override
  Widget build(BuildContext context) {
    final minutes = _remaining.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = _remaining.inSeconds.remainder(60).toString().padLeft(2, '0');
    return Text(
      '$minutes:$seconds',
      style: const TextStyle(
        color: AppTheme.primary,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

class _PaymentHero extends StatelessWidget {
  final String status;
  final num amount;
  final bool preRide;
  const _PaymentHero({
    required this.status,
    required this.amount,
    required this.preRide,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          'R\$ ${amount.toStringAsFixed(2).replaceAll('.', ',')}',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppTheme.textColor(context),
            fontSize: 40,
            height: 1,
            fontWeight: FontWeight.w500,
            letterSpacing: -1.1,
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label, style: Theme.of(context).textTheme.bodyMedium)),
      const SizedBox(width: 16),
      Flexible(
        child: Text(
          value,
          textAlign: TextAlign.right,
          style: TextStyle(color: AppTheme.textColor(context), fontWeight: FontWeight.w400),
        ),
      ),
    ],
  );
}
