import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../widgets/kirami_micro_loader.dart';

/// Compact light "测速 / 重测" control for the current VOD result sources.
class SearchLatencyButton extends StatefulWidget {
  const SearchLatencyButton({
    super.key,
    required this.latency,
    required this.testing,
    required this.onPressed,
  });

  final ValueListenable<Map<String, int>> latency;
  final ValueListenable<bool> testing;
  final VoidCallback onPressed;

  @override
  State<SearchLatencyButton> createState() => _SearchLatencyButtonState();
}

class _SearchLatencyButtonState extends State<SearchLatencyButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<bool>(
      valueListenable: widget.testing,
      builder: (context, testing, _) {
        return ValueListenableBuilder<Map<String, int>>(
          valueListenable: widget.latency,
          builder: (context, latency, _) {
            final measured = latency.values.any((value) => value != 0);
            return Semantics(
              button: true,
              label: testing ? '测速中' : '测速',
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: testing ? null : widget.onPressed,
                  child: AnimatedContainer(
                    key: const Key('search-latency-button'),
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _hover && !testing
                          ? cs.surfaceContainerHighest
                          : cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (testing)
                          const KiramiMicroLoader(size: 14)
                        else
                          Icon(
                            Icons.speed_rounded,
                            size: 14,
                            color: cs.onSurfaceVariant,
                          ),
                        const SizedBox(width: 5),
                        Text(
                          testing
                              ? '测速中'
                              : measured
                              ? '重测'
                              : '测速',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
