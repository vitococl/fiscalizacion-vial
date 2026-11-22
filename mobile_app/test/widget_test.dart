import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_category.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_models.dart';
import 'package:waze_fiscalizacion/ui/core/widgets/hazard_pin_widget.dart';

void main() {
  testWidgets(
    'HazardPinWidget renderiza el ícono del tipo de peligro y responde al toque',
    (WidgetTester tester) async {
      var tapped = false;
      final alert = WazeHazardAlert(
        uuid: 'test-uuid',
        category: HazardCategory.pothole,
        rawType: 'HAZARD',
        rawSubtype: 'HAZARD_ON_ROAD_POT_HOLE',
        position: const LatLng(-33.48895, -70.739279),
        pubMillis: 1794830001000,
        reliability: 10,
        confidence: 5,
        reportRating: 3,
        thumbsUp: 2,
        street: 'Real Audiencia',
        city: 'Maipú',
        country: 'CI',
        reportDescription: '',
      );
      final item = MapHazardItem.fromWaze(alert);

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
      await tester.tap(find.byType(HazardPinWidget));
      expect(tapped, isTrue);
    },
  );
}
