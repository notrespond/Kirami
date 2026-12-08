import 'package:flutter/animation.dart';

/// Shared motion tokens, aligned 1:1 with the HTML prototype.
const Cubic kCurveM3 = Cubic(0.2, 0.0, 0.0, 1.0);
const Cubic kCurveEmphasized = Cubic(0.05, 0.7, 0.1, 1.0);
const Cubic kCurveSpring = Cubic(0.34, 1.56, 0.64, 1.0);

const Duration kMicroMotion = Duration(milliseconds: 180);
const Duration kCardHoverIn = Duration(milliseconds: 240);
const Duration kCardHoverOut = Duration(milliseconds: 180);
const Duration kPopoverIn = Duration(milliseconds: 220);
const Duration kPopoverOut = Duration(milliseconds: 160);
const Duration kDockLayout = Duration(milliseconds: 260);
const Duration kDockWake = Duration(milliseconds: 180);
const Duration kDockHide = Duration(milliseconds: 260);
const Duration kPageTransition = Duration(milliseconds: 300);
