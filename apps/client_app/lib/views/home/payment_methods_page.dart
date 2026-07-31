import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/empty_state.dart';

class PaymentMethodsPage extends StatefulWidget {
  const PaymentMethodsPage({super.key});

  @override
  State<PaymentMethodsPage> createState() => _PaymentMethodsPageState();
}

class _PaymentMethodsPageState extends State<PaymentMethodsPage> {
  final RideService service = RideService();
  late Future<List<Map<String, dynamic>>> future;
  bool loading = false;
  String? processingMethodId;

  @override
  void initState() {
    super.initState();
    future = service.paymentMethods();
  }

  void reload() {
    if (!mounted) return;
    setState(() {
      future = service.paymentMethods();
    });
  }

  Future<void> addMethod(String type, String label) async {
    if (loading) return;
    setState(() => loading = true);
    try {
      await service.addPaymentMethod(
        type: type,
        label: label,
        isDefault: false,
      ).timeout(const Duration(seconds: 20));
      reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Forma de pagamento adicionada.'),
          ),
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> addCard() async {
    await addMethod('card', 'Cartão e carteiras digitais');
  }

  Future<void> setDefaultMethod(Map<String, dynamic> method) async {
    final id = '${method['id'] ?? ''}'.trim();
    if (id.isEmpty ||
        method['is_default'] == true ||
        loading ||
        processingMethodId != null) {
      return;
    }
    setState(() => processingMethodId = id);
    try {
      await service
          .setDefaultPaymentMethod(id)
          .timeout(const Duration(seconds: 20));
      reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${method['label'] ?? 'Forma de pagamento'} definida como padrão.',
            ),
          ),
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => processingMethodId = null);
    }
  }

  Future<void> deleteMethod(Map<String, dynamic> method) async {
    final id = '${method['id'] ?? ''}'.trim();
    if (id.isEmpty || loading || processingMethodId != null) return;
    final label = '${method['label'] ?? 'Esta forma de pagamento'}';
    final isCard = '${method['type'] ?? ''}'.toLowerCase() == 'card';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isCard ? 'Excluir cartão?' : 'Excluir forma de pagamento?'),
        content: Text(
          isCard
              ? '$label será removido das preferências do Rider X. Cartões salvos continuam protegidos na Stripe e podem ser gerenciados durante o pagamento.'
              : '$label deixará de aparecer nas próximas viagens.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => processingMethodId = id);
    try {
      await service
          .deletePaymentMethod(id)
          .timeout(const Duration(seconds: 30));
      reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Forma de pagamento excluída.')),
        );
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => processingMethodId = null);
    }
  }

  Future<void> showMethodActions(Map<String, dynamic> method) async {
    if (loading || processingMethodId != null) return;
    final isDefault = method['is_default'] == true;
    final label = '${method['label'] ?? 'Forma de pagamento'}';
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      backgroundColor: AppTheme.cardColor(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                height: 4,
                width: 42,
                decoration: BoxDecoration(
                  color: AppTheme.borderColor(context),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(label, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            if (!isDefault)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.check_circle_outline_rounded),
                title: const Text('Definir como padrão'),
                subtitle: const Text('Usar automaticamente nas próximas viagens'),
                onTap: () => Navigator.of(sheetContext).pop('default'),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Excluir'),
              subtitle: const Text('Remover esta forma da Carteira'),
              textColor: const Color(0xFFDC2626),
              iconColor: const Color(0xFFDC2626),
              onTap: () => Navigator.of(sheetContext).pop('delete'),
            ),
          ],
        ),
      ),
    );

    if (action == 'default') {
      await setDefaultMethod(method);
    } else if (action == 'delete') {
      await deleteMethod(method);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error.toString().replaceAll('Exception:', '').trim(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Carteira')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
        children: [
          Text(
            'Formas de pagamento',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Escolha o padrão das próximas viagens. Os cartões salvos são gerenciados com segurança pela Stripe ao pagar.',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 24),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const AppShimmer(
                  child: Column(
                    children: [
                      SkeletonBox(height: 82, radius: 18),
                      SizedBox(height: 10),
                      SkeletonBox(height: 82, radius: 18),
                      SizedBox(height: 10),
                      SkeletonBox(height: 82, radius: 18),
                    ],
                  ),
                );
              }
              if (snapshot.hasError) {
                return EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: 'Não foi possível carregar',
                  message: '${snapshot.error}',
                );
              }
              final methods = snapshot.data ?? [];
              if (methods.isEmpty) {
                return const EmptyState(
                  icon: Icons.account_balance_wallet_outlined,
                  title: 'Carteira vazia',
                  message:
                      'Adicione Pix, cartão online ou dinheiro para utilizar nas viagens.',
                );
              }
              return Column(
                children: methods.map((method) {
                  final id = '${method['id'] ?? ''}';
                  final type = method['type']?.toString() ?? 'cash';
                  final isDefault = method['is_default'] == true;
                  final processing = processingMethodId == id;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: AppCard(
                      padding: EdgeInsets.zero,
                      child: InkWell(
                        onTap: processing
                            ? null
                            : isDefault
                                ? () => showMethodActions(method)
                                : () => setDefaultMethod(method),
                        borderRadius: BorderRadius.circular(18),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Container(
                                height: 50,
                                width: 50,
                                decoration: BoxDecoration(
                                  color: AppTheme.softCardColor(context),
                                  borderRadius: BorderRadius.circular(15),
                                ),
                                child: Icon(
                                  _icon(type),
                                  color: AppTheme.textColor(context),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      method['label']?.toString() ??
                                          type.toUpperCase(),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      isDefault
                                          ? 'Padrão para novas viagens'
                                          : 'Toque para definir como padrão',
                                      style:
                                          Theme.of(context).textTheme.bodyMedium,
                                    ),
                                  ],
                                ),
                              ),
                              if (processing)
                                const SizedBox(
                                  height: 22,
                                  width: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              else ...[
                                if (isDefault)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF3F8F65)
                                          .withOpacity(.12),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.check_circle_rounded,
                                          size: 16,
                                          color: Color(0xFF3F8F65),
                                        ),
                                        SizedBox(width: 5),
                                        Text(
                                          'Padrão',
                                          style: TextStyle(
                                            color: Color(0xFF3F8F65),
                                            fontWeight: FontWeight.w500,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                IconButton(
                                  tooltip: 'Mais opções',
                                  onPressed: () => showMethodActions(method),
                                  icon: const Icon(Icons.more_horiz_rounded),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 24),
          Text('Adicionar', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 14),
          AppButton(
            label: 'Usar Pix',
            icon: Icons.pix_rounded,
            variant: AppButtonVariant.secondary,
            loading: loading,
            onPressed: () => addMethod('pix', 'Pix online'),
          ),
          const SizedBox(height: 10),
          AppButton(
            label: 'Usar cartão online',
            icon: Icons.credit_card_rounded,
            variant: AppButtonVariant.secondary,
            loading: loading,
            onPressed: addCard,
          ),
          const SizedBox(height: 10),
          AppButton(
            label: 'Pagar em dinheiro',
            icon: Icons.payments_rounded,
            variant: AppButtonVariant.secondary,
            loading: loading,
            onPressed: () => addMethod('cash', 'Dinheiro'),
          ),
        ],
      ),
    );
  }

  IconData _icon(String type) {
    switch (type) {
      case 'pix':
        return Icons.pix_rounded;
      case 'card':
        return Icons.credit_card_rounded;
      default:
        return Icons.payments_rounded;
    }
  }
}
