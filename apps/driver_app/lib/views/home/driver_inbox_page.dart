import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../controllers/driver_controller.dart';
import '../../controllers/driver_setup_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ride_service.dart';
import '../../services/supabase_service.dart';
import '../../widgets/app_skeleton.dart';
import 'driver_documents_page.dart';

class DriverInboxPage extends StatefulWidget {
  const DriverInboxPage({super.key});

  @override
  State<DriverInboxPage> createState() => _DriverInboxPageState();
}

class _DriverInboxPageState extends State<DriverInboxPage> {
  int tab = 0;
  late Future<List<Map<String, dynamic>>> _tickets;

  @override
  void initState() {
    super.initState();
    _tickets = _loadTickets();
  }

  Future<List<Map<String, dynamic>>> _loadTickets() async {
    final rows = await SupabaseService.client
        .from('support_tickets')
        .select()
        .order('created_at', ascending: false)
        .limit(50)
        .timeout(const Duration(seconds: 12));
    return (rows as List)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  Future<void> _refreshTickets() async {
    setState(() => _tickets = _loadTickets());
    await _tickets;
  }

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<DriverSetupController>();
    final driver = context.watch<DriverController>();
    final notificationCount = _notificationItems(setup, driver).length;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Caixa de entrada',
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                ),
                if (tab == 1)
                  IconButton.filledTonal(
                    tooltip: 'Novo chamado',
                    onPressed: () => _openNewTicket(context),
                    icon: const Icon(Icons.add_comment_outlined),
                  ),
              ],
            ),
          ),
          Row(
            children: [
              Expanded(
                child: _TabButton(
                  label: 'Notificações',
                  active: tab == 0,
                  badge: notificationCount > 0 ? '$notificationCount' : null,
                  onTap: () => setState(() => tab = 0),
                ),
              ),
              Expanded(
                child: _TabButton(
                  label: 'Suporte',
                  active: tab == 1,
                  onTap: () => setState(() => tab = 1),
                ),
              ),
            ],
          ),
          Divider(height: 1, color: AppTheme.borderColor(context)),
          Expanded(
            child: tab == 0
                ? _NotificationsList(items: _notificationItems(setup, driver))
                : _SupportTickets(
                    future: _tickets,
                    onRefresh: _refreshTickets,
                    onCreate: () => _openNewTicket(context),
                  ),
          ),
        ],
      ),
    );
  }

  List<_NotificationData> _notificationItems(
    DriverSetupController setup,
    DriverController driver,
  ) {
    final items = <_NotificationData>[];
    if (!driver.approved) {
      if (setup.missingCount > 0) {
        items.add(
          _NotificationData(
            title: 'Complete seu cadastro',
            subtitle: '${setup.missingCount} requisito(s) ainda estão pendentes.',
            icon: Icons.assignment_late_outlined,
            action: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DriverDocumentsPage()),
            ),
          ),
        );
      } else {
        items.add(
          const _NotificationData(
            title: 'Cadastro em análise',
            subtitle: 'Você será avisado quando a revisão for concluída.',
            icon: Icons.hourglass_top_rounded,
          ),
        );
      }
    }
    if (setup.documents.any((item) => item.rejected)) {
      items.add(
        _NotificationData(
          title: 'Documento precisa ser reenviado',
          subtitle: 'Abra os documentos para visualizar o motivo da reprovação.',
          icon: Icons.error_outline_rounded,
          action: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const DriverDocumentsPage()),
          ),
        ),
      );
    }
    if (driver.approved && !driver.online) {
      items.add(
        const _NotificationData(
          title: 'Você já pode dirigir',
          subtitle: 'Seu cadastro foi aprovado. Fique online quando estiver pronto.',
          icon: Icons.verified_rounded,
        ),
      );
    }
    if (items.isEmpty) {
      items.add(
        const _NotificationData(
          title: 'Tudo certo por aqui',
          subtitle: 'Não há nenhuma ação necessária no momento.',
          icon: Icons.check_circle_outline_rounded,
        ),
      );
    }
    return items;
  }

  Future<void> _openNewTicket(BuildContext context) async {
    final subject = TextEditingController();
    final message = TextEditingController();
    final formKey = GlobalKey<FormState>();
    var sending = false;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            8,
            24,
            MediaQuery.viewInsetsOf(context).bottom + 24,
          ),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Novo chamado',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: subject,
                  decoration: const InputDecoration(labelText: 'Assunto'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Informe o assunto'
                      : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: message,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Descreva como podemos ajudar',
                    alignLabelWithHint: true,
                  ),
                  validator: (value) => value == null || value.trim().length < 10
                      ? 'Descreva o problema com mais detalhes'
                      : null,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: sending
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          setSheetState(() => sending = true);
                          try {
                            await RideService().createSupportTicket(
                              subject: subject.text.trim(),
                              message: message.text.trim(),
                            );
                            if (!sheetContext.mounted) return;
                            Navigator.of(sheetContext).pop();
                            await _refreshTickets();
                            if (mounted) {
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                const SnackBar(
                                  content: Text('Chamado enviado ao suporte.'),
                                ),
                              );
                            }
                          } catch (e) {
                            setSheetState(() => sending = false);
                            if (sheetContext.mounted) {
                              ScaffoldMessenger.of(sheetContext).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    e.toString().replaceAll('Exception:', '').trim(),
                                  ),
                                ),
                              );
                            }
                          }
                        },
                  icon: sending
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_rounded),
                  label: Text(sending ? 'Enviando…' : 'Enviar chamado'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    subject.dispose();
    message.dispose();
  }
}

class _NotificationsList extends StatelessWidget {
  final List<_NotificationData> items;
  const _NotificationsList({required this.items});

  @override
  Widget build(BuildContext context) => ListView.separated(
        padding: const EdgeInsets.only(top: 10),
        itemCount: items.length,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          color: AppTheme.borderColor(context),
        ),
        itemBuilder: (context, index) {
          final item = items[index];
          return ListTile(
            contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
            leading: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: AppTheme.softCardColor(context),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(item.icon),
            ),
            title: Text(item.title),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(item.subtitle),
            ),
            trailing: item.action == null
                ? null
                : const Icon(Icons.chevron_right_rounded),
            onTap: item.action,
          );
        },
      );
}

class _SupportTickets extends StatelessWidget {
  final Future<List<Map<String, dynamic>>> future;
  final Future<void> Function() onRefresh;
  final VoidCallback onCreate;
  const _SupportTickets({
    required this.future,
    required this.onRefresh,
    required this.onCreate,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const AppListSkeleton(
            itemCount: 5,
            padding: EdgeInsets.fromLTRB(24, 18, 24, 32),
          );
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_off_outlined, size: 56),
                  const SizedBox(height: 14),
                  const Text('Não foi possível carregar o suporte.'),
                  const SizedBox(height: 14),
                  OutlinedButton(
                    onPressed: onRefresh,
                    child: const Text('Tentar novamente'),
                  ),
                ],
              ),
            ),
          );
        }
        final tickets = snapshot.data ?? const [];
        if (tickets.isEmpty) {
          return _SupportEmpty(onCreate: onCreate);
        }
        return RefreshIndicator(
          onRefresh: onRefresh,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 40),
            itemCount: tickets.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final ticket = tickets[index];
              final status = ticket['status']?.toString() ?? 'open';
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.cardColor(context),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppTheme.borderColor(context)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ticket['subject']?.toString() ?? 'Chamado',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            ticket['message']?.toString() ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    _TicketBadge(status: status),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool active;
  final String? badge;
  final VoidCallback onTap;
  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 15),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: active ? FontWeight.w500 : FontWeight.w300,
                    color: active
                        ? AppTheme.textColor(context)
                        : AppTheme.mutedColor(context),
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: AppTheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      badge!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 4,
            color: active ? AppTheme.textColor(context) : Colors.transparent,
          ),
        ],
      ),
    );
  }
}

class _SupportEmpty extends StatelessWidget {
  final VoidCallback onCreate;
  const _SupportEmpty({required this.onCreate});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.support_agent_rounded, size: 58),
            const SizedBox(height: 18),
            Text(
              'Nenhum chamado aberto',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 10),
            Text(
              'Quando precisar de ajuda, abra um chamado para nossa equipe.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add_comment_outlined),
              label: const Text('Novo chamado'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TicketBadge extends StatelessWidget {
  final String status;
  const _TicketBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final resolved = status == 'resolved' || status == 'closed';
    final color = resolved ? const Color(0xFF2A9D55) : const Color(0xFFF59E0B);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        resolved ? 'Resolvido' : 'Aberto',
        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _NotificationData {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback? action;
  const _NotificationData({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.action,
  });
}
