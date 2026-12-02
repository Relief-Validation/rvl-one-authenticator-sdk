import 'package:flutter/material.dart';
import '../core/theme.dart';
import 'snack_bar.dart';

/// Reusable Number Matching choice card shared across Enrollment, Change Auth Type,
/// and Transaction Verification push screens.
class OneAuthNumberMatchingCard extends StatelessWidget {
  final List<String> choices;
  final bool isLoading;
  final ValueChanged<String> onNumberSelected;

  const OneAuthNumberMatchingCard({
    super.key,
    required this.choices,
    required this.isLoading,
    required this.onNumberSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      decoration: BoxDecoration(
        color: OneAuthColors.primaryBlue.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: OneAuthColors.primaryBlue, width: 1.5),
      ),
      child: Column(
        children: [
          const Text(
            'MATCHING NUMBERS',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: OneAuthColors.primaryBlue,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 16),
          if (isLoading)
            const SizedBox(
              height: 48,
              child: Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: choices
                  .map(
                    (choice) => _NumberChoiceBox(
                      number: choice,
                      onTap: () => onNumberSelected(choice),
                    ),
                  )
                  .toList(),
            ),
        ],
      ),
    );
  }
}

class _NumberChoiceBox extends StatelessWidget {
  final String number;
  final VoidCallback onTap;

  const _NumberChoiceBox({
    required this.number,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 72,
        height: 48,
        decoration: BoxDecoration(
          color: const Color(0xFFE8EEF5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: const Color(0xFF1E293B),
            width: 1.5,
          ),
        ),
        child: Center(
          child: Text(
            number,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0F172A),
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable animated phone mockup illustrating an incoming OneAuth push notification banner.
class OneAuthAnimatedPushPhonePreview extends StatefulWidget {
  final bool isMatching;
  final String headerText;
  final String bannerText;
  final String hintSnackbarMessage;

  const OneAuthAnimatedPushPhonePreview({
    super.key,
    required this.isMatching,
    this.headerText = 'Push Notification',
    required this.bannerText,
    this.hintSnackbarMessage =
        'Please respond using the notification banner at the top of your screen.',
  });

  @override
  State<OneAuthAnimatedPushPhonePreview> createState() =>
      _OneAuthAnimatedPushPhonePreviewState();
}

class _OneAuthAnimatedPushPhonePreviewState
    extends State<OneAuthAnimatedPushPhonePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(seconds: 3),
      vsync: this,
    )..repeat();

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1),
      end: const Offset(0, 0.2),
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.elasticOut,
    ));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = OneAuthTheme.isDarkMode(context);

    return Center(
      child: Container(
        width: 240,
        height: 300,
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[900] : Colors.grey[200],
          borderRadius: BorderRadius.circular(30),
          border: Border.all(
            color: isDark ? Colors.grey[800]! : Colors.grey[400]!,
            width: 4,
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: 40,
              left: 0,
              right: 0,
              child: Column(
                children: [
                  Text(
                    widget.headerText,
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.grey,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            SlideTransition(
              position: _slideAnimation,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 20,
                            height: 20,
                            decoration: const BoxDecoration(
                              color: OneAuthColors.primaryBlue,
                              shape: BoxShape.circle,
                            ),
                            child: const Center(
                              child: Icon(
                                Icons.security,
                                color: Colors.white,
                                size: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'OneAuth',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                          const Spacer(),
                          const Text(
                            'now',
                            style: TextStyle(fontSize: 9, color: Colors.grey),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.bannerText,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (!widget.isMatching) ...[
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            _PreviewActionPill(
                              label: 'NO',
                              backgroundColor: Colors.grey[200]!,
                              textColor: Colors.redAccent,
                              onTap: () => OneAuthSnackBar.show(
                                context,
                                message: widget.hintSnackbarMessage,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _PreviewActionPill(
                              label: 'YES',
                              backgroundColor: OneAuthColors.primaryBlue,
                              textColor: Colors.white,
                              onTap: () => OneAuthSnackBar.show(
                                context,
                                message: widget.hintSnackbarMessage,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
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

class _PreviewActionPill extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color textColor;
  final VoidCallback onTap;

  const _PreviewActionPill({
    required this.label,
    required this.backgroundColor,
    required this.textColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: textColor,
          ),
        ),
      ),
    );
  }
}
