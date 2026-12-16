import 'package:flutter/material.dart';

import '../../state/app_controller.dart';

class WelcomeOnboardingDialog extends StatefulWidget {
  final AppController controller;
  const WelcomeOnboardingDialog({
    super.key,
    required this.controller,
  });

  @override
  State<WelcomeOnboardingDialog> createState() =>
      _WelcomeOnboardingDialogState();
}

class _WelcomeOnboardingDialogState extends State<WelcomeOnboardingDialog> {
  final PageController _pageCtrl = PageController();
  int _pageIndex = 0;

  static const _slides = [
    (
      icon: Icons.hub_rounded,
      color: Color(0xFF00897B),
      titleBn: 'ইন্টারনেট ছাড়াই অফলাইন মেশ চ্যাট ও কল',
      titleEn: 'Offline Wi-Fi + BLE Mesh Messaging & Calls',
      descBn:
          'সিম বা ইন্টারনেট ছাড়াই কাছের বন্ধুদের সাথে সরাসরি অথবা অন্য বন্ধুদের ফোনের মাধ্যমে রিলে করে কথা বলুন ও মেসেজ পাঠান।',
      descEn:
          'Chat, share voice notes, and place Voice/Video calls directly or across multi-hop Saved Friend chains—zero internet required.',
    ),
    (
      icon: Icons.video_library_rounded,
      color: Color(0xFF1E88E5),
      titleBn: '৫০ মেগাবাইট অংশে ফাইল ও নিরাপদ সুরক্ষা',
      titleEn: '50 MB Smart Segments & Thermal Guard',
      descBn:
          '৫০০ মেগাবাইট পর্যন্ত বড় ভিডিও/ফাইল ৫০ মেগাবাইট অংশে বেছে পাঠান এবং ডাউনলোড মাঝপথে থামলেও প্রাপ্ত অংশ প্লে করুন।',
      descEn:
          'Pick 50 MB segments to send or resume, play partially downloaded videos anytime (saved 14 days), with automatic phone overheat & battery protection.',
    ),
    (
      icon: Icons.radar_rounded,
      color: Color(0xFFD32F2F),
      titleBn: 'ট্যাকটিক্যাল জিপিএস রাডার ও ইমার্জেন্সি SOS',
      titleEn: 'Tactical GPS Radar & Offline SOS',
      descBn:
          'কম্পাস রাডারে বন্ধুদের দিক ও দূরত্ব দেখুন এবং বিপদে পড়লে লক স্ক্রিনে অ্যালার্টসহ জরুরি SOS সংকেত পাঠান।',
      descEn:
          'Track saved friends on the offline compass radar with path breadcrumbs, and wake locked screens immediately during urgent calls or SOS alerts.',
    ),
  ];

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await widget.controller.completeWelcomeOnboarding();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLast = _pageIndex == _slides.length - 1;

    return PopScope(
      canPop: false,
      child: AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 315,
                child: PageView.builder(
                  controller: _pageCtrl,
                  itemCount: _slides.length,
                  onPageChanged: (i) => setState(() => _pageIndex = i),
                  itemBuilder: (context, index) {
                    final slide = _slides[index];
                    return SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 34,
                            backgroundColor: slide.color.withValues(alpha: 0.14),
                            child: Icon(
                              slide.icon,
                              size: 36,
                              color: slide.color,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            slide.titleBn,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            slide.titleEn,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            slide.descBn,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            slide.descEn,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(_slides.length, (i) {
                  final active = i == _pageIndex;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: active ? 20 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: active
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _finish,
            child: const Text('Skip / এড়িয়ে যান'),
          ),
          FilledButton.icon(
            onPressed: isLast
                ? _finish
                : () {
                    _pageCtrl.nextPage(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                    );
                  },
            icon: Icon(isLast ? Icons.check_circle_outline : Icons.arrow_forward),
            label: Text(isLast ? 'Start / শুরু করুন' : 'Next / পরেরটি'),
          ),
        ],
      ),
    );
  }
}
