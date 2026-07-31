import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_text_field.dart';

class RideRatingPage extends StatefulWidget {
  final String rideId;
  const RideRatingPage({super.key, required this.rideId});

  @override
  State<RideRatingPage> createState() => _RideRatingPageState();
}

class _RideRatingPageState extends State<RideRatingPage> {
  final RideService service = RideService();
  final commentController = TextEditingController();
  int rating = 5;
  bool loading = false;
  String? message;
  String? error;

  @override
  void dispose() {
    commentController.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    setState(() {
      loading = true;
      error = null;
      message = null;
    });
    try {
      await service.submitRating(
        rideId: widget.rideId,
        rating: rating,
        comment: commentController.text.trim(),
      );
      setState(() => message = 'Avaliação enviada com sucesso. Obrigado pelo feedback!');
    } catch (e) {
      setState(() => error = e.toString().replaceAll('Exception:', '').trim());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Avaliar corrida')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Como foi sua viagem?', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                Text('Sua avaliação ajuda a manter a qualidade da plataforma.', style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (index) {
                    final value = index + 1;
                    final selected = value <= rating;
                    return IconButton(
                      onPressed: () => setState(() => rating = value),
                      icon: Icon(
                        selected ? Icons.star_rounded : Icons.star_border_rounded,
                        color: selected ? const Color(0xFFF59E0B) : const Color(0xFFB8C2D2),
                        size: 34,
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 14),
                AppTextField(
                  controller: commentController,
                  label: 'Comentário opcional',
                  hint: 'Conte brevemente como foi a experiência',
                  icon: Icons.chat_bubble_outline_rounded,
                ),
                if (message != null) ...[
                  const SizedBox(height: 12),
                  _InfoBox(message: message!, success: true),
                ],
                if (error != null) ...[
                  const SizedBox(height: 12),
                  _InfoBox(message: error!, success: false),
                ],
                const SizedBox(height: 18),
                AppButton(label: 'Enviar avaliação', icon: Icons.check_rounded, loading: loading, onPressed: submit),
              ],
            ),
          ),
          const SizedBox(height: 16),
          AppCard(
            child: Row(
              children: [
                Container(
                  height: 42,
                  width: 42,
                  decoration: BoxDecoration(color: AppTheme.primary.withOpacity(.08), borderRadius: BorderRadius.circular(15)),
                  child: const Icon(Icons.verified_user_outlined, color: AppTheme.primary),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('Avaliações são vinculadas à corrida e podem ser revisadas pela operação.', style: Theme.of(context).textTheme.bodyMedium)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  final String message;
  final bool success;
  const _InfoBox({required this.message, required this.success});

  @override
  Widget build(BuildContext context) {
    final color = success ? const Color(0xFF16A34A) : const Color(0xFFDC2626);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color.withOpacity(.08), borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withOpacity(.18))),
      child: Text(message, style: TextStyle(color: color, fontWeight: FontWeight.w300)),
    );
  }
}
