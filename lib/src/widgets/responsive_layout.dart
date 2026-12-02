import 'package:flutter/material.dart';

/// Adaptive, overflow-proof scaffold body for OneAuth screens.
///
/// - In comfortable vertical viewports (e.g. portrait), keeps [footer] pinned at
///   the bottom while [child] scrolls independently.
/// - In compact vertical viewports (e.g. landscape rotation or when the soft
///   keyboard is open), merges [child] and [footer] into a single scrollable
///   column so RenderFlex overflows cannot occur.
/// - Constrains content to [maxWidth] on wide/landscape viewports for clean readability
///   and respects horizontal/bottom [SafeArea] insets.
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
          final isCompactHeight = constraints.maxHeight < compactHeightThreshold;

          if (isCompactHeight || footer == null) {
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
                    Padding(padding: padding, child: child),
                    if (footer != null)
                      Padding(padding: footerPadding, child: footer!),
                  ],
                ),
              ),
            );
          }

          return Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, innerConstraints) {
                    return SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: _constrain(
                        minHeight: innerConstraints.maxHeight,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: centerVertically
                              ? MainAxisAlignment.center
                              : MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(padding: padding, child: child),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              _constrain(
                child: Padding(padding: footerPadding, child: footer!),
              ),
            ],
          );
        },
      ),
    );
  }
}
