import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// Calcula la envolvente convexa (polígono operativo) y los límites geográficos
/// a partir de los puntos de los feeds de Waze y del Partner.
class PolygonCalculator {
  const PolygonCalculator._();

  /// Algoritmo Monotone Chain O(N log N) para obtener la envolvente convexa.
  /// Retorna una lista vacía si hay menos de 3 puntos no colineales.
  static List<LatLng> computeConvexHull(Iterable<LatLng> rawPoints) {
    final uniqueMap = <String, LatLng>{};
    for (final p in rawPoints) {
      if (p.latitude.isFinite && p.longitude.isFinite) {
        final key =
            '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';
        uniqueMap[key] = p;
      }
    }

    final pts = uniqueMap.values.toList();
    if (pts.length < 3) return const [];

    pts.sort((a, b) {
      final cmpX = a.longitude.compareTo(b.longitude);
      return cmpX != 0 ? cmpX : a.latitude.compareTo(b.latitude);
    });

    double cross(LatLng o, LatLng a, LatLng b) {
      return (a.longitude - o.longitude) * (b.latitude - o.latitude) -
          (a.latitude - o.latitude) * (b.longitude - o.longitude);
    }

    final lower = <LatLng>[];
    for (final p in pts) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower.last, p) <= 0) {
        lower.removeLast();
      }
      lower.add(p);
    }

    final upper = <LatLng>[];
    for (var i = pts.length - 1; i >= 0; i--) {
      final p = pts[i];
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper.last, p) <= 0) {
        upper.removeLast();
      }
      upper.add(p);
    }

    lower.removeLast();
    upper.removeLast();
    final hull = [...lower, ...upper];
    return hull.length >= 3 ? hull : const [];
  }

  /// Calcula el `LatLngBounds` que encierra todos los puntos activos,
  /// expandiendo un margen mínimo cuando hay solo 1 punto o puntos muy cercanos.
  static LatLngBounds? computeBounds(Iterable<LatLng> points) {
    var minLat = double.infinity;
    var maxLat = -double.infinity;
    var minLng = double.infinity;
    var maxLng = -double.infinity;
    var hasAny = false;

    for (final p in points) {
      if (!p.latitude.isFinite || !p.longitude.isFinite) continue;
      hasAny = true;
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    if (!hasAny) return null;

    // Garantizar una extensión mínima (~800 m) si hay un solo punto
    const minSpanDeg = 0.008;
    if ((maxLat - minLat) < minSpanDeg) {
      final mid = (maxLat + minLat) / 2;
      minLat = mid - minSpanDeg / 2;
      maxLat = mid + minSpanDeg / 2;
    }
    if ((maxLng - minLng) < minSpanDeg) {
      final mid = (maxLng + minLng) / 2;
      minLng = mid - minSpanDeg / 2;
      maxLng = mid + minSpanDeg / 2;
    }

    return LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng));
  }
}
