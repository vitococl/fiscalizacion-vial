import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_category.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_models.dart';
import 'package:waze_fiscalizacion/ui/core/widgets/hazard_pin_widget.dart';

void main() {
  testWidgets(
    'HazardPinWidget renderiza el ícono del peligro, contador de densidad y responde al toque',
    (WidgetTester tester) async {
      var tapped = false;
      final item = MapHazardItem.fromConsolidatedJson({
        'id': 'waze_test',
        'source': 'waze',
        'wazeUuid': 'test-uuid',
        'category': 'pothole',
        'reliability': 10,
        'lat': -33.48895,
        'lng': -70.739279,
        'nearbyReportsCount': 4,
        'street': 'Real Audiencia',
        'city': 'Maipú',
        'timestampMillis': 1800000000000,
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: HazardPinWidget(
                item: item,
                isSelected: false,
                onTap: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(HazardCategory.pothole.icon), findsOneWidget);
      expect(find.text('×4'), findsOneWidget);
      await tester.tap(find.byType(HazardPinWidget));
      expect(tapped, isTrue);
    },
  );
}
