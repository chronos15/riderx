import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/ride_controller.dart';
import '../core/theme/app_theme.dart';
import 'app_button.dart';

class RideCancellationSheet extends StatefulWidget {
  const RideCancellationSheet({super.key});

  static Future<bool> show(BuildContext context) async {
    final ride = context.read<RideController>();
    final result = await Navigator.of(context, rootNavigator: true).push<bool>(
      PageRouteBuilder<bool>(
        opaque: true,
        fullscreenDialog: true,
        transitionDuration: const Duration(milliseconds: 240),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (routeContext, animation, secondaryAnimation) =>
            ChangeNotifierProvider<RideController>.value(
          value: ride,
          child: const RideCancellationSheet(),
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, .025),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
    return result == true;
  }

  @override
  State<RideCancellationSheet> createState() =>
      _RideCancellationSheetState();
}

class _RideCancellationSheetState extends State<RideCancellationSheet> {
  late Future<Map<String, dynamic>> _future;
  final _detailController = TextEditingController();
  final _detailFocus = FocusNode();
  Timer? _focusTimer;
  String? _selectedCode;
  bool _submitting = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _future = context.read<RideController>().cancellationOptions();
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _detailFocus.dispose();
    _detailController.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing || _submitting) return;
    _closing = true;
    _focusTimer?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(false);
  }

  void _selectReason(String? code, {required bool requiresDetail}) {
    if (_submitting || code == null) return;
    final shouldFocusDetail = requiresDetail || code == 'other';
    setState(() => _selectedCode = code);

    _focusTimer?.cancel();
    if (!shouldFocusDetail) {
      _detailFocus.unfocus();
      return;
    }

    // O campo entra na árvore primeiro; o IME só abre depois desse pequeno
    // intervalo, sem competir com o setState e a animação da seleção.
    _focusTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted || _closing || _submitting || _detailFocus.hasFocus) return;
      _detailFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: AppTheme.cardColor(context),
      body: SafeArea(
        child: FutureBuilder<Map<String, dynamic>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return _CancellationLoading(onBack: _close);
            }
            if (snapshot.hasError) {
              return _CancellationError(
                message: snapshot.error.toString(),
                onBack: _close,
                onRetry: () => setState(() {
                  _future = context
                      .read<RideController>()
                      .cancellationOptions();
                }),
              );
            }

            final data = snapshot.data ?? const <String, dynamic>{};
            final fee = num.tryParse('${data['estimated_fee'] ?? 0}')
                    ?.toDouble() ??
                0;
            final refund = num.tryParse('${data['estimated_refund'] ?? 0}')
                    ?.toDouble() ??
                0;
            final onlinePayment =
                ['pix', 'card'].contains('${data['payment_method'] ?? ''}') &&
                    '${data['payment_status'] ?? ''}' == 'paid';
            final items = (data['items'] as List? ?? const [])
                .map((item) => Map<String, dynamic>.from(item as Map))
                .toList(growable: false);
            final selected = items.cast<Map<String, dynamic>?>().firstWhere(
                  (item) => item?['code'] == _selectedCode,
                  orElse: () => null,
                );
            final requiresDetail = selected?['requires_detail'] == true ||
                _selectedCode == 'other';

            return Column(
              children: [
                _CancellationHeader(onBack: _close),
                Divider(height: 1, color: AppTheme.borderColor(context)),
                Expanded(
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
                    children: [
                      Text(
                        'Selecione o motivo. Essa informação ajuda a manter a plataforma segura.',
                        style: TextStyle(
                          color: AppTheme.mutedColor(context),
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                      if (onlinePayment) ...[
                        const SizedBox(height: 14),
                        _CancellationNotice(
                          text: fee > 0
                              ? 'Será retida a taxa de R\$ ${fee.toStringAsFixed(2).replaceAll('.', ',')} e o restante de R\$ ${refund.toStringAsFixed(2).replaceAll('.', ',')} será estornado.'
                              : 'O valor pago será estornado integralmente.',
                        ),
                      ] else if (fee > 0) ...[
                        const SizedBox(height: 14),
                        _CancellationNotice(
                          text:
                              'Será aplicada uma taxa de R\$ ${fee.toStringAsFixed(2).replaceAll('.', ',')}.',
                        ),
                      ],
                      const SizedBox(height: 14),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppTheme.softCardColor(context),
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: AppTheme.borderColor(context)),
                        ),
                        child: Column(
                          children: [
                            for (var index = 0;
                                index < items.length;
                                index++) ...[
                              Builder(
                                builder: (context) {
                                  final item = items[index];
                                  final code = '${item['code'] ?? ''}';
                                  return RadioListTile<String>(
                                    value: code,
                                    groupValue: _selectedCode,
                                    onChanged: (value) => _selectReason(
                                      value,
                                      requiresDetail:
                                          item['requires_detail'] == true,
                                    ),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    title: Text(
                                      '${item['title'] ?? 'Motivo'}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    subtitle: item['description'] == null
                                        ? null
                                        : Text(
                                            '${item['description']}',
                                            style: TextStyle(
                                              color:
                                                  AppTheme.mutedColor(context),
                                              fontWeight: FontWeight.w300,
                                            ),
                                          ),
                                    secondary: item['safety_related'] == true
                                        ? const Icon(
                                            Icons.shield_outlined,
                                            color: Color(0xFFEF4444),
                                          )
                                        : null,
                                    selected: code == _selectedCode,
                                  );
                                },
                              ),
                              if (index != items.length - 1)
                                Divider(
                                  height: 1,
                                  color: AppTheme.borderColor(context),
                                ),
                            ],
                          ],
                        ),
                      ),
                      if (requiresDetail) ...[
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _detailController,
                          focusNode: _detailFocus,
                          minLines: 2,
                          maxLines: 4,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: 'Conte o que aconteceu',
                            hintText: 'Descreva de forma breve',
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      AppButton(
                        label: 'Confirmar cancelamento',
                        icon: Icons.close_rounded,
                        loading: _submitting,
                        onPressed: _selectedCode == null
                            ? null
                            : () => _submit(requiresDetail),
                      ),
                      const SizedBox(height: 10),
                      AppButton(
                        label: 'Voltar',
                        variant: AppButtonVariant.secondary,
                        onPressed: _submitting ? null : _close,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _submit(bool requiresDetail) async {
    final detail = _detailController.text.trim();
    if (requiresDetail && detail.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Descreva o motivo para continuar.')),
      );
      _focusTimer?.cancel();
      _focusTimer = Timer(const Duration(milliseconds: 80), () {
        if (mounted && !_closing) _detailFocus.requestFocus();
      });
      return;
    }

    _focusTimer?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _submitting = true);
    final ok = await context.read<RideController>().cancelCurrentRide(
          reasonCode: _selectedCode!,
          reasonText: detail.isEmpty ? null : detail,
        );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      _closing = true;
      Navigator.of(context).pop(true);
    } else {
      final message = context.read<RideController>().error ??
          'Não foi possível cancelar a corrida.';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

class _CancellationHeader extends StatelessWidget {
  final VoidCallback onBack;
  const _CancellationHeader({required this.onBack});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 18, 6),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Voltar',
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              'Cancelar corrida',
              style: TextStyle(
                color: AppTheme.textColor(context),
                fontSize: 21,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CancellationNotice extends StatelessWidget {
  final String text;
  const _CancellationNotice({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3E0)
            .withOpacity(AppTheme.isDark(context) ? .12 : 1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFF59E0B).withOpacity(.35),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded, color: Color(0xFFF59E0B)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: AppTheme.textColor(context),
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CancellationLoading extends StatelessWidget {
  final VoidCallback onBack;
  const _CancellationLoading({required this.onBack});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _CancellationHeader(onBack: onBack),
        Divider(height: 1, color: AppTheme.borderColor(context)),
        const Expanded(
          child: Center(
            child: SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          ),
        ),
      ],
    );
  }
}

class _CancellationError extends StatelessWidget {
  final String message;
  final VoidCallback onBack;
  final VoidCallback onRetry;
  const _CancellationError({
    required this.message,
    required this.onBack,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _CancellationHeader(onBack: onBack),
        Divider(height: 1, color: AppTheme.borderColor(context)),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error_outline_rounded, size: 48),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: onRetry,
                  child: const Text('Tentar novamente'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
