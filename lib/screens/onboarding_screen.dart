import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/app_theme.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onComplete});

  final Future<void> Function() onComplete;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pageController = PageController();
  int _currentPage = 0;
  bool _finishing = false;
  String? _error;

  static const _slides = [
    _OnboardingSlide(
      eyebrow: 'LEARN WITH CONFIDENCE',
      title: 'Your Personal AI Tutor Is Here!',
      description:
          'Ask about a difficult topic or past exam question. Get clear explanations and ask follow-up questions whenever you need more help.',
      highlight: 'Ask. Understand. Learn. Repeat.',
      icon: Icons.smart_toy_rounded,
      visualTitle: 'AI Tutor',
      visualMessage: 'Why does this answer work?',
      visualReply: 'Let us work through it together.',
    ),
    _OnboardingSlide(
      eyebrow: 'STUDY ON YOUR SCHEDULE',
      title: 'Your Learning Never Stops!',
      description:
          'Search questions saved on your device by topic, subject, or exam year. Practise anywhere, even when you are offline.',
      highlight: 'Choose a topic. Practise anywhere.',
      icon: Icons.menu_book_rounded,
      visualTitle: 'Offline practice',
      visualMessage: 'Biology · 2018',
      visualReply: 'Works offline',
    ),
    _OnboardingSlide(
      eyebrow: 'YOUR FUTURE STARTS HERE',
      title: 'Your University Journey Starts Here!',
      description:
          'Practise real past EUEE questions, take timed quizzes, check your answers, and review explanations. AI guidance helps you study, but does not predict future exams.',
      highlight:
          'Practise past exams. Learn from mistakes. Prepare with confidence.',
      icon: Icons.school_rounded,
      visualTitle: 'Ready for what is next',
      visualMessage: 'Past exam question',
      visualReply: 'AI explanations are study support',
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _complete() async {
    if (_finishing) return;
    setState(() {
      _finishing = true;
      _error = null;
    });
    try {
      await widget.onComplete();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error =
              'Could not save your setup: ${error.toString().replaceFirst(RegExp(r'^Exception: '), '')}';
        });
      }
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  void _next() {
    if (_currentPage == _slides.length - 1) {
      _complete();
      return;
    }
    _pageController.nextPage(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 20, 6),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppTheme.green,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.school_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 9),
                  const Text(
                    'EUEE Prep',
                    style: TextStyle(
                      color: AppTheme.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  if (_currentPage < _slides.length - 1)
                    TextButton(
                      onPressed: _finishing ? null : _complete,
                      child: const Text('Skip'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _slides.length,
                onPageChanged: (page) => setState(() {
                  _currentPage = page;
                  _error = null;
                }),
                itemBuilder: (context, index) => _OnboardingPage(
                  slide: _slides[index],
                  pageNumber: index,
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: Color(0xFF9B2C23),
                    fontSize: 12,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      _slides.length,
                      (index) => AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        height: 8,
                        width: index == _currentPage ? 24 : 8,
                        decoration: BoxDecoration(
                          color: index == _currentPage
                              ? AppTheme.green
                              : const Color(0xFFD8E1DB),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _finishing ? null : _next,
                      icon: _finishing
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              _currentPage == _slides.length - 1
                                  ? Icons.rocket_launch_rounded
                                  : Icons.arrow_forward_rounded,
                              size: 19,
                            ),
                      label: Text(
                        _finishing
                            ? 'Getting things ready...'
                            : _currentPage == _slides.length - 1
                                ? 'Get Started'
                                : 'Next',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.green,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        textStyle: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OnboardingSlide {
  const _OnboardingSlide({
    required this.eyebrow,
    required this.title,
    required this.description,
    required this.highlight,
    required this.icon,
    required this.visualTitle,
    required this.visualMessage,
    required this.visualReply,
  });

  final String eyebrow;
  final String title;
  final String description;
  final String highlight;
  final IconData icon;
  final String visualTitle;
  final String visualMessage;
  final String visualReply;
}

class _OnboardingPage extends StatelessWidget {
  const _OnboardingPage({required this.slide, required this.pageNumber});

  final _OnboardingSlide slide;
  final int pageNumber;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final illustrationHeight =
            math.min(300.0, math.max(205.0, constraints.maxHeight * 0.43));
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: illustrationHeight,
                child: _OnboardingIllustration(
                  slide: slide,
                  pageNumber: pageNumber,
                ),
              ),
              const SizedBox(height: 23),
              Text(
                slide.eyebrow,
                style: const TextStyle(
                  color: AppTheme.green,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                slide.title,
                style: const TextStyle(
                  color: AppTheme.ink,
                  fontSize: 27,
                  height: 1.12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 11),
              Text(
                slide.description,
                style: const TextStyle(
                  color: AppTheme.muted,
                  fontSize: 14,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF4EF),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFD8E9DF)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.auto_awesome_rounded,
                      color: AppTheme.green,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        slide.highlight,
                        style: const TextStyle(
                          color: AppTheme.deepGreen,
                          fontSize: 13,
                          height: 1.35,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OnboardingIllustration extends StatelessWidget {
  const _OnboardingIllustration({
    required this.slide,
    required this.pageNumber,
  });

  final _OnboardingSlide slide;
  final int pageNumber;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFE7F3EC), Color(0xFFF5F8F3)],
        ),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: -34,
            right: -20,
            child: _SoftCircle(size: 140, color: const Color(0xFFD6EBDD)),
          ),
          Positioned(
            bottom: -55,
            left: -28,
            child: _SoftCircle(size: 155, color: const Color(0xFFE1EEE5)),
          ),
          Positioned(
            top: 20,
            left: 20,
            child: _FloatingIcon(
              icon: pageNumber == 0
                  ? Icons.question_mark_rounded
                  : pageNumber == 1
                      ? Icons.wifi_off_rounded
                      : Icons.auto_stories_rounded,
            ),
          ),
          Positioned(
            top: 36,
            right: 24,
            child: _FloatingIcon(
              icon: pageNumber == 0
                  ? Icons.functions_rounded
                  : pageNumber == 1
                      ? Icons.menu_book_rounded
                      : Icons.emoji_events_rounded,
            ),
          ),
          if (pageNumber == 0)
            _TutorIllustration(slide: slide)
          else if (pageNumber == 1)
            _OfflineIllustration(slide: slide)
          else
            _UniversityIllustration(slide: slide),
        ],
      ),
    );
  }
}

class _TutorIllustration extends StatelessWidget {
  const _TutorIllustration({required this.slide});

  final _OnboardingSlide slide;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          top: 42,
          left: 28,
          child: _FloatingMessage(
            icon: Icons.chat_bubble_outline_rounded,
            text: slide.visualMessage,
          ),
        ),
        Positioned(
          bottom: 34,
          right: 22,
          child: _FloatingMessage(
            icon: Icons.check_circle_rounded,
            text: slide.visualReply,
            emphasized: true,
          ),
        ),
        Container(
          height: 126,
          width: 126,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(40),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1D1D583B),
                blurRadius: 28,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                height: 90,
                width: 90,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF4EF),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Icon(slide.icon, size: 52, color: AppTheme.green),
              ),
              const Positioned(
                top: 16,
                right: 17,
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: Color(0xFFE9A93B),
                  size: 21,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OfflineIllustration extends StatelessWidget {
  const _OfflineIllustration({required this.slide});

  final _OnboardingSlide slide;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          left: 34,
          bottom: 38,
          child: Transform.rotate(
            angle: -0.12,
            child: Container(
              height: 112,
              width: 78,
              decoration: BoxDecoration(
                color: const Color(0xFFF4D7A7),
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x183A523F),
                    blurRadius: 12,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: const Icon(
                Icons.menu_book_rounded,
                size: 43,
                color: AppTheme.deepGreen,
              ),
            ),
          ),
        ),
        Container(
          height: 190,
          width: 142,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppTheme.ink,
            borderRadius: BorderRadius.circular(25),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1D1D583B),
                blurRadius: 24,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(17),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.menu_book_rounded,
                        color: AppTheme.green, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        slide.visualTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.ink,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
                Text(
                  slide.visualMessage,
                  style: const TextStyle(
                    color: AppTheme.ink,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 9),
                for (var i = 0; i < 3; i++)
                  Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    height: 6,
                    width: i == 2 ? 68 : 98,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE9EEE9),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF4EF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.wifi_off_rounded,
                          size: 12, color: AppTheme.green),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          slide.visualReply,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.deepGreen,
                            fontSize: 8,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _UniversityIllustration extends StatelessWidget {
  const _UniversityIllustration({required this.slide});

  final _OnboardingSlide slide;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          bottom: 30,
          child: Container(
            height: 78,
            width: 190,
            decoration: BoxDecoration(
              color: const Color(0xFFD3E5D9),
              borderRadius: BorderRadius.circular(100),
            ),
          ),
        ),
        Positioned(
          top: 52,
          child: Icon(
            Icons.school_rounded,
            size: 105,
            color: AppTheme.deepGreen.withValues(alpha: 0.82),
          ),
        ),
        Positioned(
          bottom: 39,
          right: 42,
          child: Container(
            height: 94,
            width: 76,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(13),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x183A523F),
                  blurRadius: 12,
                  offset: Offset(0, 5),
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.check_circle_rounded,
                    color: AppTheme.green, size: 22),
                const SizedBox(height: 6),
                Container(
                  width: 42,
                  height: 5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E9E3),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  width: 32,
                  height: 5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E9E3),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          bottom: 45,
          left: 46,
          child: Container(
            height: 69,
            width: 69,
            decoration: BoxDecoration(
              color: const Color(0xFFF1CB80),
              borderRadius: BorderRadius.circular(24),
            ),
            child: const Icon(
              Icons.school_outlined,
              size: 39,
              color: AppTheme.deepGreen,
            ),
          ),
        ),
        Positioned(
          top: 24,
          right: 25,
          child: _FloatingMessage(
            icon: Icons.auto_awesome_rounded,
            text: slide.visualTitle,
            emphasized: true,
          ),
        ),
      ],
    );
  }
}

class _FloatingMessage extends StatelessWidget {
  const _FloatingMessage({
    required this.icon,
    required this.text,
    this.emphasized = false,
  });

  final IconData icon;
  final String text;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 175),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: emphasized ? AppTheme.green : Colors.white,
        borderRadius: BorderRadius.circular(13),
        boxShadow: const [
          BoxShadow(
            color: Color(0x103A523F),
            blurRadius: 12,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: emphasized ? Colors.white : AppTheme.green,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: emphasized ? Colors.white : AppTheme.ink,
                fontSize: 9,
                height: 1.2,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingIcon extends StatelessWidget {
  const _FloatingIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 38,
      width: 38,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(13),
        boxShadow: const [
          BoxShadow(
            color: Color(0x103A523F),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Icon(icon, size: 19, color: AppTheme.green),
    );
  }
}

class _SoftCircle extends StatelessWidget {
  const _SoftCircle({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: size,
      width: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
