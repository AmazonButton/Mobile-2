import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'app_motion.dart';

enum GuideMood { welcome, guiding, waiting, happy }

/// Clean, production-grade contextual guidance banner used across auth & pairing flows.
class AuthGuide extends StatelessWidget {
  final String message;
  final GuideMood mood;
  final bool large;

  const AuthGuide({
    super.key,
    required this.message,
    this.mood = GuideMood.guiding,
    this.large = false,
  });

  ({Color bg, Color border, Color iconBg, Color iconColor, IconData icon})
  _palette() {
    switch (mood) {
      case GuideMood.happy:
        return (
          bg: const Color(0xFFF0FDF4),
          border: const Color(0xFFBBF7D0),
          iconBg: const Color(0xFFDCFCE7),
          iconColor: const Color(0xFF15803D),
          icon: LucideIcons.circleCheck,
        );
      case GuideMood.waiting:
        return (
          bg: const Color(0xFFEFF6FF),
          border: const Color(0xFFBFDBFE),
          iconBg: const Color(0xFFDBEAFE),
          iconColor: const Color(0xFF1D4ED8),
          icon: LucideIcons.loader,
        );
      case GuideMood.welcome:
        return (
          bg: const Color(0xFFF0F9FF),
          border: const Color(0xFFBAE6FD),
          iconBg: const Color(0xFFE0F2FE),
          iconColor: const Color(0xFF0E6BA8),
          icon: LucideIcons.shieldCheck,
        );
      case GuideMood.guiding:
        return (
          bg: const Color(0xFFF8FAFC),
          border: const Color(0xFFE2E8F0),
          iconBg: const Color(0xFFE0F2FE),
          iconColor: const Color(0xFF0E6BA8),
          icon: LucideIcons.info,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final p = _palette();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: AnimatedContainer(
        duration: reducedMotion ? Duration.zero : AppMotion.uiDuration,
        curve: AppMotion.easeOut,
        padding: EdgeInsets.symmetric(
          horizontal: large ? 18 : 14,
          vertical: large ? 16 : 12,
        ),
        decoration: BoxDecoration(
          color: p.bg,
          border: Border.all(color: p.border, width: 1),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: large ? 40 : 34,
              height: large ? 40 : 34,
              decoration: BoxDecoration(
                color: p.iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                p.icon,
                size: large ? 20 : 17,
                color: p.iconColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AnimatedSwitcher(
                duration: reducedMotion ? Duration.zero : AppMotion.uiDuration,
                switchInCurve: AppMotion.easeOut,
                switchOutCurve: AppMotion.easeOut,
                child: Align(
                  key: ValueKey<String>(message),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    message,
                    textAlign: TextAlign.start,
                    style: TextStyle(
                      fontSize: large ? 15 : 13.5,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.1,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AuthStepSize extends StatelessWidget {
  final Widget child;
  final Duration duration;
  final AlignmentGeometry alignment;
  final Curve curve;
  const AuthStepSize({
    super.key,
    required this.child,
    required this.duration,
    this.alignment = Alignment.center,
    this.curve = AppMotion.easeOut,
  });
  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? child
      : AnimatedSize(
          duration: duration,
          alignment: alignment,
          curve: curve,
          child: child,
        );
}
