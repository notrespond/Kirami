import 'package:flutter/animation.dart';

/// Shared navigation motion tokens.
///
/// Only the continuous state controller may use a spring curve, and only for
/// a single rotation segment. Impulse keyframes stay on the linear controller
/// so their per-segment curves cannot be truncated by overflow.
const Cubic curveM3 = Cubic(0.2, 0.0, 0.0, 1.0);
const Cubic curveSpring = Cubic(0.34, 1.56, 0.64, 1.0);

const Duration navStateMotion = Duration(milliseconds: 220);
const Duration navImpulseMotion = Duration(milliseconds: 420);
const Duration navHoverMotion = Duration(milliseconds: 180);
const Duration navPressMotion = Duration(milliseconds: 110);
