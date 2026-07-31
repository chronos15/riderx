import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uber_client_app/core/theme/app_theme.dart';
import 'package:uber_client_app/widgets/app_button.dart';
import 'package:uber_client_app/widgets/empty_state.dart';

void main() {
  testWidgets('botão principal executa a ação uma única vez', (tester) async {
    var taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppButton(
            label: 'Solicitar Rider X',
            icon: Icons.local_taxi_outlined,
            onPressed: () => taps++,
          ),
        ),
      ),
    );

    expect(find.text('Solicitar Rider X'), findsOneWidget);
    await tester.tap(find.text('Solicitar Rider X'));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('estado vazio apresenta título e orientação', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: EmptyState(
            title: 'Nenhuma corrida',
            message: 'Suas viagens aparecerão aqui.',
          ),
        ),
      ),
    );

    expect(find.text('Nenhuma corrida'), findsOneWidget);
    expect(find.text('Suas viagens aparecerão aqui.'), findsOneWidget);
  });
}
