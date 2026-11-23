import 'package:flutter/material.dart';

import '../../../../domain/models/hazard_models.dart';

/// Pin en forma de gota invertida con ícono de peligro, insignia de estado
/// o contador de reportes cercanos (`×N`).
class HazardPinWidget extends StatelessWidget {
  const HazardPinWidget({
    super.key,
    required this.item,
    required this.isSelected,
    required this.onTap,
  });

  final MapHazardItem item;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scale = isSelected ? 1.22 : 1.0;

    IconData? badgeIcon;
    Color badgeColor = const Color(0xFF37474F);

    if (item.isPartnerVerified) {
      switch (item.status) {
        case VerificationStatus.validated:
          badgeIcon = Icons.check_rounded;
          badgeColor = const Color(0xFF4A148C);
        case VerificationStatus.discarded:
          badgeIcon = Icons.close_rounded;
          badgeColor = const Color(0xFF0D47A1);
        case VerificationStatus.solved:
          badgeIcon = Icons.done_all_rounded;
          badgeColor = const Color(0xFF1B5E20);
        case null:
          break;
      }
    } else if (item.hasReappeared) {
      badgeIcon = Icons.replay_rounded;
      badgeColor = const Color(0xFF37474F);
    }

    final showCountPill = item.nearbyReportsCount > 1;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedScale(
        scale: scale,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutBack,
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: 48,
          height: 54,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.topCenter,
            children: [
              if (isSelected)
                Positioned(
                  bottom: 0,
                  child: Container(
                    width: 20,
                    height: 8,
                    decoration: BoxDecoration(
                      color: item.pinColor.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              Positioned.fill(
                child: CustomPaint(
                  painter: _TeardropPinPainter(
                    fillColor: item.pinColor,
                    borderColor: isSelected
                        ? const Color(0xFF111827)
                        : Colors.white,
                    borderWidth: isSelected ? 3.0 : 2.2,
                  ),
                ),
              ),
              Positioned(
                top: 8,
                child: Icon(
                  item.category.icon,
                  size: 20,
                  color: item.iconColor,
                ),
              ),
              if (showCountPill)
                Positioned(
                  top: -4,
                  right: -2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4.5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: Colors.white, width: 1.4),
                    ),
                    child: Text(
                      '×${item.nearbyReportsCount}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                )
              else if (badgeIcon != null)
                Positioned(
                  top: -2,
                  right: 2,
                  child: Container(
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Icon(badgeIcon, size: 11, color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TeardropPinPainter extends CustomPainter {
  const _TeardropPinPainter({
    required this.fillColor,
    required this.borderColor,
    required this.borderWidth,
  });

  final Color fillColor;
  final Color borderColor;
  final double borderWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    const r = 17.0;
    const cy = 19.0;
    final tipY = size.height - 3.0;

    final path = Path()
      ..moveTo(cx, tipY)
      ..quadraticBezierTo(cx - r * 0.95, cy + r * 0.75, cx - r, cy)
      ..arcToPoint(
        Offset(cx + r, cy),
        radius: const Radius.circular(r),
        largeArc: true,
        clockwise: true,
      )
      ..quadraticBezierTo(cx + r * 0.95, cy + r * 0.75, cx, tipY)
      ..close();

    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.55), 4.0, true);

    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(path, fillPaint);

    final strokePaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderWidth
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _TeardropPinPainter oldDelegate) {
    return oldDelegate.fillColor != fillColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.borderWidth != borderWidth;
  }
}
