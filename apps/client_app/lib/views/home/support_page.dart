import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/empty_state.dart';

class SupportPage extends StatefulWidget {
  final String? rideId;
  const SupportPage({super.key, this.rideId});

  @override
  State<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends State<SupportPage> {
  final RideService service = RideService();
  final subjectController = TextEditingController();
  final messageController = TextEditingController();
  late Future<List<Map<String, dynamic>>> future;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    future = service.supportTickets();
  }

  @override
  void dispose() {
    subjectController.dispose();
    messageController.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (subjectController.text.trim().isEmpty || messageController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Informe o assunto e a mensagem.')));
      return;
    }
    setState(() => loading = true);
    try {
      await service.createSupportTicket(
        subject: subjectController.text.trim(),
        message: messageController.text.trim(),
        rideId: widget.rideId,
        category: widget.rideId == null ? 'general' : 'ride',
        priority: 'normal',
      );
      subjectController.clear();
      messageController.clear();
      setState(() {
        future = service.supportTickets();
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mensagem enviada para o suporte.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ajuda')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
        children: [
          Text('Como podemos ajudar?', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          Text(widget.rideId == null ? 'Envie uma mensagem ou acompanhe seus chamados.' : 'A mensagem será vinculada à viagem selecionada.', style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 22),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTextField(controller: subjectController, label: 'Assunto', hint: 'Cobrança, segurança, rota...', icon: Icons.help_outline_rounded),
                const SizedBox(height: 12),
                TextField(
                  controller: messageController,
                  minLines: 4,
                  maxLines: 7,
                  style: const TextStyle(fontWeight: FontWeight.w300),
                  decoration: const InputDecoration(
                    labelText: 'Mensagem',
                    hintText: 'Explique o que aconteceu',
                    alignLabelWithHint: true,
                    prefixIcon: Padding(
                      padding: EdgeInsets.only(bottom: 82),
                      child: Icon(Icons.edit_note_rounded),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                AppButton(label: 'Enviar mensagem', icon: Icons.send_rounded, loading: loading, onPressed: submit),
              ],
            ),
          ),
          const SizedBox(height: 28),
          Text('Meus chamados', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 14),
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
              final tickets = snapshot.data ?? [];
              if (tickets.isEmpty) {
                return const EmptyState(icon: Icons.support_agent_rounded, title: 'Nenhum chamado', message: 'Suas conversas com o suporte aparecerão aqui.');
              }
              return Column(
                children: tickets.map((ticket) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: AppCard(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(color: AppTheme.softCardColor(context), borderRadius: BorderRadius.circular(15)),
                          child: Icon(Icons.support_agent_rounded, color: AppTheme.textColor(context)),
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(ticket['subject']?.toString() ?? 'Chamado', style: Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 3),
                              Text(_statusLabel(ticket['status']?.toString()), style: Theme.of(context).textTheme.bodyMedium),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: AppTheme.mutedColor(context)),
                      ],
                    ),
                  ),
                )).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  String _statusLabel(String? value) {
    switch (value) {
      case 'closed': return 'Concluído';
      case 'in_progress': return 'Em atendimento';
      default: return 'Recebido';
    }
  }
}
