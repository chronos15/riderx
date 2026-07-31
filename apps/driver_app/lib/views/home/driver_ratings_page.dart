import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/empty_state.dart';

class DriverRatingsPage extends StatefulWidget {
  const DriverRatingsPage({super.key});

  @override
  State<DriverRatingsPage> createState() => _DriverRatingsPageState();
}

class _DriverRatingsPageState extends State<DriverRatingsPage> {
  final RideService service = RideService();
  late Future<Map<String, dynamic>> future;

  @override
  void initState() {
    super.initState();
    future = service.ratingsSummary();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Minhas avaliações')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const AppDetailSkeleton();
          }
          if (snapshot.hasError) {
            return EmptyState(icon: Icons.cloud_off_rounded, title: 'Não foi possível carregar', message: snapshot.error.toString());
          }

          final data = snapshot.data ?? {};
          final rating = num.tryParse('${data['rating'] ?? 0}') ?? 0;
          final items = data['items'] is List ? data['items'] as List : const [];

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              AppCard(
                child: Row(children: [
                  Container(height: 54, width: 54, decoration: BoxDecoration(color: const Color(0xFFF59E0B).withOpacity(.12), borderRadius: BorderRadius.circular(18)), child: const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 30)),
                  const SizedBox(width: 14),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(rating == 0 ? 'Sem avaliações' : rating.toStringAsFixed(2), style: Theme.of(context).textTheme.headlineSmall),
                    Text('Média das avaliações recebidas', style: Theme.of(context).textTheme.bodyMedium),
                  ])),
                ]),
              ),
              const SizedBox(height: 16),
              if (items.isEmpty)
                const EmptyState(icon: Icons.reviews_rounded, title: 'Nenhum feedback ainda', message: 'Quando clientes avaliarem suas corridas, os comentários aparecerão aqui.')
              else
                ...items.map((item) {
                  final map = Map<String, dynamic>.from(item as Map);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: AppCard(
                      padding: const EdgeInsets.all(15),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 20),
                          const SizedBox(width: 6),
                          Text('${map['rating'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w400)),
                          const Spacer(),
                          Container(height: 8, width: 8, decoration: const BoxDecoration(color: AppTheme.primary, shape: BoxShape.circle)),
                        ]),
                        if (map['comment'] != null) ...[
                          const SizedBox(height: 8),
                          Text(map['comment'].toString(), style: Theme.of(context).textTheme.bodyMedium),
                        ],
                      ]),
                    ),
                  );
                }),
            ],
          );
        },
      ),
    );
  }
}
