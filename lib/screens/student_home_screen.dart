import 'package:flutter/material.dart';

import '../config/app_theme.dart';

class StudentHomeScreen extends StatelessWidget {
  const StudentHomeScreen({
    super.key,
    required this.onOpenLibrary,
    required this.onOpenPractice,
    required this.onOpenAiTutor,
    required this.studentName,
    required this.studentPhone,
    required this.studentEmail,
    required this.onForgotPassword,
    required this.onChangePassword,
    required this.onLogout,
    this.isGuest = false,
    this.onCreateAccount,
  });

  final VoidCallback onOpenLibrary;
  final VoidCallback onOpenPractice;
  final VoidCallback onOpenAiTutor;
  final String studentName;
  final String studentPhone;
  final String studentEmail;
  final VoidCallback onForgotPassword;
  final VoidCallback onChangePassword;
  final VoidCallback onLogout;
  final bool isGuest;
  final VoidCallback? onCreateAccount;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DrawerHeader(
                margin: EdgeInsets.zero,
                decoration: const BoxDecoration(color: AppTheme.green),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    const CircleAvatar(
                      backgroundColor: Colors.white,
                      foregroundColor: AppTheme.green,
                      child: Icon(Icons.person_rounded),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      studentName.isEmpty ? 'EUEE Prep Student' : studentName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isGuest
                          ? 'Exploring as a guest'
                          : studentPhone.isEmpty
                          ? 'Phone not provided'
                          : studentPhone,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    if (!isGuest)
                      Text(
                        studentEmail.isEmpty
                            ? 'Email not provided'
                            : studentEmail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
              if (isGuest)
                ListTile(
                  leading: const Icon(Icons.person_add_alt_1_rounded),
                  title: const Text('Create an account'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onCreateAccount?.call();
                  },
                )
              else ...[
                ListTile(
                  leading: const Icon(Icons.password_rounded),
                  title: const Text('Forgot password'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onForgotPassword();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.lock_reset_rounded),
                  title: const Text('Change password'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onChangePassword();
                  },
                ),
              ],
              const Spacer(),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.logout_rounded),
                title: Text(isGuest ? 'Exit guest mode' : 'Log out'),
                onTap: () {
                  Navigator.of(context).pop();
                  onLogout();
                },
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          Row(
            children: [
              Container(
                height: 46,
                width: 46,
                decoration: BoxDecoration(
                  color: AppTheme.green,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Icon(
                  Icons.school_rounded,
                  color: Colors.white,
                  size: 25,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      studentName.isEmpty ? 'EUEE Prep' : studentName,
                      style: const TextStyle(
                        color: AppTheme.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'ENTRANCE EXAM PREP',
                      style: TextStyle(
                        color: AppTheme.muted,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
              Builder(
                builder: (context) => IconButton(
                  onPressed: () => Scaffold.of(context).openDrawer(),
                  tooltip: 'Profile and settings',
                  icon: const Icon(Icons.account_circle_outlined),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppTheme.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 30),
          const Text(
            'Your next big step\nstarts here.',
            style: TextStyle(
              color: AppTheme.ink,
              fontSize: 30,
              height: 1.15,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Build confidence for your university entrance exam, one study session at a time.',
            style: TextStyle(
              color: AppTheme.muted,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 24),
          _PreparationCard(onOpenLibrary: onOpenLibrary),
          const SizedBox(height: 26),
          const _SectionHeader(
            title: 'Study tools',
            subtitle: 'Choose how you want to prepare today',
          ),
          const SizedBox(height: 14),
          _StudyToolCard(
            icon: Icons.edit_note_rounded,
            title: 'Practice questions',
            description:
                'Search the saved exam question bank offline, review questions, or build a timed quiz by subject and year.',
            actionLabel: 'Open Practice',
            onTap: onOpenPractice,
          ),
          const SizedBox(height: 12),
          _StudyToolCard(
            icon: Icons.auto_awesome_rounded,
            title: 'AI Tutor',
            description:
                'Ask for answers and step-by-step explanations grounded in entrance-exam questions. An internet connection is needed.',
            actionLabel: 'Open AI Tutor',
            onTap: onOpenAiTutor,
          ),
          const SizedBox(height: 26),
          const _SectionHeader(
            title: 'Explore subjects',
            subtitle: 'Core areas for entrance exam preparation',
          ),
          const SizedBox(height: 14),
          const Wrap(
            spacing: 9,
            runSpacing: 9,
            children: [
              _SubjectChip(label: 'Mathematics', icon: Icons.functions_rounded),
              _SubjectChip(label: 'Physics', icon: Icons.bolt_rounded),
              _SubjectChip(label: 'Chemistry', icon: Icons.science_rounded),
              _SubjectChip(label: 'Biology', icon: Icons.eco_rounded),
              _SubjectChip(label: 'English', icon: Icons.translate_rounded),
            ],
          ),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF6E4),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lightbulb_outline_rounded,
                    color: AppTheme.deepGreen),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Small, consistent study sessions can make a big difference. Your learning tools are being prepared.',
                    style: TextStyle(
                      color: AppTheme.deepGreen,
                      fontSize: 13,
                      height: 1.45,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StudyToolCard extends StatelessWidget {
  const _StudyToolCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final String actionLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 44,
              width: 44,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF4EF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: AppTheme.green),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppTheme.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    description,
                    style: const TextStyle(
                      color: AppTheme.muted,
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 7),
                  TextButton.icon(
                    onPressed: onTap,
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                    label: Text(actionLabel),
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

class _PreparationCard extends StatelessWidget {
  const _PreparationCard({required this.onOpenLibrary});

  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppTheme.green, AppTheme.deepGreen],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -30,
            right: -18,
            child: Icon(
              Icons.auto_stories_rounded,
              size: 138,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'ETHIOPIAN UNIVERSITY ENTRANCE EXAM',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Make every\nstudy hour count.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 25,
                  height: 1.16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Your books and practice materials, all in one place.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.tonalIcon(
                onPressed: onOpenLibrary,
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                label: const Text('Explore library'),
                style: FilledButton.styleFrom(
                  foregroundColor: AppTheme.deepGreen,
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: AppTheme.ink,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(color: AppTheme.muted, fontSize: 12),
        ),
      ],
    );
  }
}

class _SubjectChip extends StatelessWidget {
  const _SubjectChip({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE9EDE9)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: AppTheme.green),
          const SizedBox(width: 7),
          Text(
            label,
            style: const TextStyle(
              color: AppTheme.ink,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
