import 'package:flutter/material.dart';

/// Adaptive, overflow-proof scaffold body for OneAuth screens.
///
/// Uses a single unified [SingleChildScrollView] widget tree across all
/// viewport heights so opening the soft keyboard or rotating the device never
/// swaps subtrees or unmounts focused [TextField] widgets:
/// - In comfortable vertical viewports (e.g. portrait), keeps [footer] pinned
///   at the bottom via [MainAxisAlignment.spaceBetween].
/// - In compact vertical viewports (e.g. landscape rotation or when the soft
///   keyboard is open), [child] and [footer] scroll together smoothly without
///   RenderFlex overflows.
/// - Constrains content to [maxWidth] on wide/landscape viewports for clean
///   readability and respects horizontal/bottom [SafeArea] insets.
class OneAuthResponsiveBody extends StatelessWidget {
  final Widget child;
  final Widget? footer;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry footerPadding;
  final double maxWidth;
  final double compactHeightThreshold;
  final bool centerVertically;

  const OneAuthResponsiveBody({
    super.key,
    required this.child,
    this.footer,
    this.padding = const EdgeInsets.all(24.0),
    this.footerPadding = const EdgeInsets.fromLTRB(24.0, 12.0, 24.0, 24.0),
    this.maxWidth = 560.0,
    this.compactHeightThreshold = 440.0,
    this.centerVertically = false,
  });

  Widget _constrain({required Widget child, double minHeight = 0.0}) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, minHeight: minHeight),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: _constrain(
              minHeight: constraints.maxHeight,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: footer != null
                    ? MainAxisAlignment.spaceBetween
                    : (centerVertically
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (centerVertically && footer != null)
                    const SizedBox.shrink(),
                  Padding(padding: padding, child: child),
                  if (footer != null)
                    Padding(padding: footerPadding, child: footer!),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
