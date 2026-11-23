import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:waze_fiscalizacion/data/repositories/hazards_repository.dart';
import 'package:waze_fiscalizacion/data/services/consolidated_api_service.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_category.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_models.dart';
import 'package:waze_fiscalizacion/domain/models/pin_color_group.dart';
import 'package:waze_fiscalizacion/domain/use_cases/polygon_calculator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Modelos consolidados, radios por tipo y etiquetas de estado', () {
    test('radios diferenciados: 90m para semáforos y 50m para baches', () {
      expect(HazardCategory.trafficLight.matchingRadiusMeters, equals(90.0));
      expect(HazardCategory.pothole.matchingRadiusMeters, equals(50.0));
    });

    test('usa nombres de estado sin nombres de colores en etiquetas', () {
      for (final group in PinColorGroup.values) {
        final lower = group.shortLabel.toLowerCase();
        expect(lower.contains('amarillo'), isFalse);
        expect(lower.contains('naranja'), isFalse);
        expect(lower.contains('rojo'), isFalse);
        expect(lower.contains('morado'), isFalse);
        expect(lower.contains('azul'), isFalse);
        expect(lower.contains('verde'), isFalse);
      }

      expect(
        PinColorGroup.validated.representativeColor,
        equals(const Color(0xFF7B1FA2)),
      );
      expect(
        PinColorGroup.discarded.representativeColor,
        equals(const Color(0xFF1565C0)),
      );
      expect(
        PinColorGroup.solved.representativeColor,
        equals(const Color(0xFF2E7D32)),
      );
    });

    test(
      'parsea feed consolidado con magvar, densidad de reportes y polígono',
      () {
        final rawJson = jsonEncode({
          'tileRegion': 'row',
          'wazeStale': false,
          'polygon': [
            [-33.48, -70.75],
            [-33.50, -70.75],
            [-33.49, -70.72],
          ],
          'events': [
            {
              'id': 'waze_tl1',
              'source': 'waze',
              'stateGroup': 'waze_high',
              'wazeUuid': 'tl1',
              'category': 'traffic_light',
              'reliability': 10,
              'lat': -33.4883,
              'lng': -70.7392,
              'magvar': 90,
              'nearbyReportsCount': 3,
              'street': 'Pajaritos',
              'city': 'Maipú',
              'timestampMillis': 1800000000000,
            },
            {
              'id': 'ver_1',
              'source': 'partner',
              'sourceOrigin': 'inspector',
              'stateGroup': 'solved',
              'status': 'solved',
              'category': 'pothole',
              'severity': 'none',
              'lat': -33.4500,
              'lng': -70.7500,
              'nearbyReportsCount': 1,
              'street': 'El Cobre',
              'city': 'Pudahuel',
              'vehicleId': 'MOVIL-01',
              'timestampMillis': 1800000000000,
            },
          ],
        });

        final parsed = parseConsolidatedFeedBody(rawJson);
        expect(parsed.polygon.length, equals(3));
        expect(parsed.items.length, equals(2));

        final wazeItem = parsed.items.first;
        expect(wazeItem.isWazeLive, isTrue);
        expect(wazeItem.nearbyReportsCount, equals(3));
        expect(wazeItem.cardinalHeadingLabel, equals('E (90°)'));

        final partnerItem = parsed.items.last;
        expect(partnerItem.isPartnerVerified, isTrue);
        expect(partnerItem.status, equals(VerificationStatus.solved));
        expect(partnerItem.colorGroup, equals(PinColorGroup.solved));
      },
    );
  });

  group('Cola offline y absorción optimista local (HazardsRepository)', () {
    test('encola cambios sin señal y absorbe reportes cercanos de semáforo (<=90m)', () async {
      SharedPreferences.setMockInitialValues({});

      var failNetwork = false;
      final mockClient = MockClient((req) async {
        if (failNetwork) {
          throw Exception('Sin conexión móvil');
        }
        if (req.url.path == '/api/consolidated-feed') {
          return http.Response(
            jsonEncode({
              'tileRegion': 'row',
              'wazeStale': false,
              'polygon': [],
              'events': [
                {
                  'id': 'waze_tl_a',
                  'source': 'waze',
                  'wazeUuid': 'tl_a',
                  'category': 'traffic_light',
                  'reliability': 10,
                  'lat': -33.48830,
                  'lng': -70.739279,
                  'nearbyReportsCount': 2,
                  'street': 'Pajaritos',
                  'city': 'Maipú',
                  'timestampMillis': 1800000000000,
                },
                {
                  'id': 'waze_tl_b',
                  'source': 'waze',
                  'wazeUuid': 'tl_b',
                  'category': 'traffic_light',
                  'reliability': 8,
                  'lat': -33.48895, // ~72m al sur (dentro del radio de 90m de semáforo)
                  'lng': -70.739279,
                  'nearbyReportsCount': 2,
                  'street': '5 de Abril',
                  'city': 'Maipú',
                  'timestampMillis': 1800000000000,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 500);
      });

      final api = ConsolidatedApiService(client: mockClient);
      final repo = HazardsRepository(apiService: api);
      const settings = AppFeedSettings(
        partnerApiBaseUrl: 'http://localhost:3000',
        apiToken: 'token_prueba_123',
        tileRegion: WazeTileRegion.auto,
        vehicleId: 'MOVIL-01',
        showPolygonOutline: true,
      );

      final initial = await repo.refreshAll(settings);
      expect(initial.items.length, equals(2));

      // Simular pérdida de señal al validar uno de los semáforos
      failNetwork = true;
      final (offlineSnap, _, queued) = await repo.submitMutation(
        settings: settings,
        draft: const EventMutationDraft(
          localMutationId: 'local_1',
          wazeUuid: 'tl_a',
          sourceOrigin: 'waze',
          category: HazardCategory.trafficLight,
          subtype: 'HAZARD_ON_ROAD_TRAFFIC_LIGHT_FAULT',
          status: VerificationStatus.validated,
          severity: SeverityLevel.critical,
          position: LatLng(-33.48830, -70.739279),
          street: 'Pajaritos',
          city: 'Maipú',
          notes: 'Semáforo apagado en cruce completo',
          vehicleId: 'MOVIL-01',
          verifiedAtMillis: 1800000050000,
        ),
      );

      expect(queued, isTrue);
      expect(offlineSnap.pendingOfflineCount, equals(1));
      // Ambos reportes de semáforo a 72m quedaron absorbidos en 1 solo pin Validado pendiente de sincronizar
      expect(offlineSnap.items.length, equals(1));
      expect(
        offlineSnap.items.first.status,
        equals(VerificationStatus.validated),
      );
      expect(offlineSnap.items.first.pendingSync, isTrue);
      expect(offlineSnap.items.first.nearbyReportsCount, equals(2));
    });
  });

  group('PolygonCalculator', () {
    test('calcula envolvente convexa y bounds válidos', () {
      const pts = [
        LatLng(-33.40, -70.70),
        LatLng(-33.50, -70.70),
        LatLng(-33.50, -70.80),
        LatLng(-33.40, -70.80),
        LatLng(-33.45, -70.75),
      ];

      final hull = PolygonCalculator.computeConvexHull(pts);
      expect(hull.length, equals(4));
    });
  });
}
