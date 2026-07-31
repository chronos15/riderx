import 'package:flutter/material.dart';
import '../../models/ride_model.dart';
import '../../services/ride_service.dart';
import '../../widgets/app_skeleton.dart';
import '../../widgets/empty_state.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final RideService service = RideService();
  late Future<List<RideModel>> future;

  @override
  void initState() {
    super.initState();
    future = service.history();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico')),
      body: FutureBuilder<List<RideModel>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const AppListSkeleton(itemCount: 5);
          }

          if (snapshot.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Não foi possível carregar',
              message: snapshot.error.toString(),
            );
          }

          final rides = snapshot.data ?? [];
          if (rides.isEmpty) {
            return const EmptyState(
              icon: Icons.route_rounded,
              title: 'Nenhuma corrida por aqui',
              message: 'Suas viagens finalizadas aparecerão nesta tela com valor, motorista e rota.',
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(18),
            itemCount: rides.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final ride = rides[index];
              return Card(
                child: ListTile(
                  title: Text(ride.destinationAddress ?? 'Destino não informado', style: const TextStyle(fontWeight: FontWeight.w300)),
                  subtitle: Text(ride.pickupAddress ?? 'Origem não informada'),
                  trailing: Text(ride.finalPrice == null ? ride.status : 'R\$ ${ride.finalPrice!.toStringAsFixed(2).replaceAll('.', ',')}'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
