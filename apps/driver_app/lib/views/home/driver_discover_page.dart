import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

class DriverDiscoverPage extends StatefulWidget {
  const DriverDiscoverPage({super.key});

  @override
  State<DriverDiscoverPage> createState() => _DriverDiscoverPageState();
}

class _DriverDiscoverPageState extends State<DriverDiscoverPage> {
  int selected = 0;
  final items = const [
    (Icons.bookmark_rounded, 'Salvo'),
    (Icons.local_offer_rounded, 'Promoções'),
    (Icons.flight_rounded, 'Aeroportos'),
  ];

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final weekdays = const ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
            sliver: SliverList.list(
              children: [
                Text('Descubra', style: Theme.of(context).textTheme.displaySmall),
                const SizedBox(height: 16),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: List.generate(items.length, (index) {
                      final item = items[index];
                      final active = selected == index;
                      return Padding(
                        padding: EdgeInsets.only(right: index == items.length - 1 ? 0 : 10),
                        child: ChoiceChip(
                          selected: active,
                          showCheckmark: false,
                          avatar: Icon(item.$1, size: 19),
                          label: Text(item.$2),
                          onSelected: (_) => setState(() => selected = index),
                          side: BorderSide.none,
                          backgroundColor: AppTheme.softCardColor(context),
                          selectedColor: AppTheme.isDark(context)
                              ? const Color(0xFF333333)
                              : const Color(0xFFE9E9E9),
                          labelStyle: TextStyle(
                            color: AppTheme.textColor(context),
                            fontWeight: FontWeight.w400,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: List.generate(8, (index) {
                    final day = now.add(Duration(days: index));
                    return Column(
                      children: [
                        Text(
                          weekdays[day.weekday - 1],
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${day.day}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    );
                  }),
                ),
                const SizedBox(height: 20),
                Divider(color: AppTheme.borderColor(context)),
                const SizedBox(height: 92),
                Center(
                  child: Column(
                    children: [
                      Icon(
                        selected == 0
                            ? Icons.bookmark_border_rounded
                            : selected == 1
                                ? Icons.local_offer_outlined
                                : Icons.flight_takeoff_rounded,
                        size: 58,
                      ),
                      const SizedBox(height: 22),
                      Text('Nada ainda', style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: 360,
                        child: Text(
                          selected == 0
                              ? 'Salve áreas, eventos e oportunidades para consultar depois.'
                              : selected == 1
                                  ? 'Verifique de novo em breve para descobrir promoções e tendências na sua região.'
                                  : 'Oportunidades em aeroportos aparecerão quando estiverem disponíveis.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
