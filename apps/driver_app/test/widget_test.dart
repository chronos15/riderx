import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uber_driver_app/core/theme/app_theme.dart';
import 'package:uber_driver_app/widgets/app_button.dart';
import 'package:uber_driver_app/widgets/empty_state.dart';

void main() {
  testWidgets('botão online respeita o estado de carregamento', (tester) async {
    var taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AppButton(
            label: 'Ficar online',
            loading: true,
            onPressed: () => taps++,
          ),
        ),
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byType(AppButton));
    await tester.pump();
    expect(taps, 0);
  });

  testWidgets('estado vazio de chamadas é legível', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: EmptyState(
            title: 'Sem chamadas agora',
            message: 'Continue online para receber novas corridas.',
          ),
        ),
      ),
    );

    expect(find.text('Sem chamadas agora'), findsOneWidget);
    expect(find.text('Continue online para receber novas corridas.'), findsOneWidget);
  });
}
