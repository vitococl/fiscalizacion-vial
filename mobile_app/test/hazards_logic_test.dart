import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_category.dart';
import 'package:waze_fiscalizacion/domain/models/hazard_models.dart';
import 'package:waze_fiscalizacion/domain/models/pin_color_group.dart';
import 'package:waze_fiscalizacion/domain/use_cases/merge_feeds_use_case.dart';
import 'package:waze_fiscalizacion/domain/use_cases/polygon_calculator.dart';

void main() {
  group('HazardCategory.classifyWazeAlert', () {
    test('acepta peligros municipales permanentes (baches, semáforos, señales, construcción)', () {
      expect(
        HazardCategory.classifyWazeAlert(
          type: 'HAZARD',
          subtype: 'HAZARD_ON_ROAD_POT_HOLE',
        ),
        equals(HazardCategory.pothole),
      );
      expect(
        HazardCategory.classifyWazeAlert(
          type: 'HAZARD',
          subtype: 'HAZARD_ON_ROAD_TRAFFIC_LIGHT_FAULT',
        ),
        equals(HazardCategory.trafficLight),
      );
      expect(
        HazardCategory.classifyWazeAlert(
          type: 'HAZARD',
          subtype: 'HAZARD_ON_SHOULDER_MISSING_SIGN',
        ),
        equals(HazardCategory.missingSign),
      );
      expect(
        HazardCategory.classifyWazeAlert(
          type: 'HAZARD',
          subtype: 'HAZARD_ON_ROAD_CONSTRUCTION',
        ),
        equals(HazardCategory.construction),
      );
      expect(
        HazardCategory.classifyWazeAlert(type: 'CONSTRUCTION', subtype: ''),
        equals(HazardCategory.construction),
      );
    });

    test(
      'excluye accidentes, vehículos detenidos, clima, policía y atascos',
      () {
        expect(
          HazardCategory.classifyWazeAlert(
            type: 'ACCIDENT',
            subtype: 'ACCIDENT_MAJOR',
          ),
          isNull,
        );
        expect(
          HazardCategory.classifyWazeAlert(
            type: 'HAZARD',
            subtype: 'HAZARD_ON_SHOULDER_CAR_STOPPED',
          ),
          isNull,
        );
        expect(
          HazardCategory.classifyWazeAlert(
            type: 'HAZARD',
            subtype: 'HAZARD_ON_ROAD_CAR_STOPPED',
          ),
          isNull,
        );
        expect(
          HazardCategory.classifyWazeAlert(
            type: 'HAZARD',
            subtype: 'HAZARD_WEATHER_FLOOD',
          ),
          isNull,
        );
        expect(
          HazardCategory.classifyWazeAlert(type: 'WEATHERHAZARD', subtype: ''),
          isNull,
        );
        expect(
          HazardCategory.classifyWazeAlert(type: 'POLICE', subtype: ''),
          isNull,
        );
        expect(
          HazardCategory.classifyWazeAlert(type: 'JAM', subtype: ''),
          isNull,
        );
      },
    );
  });

  group('PinColorGroup y coordenadas Waze', () {
    test('clasifica confiabilidad Waze en amarillo (<=6), naranja (7-8) y rojo (9-10)', () {
      expect(
        PinColorGroup.fromWazeReliability(5),
        equals(PinColorGroup.wazeLowYellow),
      );
      expect(
        PinColorGroup.fromWazeReliability(6),
        equals(PinColorGroup.wazeLowYellow),
      );
      expect(
        PinColorGroup.fromWazeReliability(7),
        equals(PinColorGroup.wazeMedOrange),
      );
      expect(
        PinColorGroup.fromWazeReliability(8),
        equals(PinColorGroup.wazeMedOrange),
      );
      expect(
        PinColorGroup.fromWazeReliability(9),
        equals(PinColorGroup.wazeHighRed),
      );
      expect(
        PinColorGroup.fromWazeReliability(10),
        equals(PinColorGroup.wazeHighRed),
      );
    });

    test(
      'convierte coordenadas x=lng, y=lat correctamente desde JSON de Waze',
      () {
        final alert = WazeHazardAlert.tryFromJson({
          'uuid': 'abc-123',
          'type': 'HAZARD',
          'subtype': 'HAZARD_ON_ROAD_POT_HOLE',
          'pubMillis': 1794830001000,
          'reliability': 10,
          'confidence': 4,
          'reportRating': 3,
          'nThumbsUp': 2,
          'location': {'x': -70.739279, 'y': -33.48895},
          'street': 'Real Audiencia',
          'city': 'Maipú',
          'country': 'CI',
        });

        expect(alert, isNotNull);
        expect(alert!.position.latitude, closeTo(-33.48895, 1e-6));
        expect(alert.position.longitude, closeTo(-70.739279, 1e-6));
      },
    );
  });

  group('MergeFeedsUseCase (Deduplicación Waze vs Partner y regla 24h)', () {
    const mergeUseCase = MergeFeedsUseCase();
    const basePoint = LatLng(-33.48895, -70.739279);
    // ~22 metros al norte
    const nearbyPoint = LatLng(-33.48875, -70.739279);
    // ~150 metros al norte
    const farPoint = LatLng(-33.48750, -70.739279);

    WazeHazardAlert makeWaze({
      required String uuid,
      HazardCategory category = HazardCategory.pothole,
      LatLng position = basePoint,
      int pubMillis = 1000000,
    }) {
      return WazeHazardAlert(
        uuid: uuid,
        category: category,
        rawType: 'HAZARD',
        rawSubtype: 'HAZARD_ON_ROAD_POT_HOLE',
        position: position,
        pubMillis: pubMillis,
        reliability: 9,
        confidence: 3,
        reportRating: 3,
        thumbsUp: 1,
        street: 'Real Audiencia',
        city: 'Maipú',
        country: 'CI',
        reportDescription: '',
      );
    }

    PartnerVerifiedEvent makePartner({
      required String id,
      String? wazeUuid,
      required VerificationStatus status,
      HazardCategory category = HazardCategory.pothole,
      LatLng position = basePoint,
      required int verifiedAtMillis,
    }) {
      return PartnerVerifiedEvent(
        id: id,
        wazeUuid: wazeUuid,
        category: category,
        subtype: 'HAZARD_ON_ROAD_POT_HOLE',
        status: status,
        severity: status == VerificationStatus.existing
            ? SeverityLevel.high
            : SeverityLevel.none,
        position: position,
        street: 'Real Audiencia',
        city: 'Maipú',
        notes: '',
        vehicleId: 'MOVIL-01',
        verifiedAtMillis: verifiedAtMillis,
        updatedAtMillis: verifiedAtMillis,
      );
    }

    test('ignora reporte Waze si coincide por cercanía <=50m y mismo tipo con un Existente (verde)', () {
      const now = 200000000;
      final result = mergeUseCase.execute(
        wazeAlerts: [makeWaze(uuid: 'new-waze-uuid', position: nearbyPoint)],
        partnerEvents: [
          makePartner(
            id: 'ver-1',
            wazeUuid: 'older-uuid',
            status: VerificationStatus.existing,
            position: basePoint,
            verifiedAtMillis: now - 3600000,
          ),
        ],
        nowMillis: now,
      );

      expect(result.length, equals(1));
      expect(result.first.isPartnerVerified, isTrue);
      expect(
        result.first.colorGroup,
        equals(PinColorGroup.verifiedExistingGreen),
      );
    });

    test(
      'NO ignora reporte Waze cercano si es de otro tipo de peligro distinto',
      () {
        const now = 200000000;
        final result = mergeUseCase.execute(
          wazeAlerts: [
            makeWaze(
              uuid: 'waze-traffic-light',
              category: HazardCategory.trafficLight,
              position: nearbyPoint,
            ),
          ],
          partnerEvents: [
            makePartner(
              id: 'ver-pothole',
              status: VerificationStatus.existing,
              category: HazardCategory.pothole,
              position: basePoint,
              verifiedAtMillis: now - 3600000,
            ),
          ],
          nowMillis: now,
        );

        expect(result.length, equals(2));
      },
    );

    test('NO ignora reporte Waze del mismo tipo si está a >50m', () {
      const now = 200000000;
      final result = mergeUseCase.execute(
        wazeAlerts: [makeWaze(uuid: 'far-waze', position: farPoint)],
        partnerEvents: [
          makePartner(
            id: 'ver-1',
            status: VerificationStatus.existing,
            position: basePoint,
            verifiedAtMillis: now - 3600000,
          ),
        ],
        nowMillis: now,
      );

      expect(result.length, equals(2));
    });

    test('ignora reporte Waze si coincide con un Descartado (morado) de hace menos de 24 horas', () {
      const now = 200000000;
      const twoHoursMs = 2 * 3600 * 1000;
      final result = mergeUseCase.execute(
        wazeAlerts: [makeWaze(uuid: 'waze-1', position: nearbyPoint)],
        partnerEvents: [
          makePartner(
            id: 'ver-disc',
            status: VerificationStatus.discarded,
            position: basePoint,
            verifiedAtMillis: now - twoHoursMs,
          ),
        ],
        nowMillis: now,
      );

      expect(result.length, equals(1));
      expect(result.first.isPartnerVerified, isTrue);
      expect(
        result.first.colorGroup,
        equals(PinColorGroup.verifiedDiscardedPurple),
      );
    });

    test('VUELVE a mostrar reporte Waze si reaparece >=24h después de haber sido Descartado', () {
      const now = 200000000;
      const twentyFiveHoursMs = 25 * 3600 * 1000;
      final result = mergeUseCase.execute(
        wazeAlerts: [makeWaze(uuid: 'waze-reappeared', position: nearbyPoint)],
        partnerEvents: [
          makePartner(
            id: 'ver-disc-old',
            status: VerificationStatus.discarded,
            position: basePoint,
            verifiedAtMillis: now - twentyFiveHoursMs,
          ),
        ],
        nowMillis: now,
      );

      expect(result.length, equals(1));
      expect(result.first.isWazeLive, isTrue);
      expect(result.first.reappearedAfterDiscard, isTrue);
      expect(result.first.colorGroup, equals(PinColorGroup.wazeHighRed));
    });
  });

  group('PolygonCalculator', () {
    test('calcula envolvente convexa y bounds válidos', () {
      const pts = [
        LatLng(-33.40, -70.70),
        LatLng(-33.50, -70.70),
        LatLng(-33.50, -70.80),
        LatLng(-33.40, -70.80),
        LatLng(-33.45, -70.75), // punto interior
      ];

      final hull = PolygonCalculator.computeConvexHull(pts);
      expect(hull.length, equals(4));

      final bounds = PolygonCalculator.computeBounds(pts);
      expect(bounds, isNotNull);
      expect(bounds!.south, closeTo(-33.50, 1e-5));
      expect(bounds.north, closeTo(-33.40, 1e-5));
    });
  });
}
