import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../bloc/auth_cubit.dart';
import '../../config/app_theme.dart';
import '../../utils/ethiopian_phone.dart';

class AuthScreen extends StatelessWidget {
  const AuthScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        return switch (state.flowStep) {
          AuthFlowStep.login => const _LoginForm(),
          AuthFlowStep.registration => const _RegistrationForm(),
          AuthFlowStep.verifyEmail => const _EmailVerificationForm(),
        };
      },
    );
  }
}

class _LoginForm extends StatefulWidget {
  const _LoginForm();

  @override
  State<_LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<_LoginForm> {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _obscurePassword = true;

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final phone = normalizeEthiopianPhone(_phone.text)!;
    await context.read<AuthCubit>().login(
          phone: phone,
          password: _password.text,
        );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        final submitting = state.status == AuthStatus.submitting;
        return _AuthLayout(
          eyebrow: 'WELCOME BACK',
          title: 'Continue your\nstudy journey.',
          description:
              'Sign in with your phone number to access your learning space.',
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PhoneField(controller: _phone),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _password,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      tooltip:
                          _obscurePassword ? 'Show password' : 'Hide password',
                      onPressed: () => setState(
                        () => _obscurePassword = !_obscurePassword,
                      ),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (value) => value == null || value.isEmpty
                      ? 'Enter your password'
                      : null,
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed:
                        submitting ? null : () => showPasswordRecovery(context),
                    child: const Text('Forgot password?'),
                  ),
                ),
                if (state.errorMessage != null)
                  _ErrorMessage(message: state.errorMessage!),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: submitting ? null : _submit,
                  child: submitting
                      ? const _ButtonProgress()
                      : const Text('Sign in'),
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: submitting
                      ? null
                      : context.read<AuthCubit>().showRegistration,
                  child: const Text('New here? Create a student account'),
                ),
                TextButton.icon(
                  onPressed: submitting
                      ? null
                      : context.read<AuthCubit>().startGuestSession,
                  icon: const Icon(Icons.explore_outlined),
                  label: const Text('Explore as guest'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RegistrationForm extends StatefulWidget {
  const _RegistrationForm();

  @override
  State<_RegistrationForm> createState() => _RegistrationFormState();
}

class _RegistrationFormState extends State<_RegistrationForm> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _school = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _obscurePassword = true;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _address.dispose();
    _school.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    await context.read<AuthCubit>().register(
          name: _name.text.trim(),
          phone: normalizeEthiopianPhone(_phone.text)!,
          email: _email.text.trim(),
          address: _address.text.trim(),
          school: _school.text.trim(),
          password: _password.text,
        );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        final submitting = state.status == AuthStatus.submitting;
        return _AuthLayout(
          eyebrow: 'START PREPARING',
          title: 'Create your\nstudent account.',
          description:
              'Verify your email to save progress and continue learning. Payment is requested only when enabled by the administrator.',
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Full name',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                  validator: _required('Enter your full name'),
                ),
                const SizedBox(height: 12),
                _PhoneField(controller: _phone),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Email address',
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Enter your email address';
                    }
                    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                        .hasMatch(value.trim())) {
                      return 'Enter a valid email address';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _address,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Residential address',
                    prefixIcon: Icon(Icons.location_on_outlined),
                  ),
                  validator: _required('Enter your residential address'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _school,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'School name',
                    prefixIcon: Icon(Icons.school_outlined),
                  ),
                  validator: _required('Enter your school name'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    suffixIcon: IconButton(
                      onPressed: () => setState(
                        () => _obscurePassword = !_obscurePassword,
                      ),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (value) {
                    if (value == null || value.length < 8) {
                      return 'Use at least 8 characters';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _confirmPassword,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(
                    labelText: 'Confirm password',
                    prefixIcon: Icon(Icons.lock_reset_outlined),
                  ),
                  validator: (value) =>
                      value != _password.text ? 'Passwords do not match' : null,
                ),
                if (state.errorMessage != null) ...[
                  const SizedBox(height: 12),
                  _ErrorMessage(message: state.errorMessage!),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: submitting ? null : _submit,
                  child: submitting
                      ? const _ButtonProgress()
                      : const Text('Create account'),
                ),
                TextButton(
                  onPressed:
                      submitting ? null : context.read<AuthCubit>().showLogin,
                  child: const Text('Already have an account? Sign in'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EmailVerificationForm extends StatefulWidget {
  const _EmailVerificationForm();

  @override
  State<_EmailVerificationForm> createState() => _EmailVerificationFormState();
}

class _EmailVerificationFormState extends State<_EmailVerificationForm> {
  final _formKey = GlobalKey<FormState>();
  final _otp = TextEditingController();

  @override
  void dispose() {
    _otp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        final submitting = state.status == AuthStatus.submitting;
        return _AuthLayout(
          eyebrow: 'ONE LAST STEP',
          title: 'Verify your\nemail address.',
          description:
              'Check ${state.pendingEmail ?? 'your email'} for a verification code. Check spam too; if it has not arrived, request another code below.',
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _otp,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: const InputDecoration(
                    labelText: '6-digit verification code',
                    prefixIcon: Icon(Icons.mark_email_read_outlined),
                  ),
                  validator: (value) => value == null || value.length != 6
                      ? 'Enter the 6-digit code'
                      : null,
                ),
                if (state.errorMessage != null) ...[
                  const SizedBox(height: 12),
                  _ErrorMessage(message: state.errorMessage!),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: submitting
                      ? null
                      : () {
                          if (_formKey.currentState!.validate()) {
                            context.read<AuthCubit>().verifyEmail(_otp.text);
                          }
                        },
                  child: submitting
                      ? const _ButtonProgress()
                      : const Text('Verify email'),
                ),
                TextButton(
                  onPressed: submitting
                      ? null
                      : () async {
                          await context.read<AuthCubit>().resendEmailOtp();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'If your account can receive a code, one has been sent.',
                              ),
                            ),
                          );
                        },
                  child: const Text('Resend verification code'),
                ),
                TextButton(
                  onPressed:
                      submitting ? null : context.read<AuthCubit>().showLogin,
                  child: const Text('Back to sign in'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AuthLayout extends StatelessWidget {
  const _AuthLayout({
    required this.eyebrow,
    required this.title,
    required this.description,
    required this.child,
  });

  final String eyebrow;
  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 36),
      children: [
        Container(
          height: 54,
          width: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppTheme.green,
            borderRadius: BorderRadius.circular(17),
          ),
          child:
              const Icon(Icons.school_rounded, color: Colors.white, size: 29),
        ),
        const SizedBox(height: 30),
        Text(
          eyebrow,
          style: const TextStyle(
            color: AppTheme.green,
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          title,
          style: const TextStyle(
            color: AppTheme.ink,
            fontSize: 31,
            height: 1.12,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          description,
          style: const TextStyle(
            color: AppTheme.muted,
            fontSize: 14,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 28),
        child,
      ],
    );
  }
}

class _PhoneField extends StatelessWidget {
  const _PhoneField({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.phone,
      textInputAction: TextInputAction.next,
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[0-9+()\-\s]')),
      ],
      decoration: const InputDecoration(
        labelText: 'Phone number',
        hintText: '09 12 345 678',
        prefixIcon: Icon(Icons.phone_outlined),
      ),
      validator: (value) {
        if (value == null || value.trim().isEmpty) {
          return 'Enter your phone number';
        }
        if (normalizeEthiopianPhone(value) == null) {
          return 'Enter a valid Ethiopian mobile number';
        }
        return null;
      },
    );
  }
}

class _ErrorMessage extends StatelessWidget {
  const _ErrorMessage({
    required this.message,
    this.color = const Color(0xFFFFEFED),
    this.textColor = const Color(0xFF9B2C23),
  });

  final String message;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: TextStyle(color: textColor, fontSize: 13),
      ),
    );
  }
}

class _ButtonProgress extends StatelessWidget {
  const _ButtonProgress();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 20,
      width: 20,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: Colors.white,
      ),
    );
  }
}

String? Function(String?) _required(String message) {
  return (value) => value == null || value.trim().isEmpty ? message : null;
}

Future<void> showPasswordRecovery(
  BuildContext context, {
  String initialPhone = '',
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) =>
        _PasswordRecoverySheet(initialPhone: initialPhone),
  );
}

class _PasswordRecoverySheet extends StatefulWidget {
  const _PasswordRecoverySheet({this.initialPhone = ''});

  final String initialPhone;

  @override
  State<_PasswordRecoverySheet> createState() => _PasswordRecoverySheetState();
}

class _PasswordRecoverySheetState extends State<_PasswordRecoverySheet> {
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _requested = false;
  bool _verified = false;
  bool _passwordResetDone = false;
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    _phone.text = widget.initialPhone;
  }

  @override
  void dispose() {
    _phone.dispose();
    _otp.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<String?> Function() action, {
    String successMessage = 'Request submitted. Check your email for updates.',
  }) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final error = await action();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = error ?? successMessage;
      _messageIsError = error != null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<AuthCubit>();
    final phone = normalizeEthiopianPhone(_phone.text);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Reset your password',
                style: TextStyle(
                  color: AppTheme.ink,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'We will send a one-time code to the email associated with your phone number.',
                style: TextStyle(color: AppTheme.muted, height: 1.45),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _phone,
                enabled: !_requested,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  hintText: '09 12 345 678',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_requested) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _otp,
                  enabled: !_verified,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Password reset code',
                    prefixIcon: Icon(Icons.mark_email_read_outlined),
                  ),
                ),
              ],
              if (_verified) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'New password',
                    prefixIcon: Icon(Icons.lock_outline_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _confirmPassword,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirm new password',
                    prefixIcon: Icon(Icons.lock_reset_outlined),
                  ),
                ),
              ],
              if (_message != null) ...[
                const SizedBox(height: 12),
                _ErrorMessage(
                  message: _message!,
                  color: _messageIsError
                      ? const Color(0xFFFFEFED)
                      : const Color(0xFFEAF4EF),
                  textColor: _messageIsError
                      ? const Color(0xFF9B2C23)
                      : AppTheme.deepGreen,
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy
                    ? null
                    : _passwordResetDone
                        ? () => Navigator.of(context).pop()
                        : () async {
                            if (phone == null) {
                              setState(() {
                                _message =
                                    'Enter a valid Ethiopian phone number.';
                                _messageIsError = true;
                              });
                              return;
                            }
                            if (!_requested) {
                              await _run(
                                () async {
                                  final error =
                                      await cubit.requestPasswordReset(phone);
                                  if (error == null && mounted) {
                                    setState(() => _requested = true);
                                  }
                                  return error;
                                },
                              );
                            } else if (!_verified) {
                              await _run(
                                () async {
                                  final error =
                                      await cubit.verifyPasswordResetOtp(
                                    phone: phone,
                                    otp: _otp.text.trim(),
                                  );
                                  if (error == null && mounted) {
                                    setState(() => _verified = true);
                                  }
                                  return error;
                                },
                              );
                            } else {
                              if (_password.text.length < 8) {
                                setState(() {
                                  _message =
                                      'Use a password with at least 8 characters.';
                                  _messageIsError = true;
                                });
                                return;
                              }
                              if (_password.text != _confirmPassword.text) {
                                setState(() {
                                  _message = 'Passwords do not match.';
                                  _messageIsError = true;
                                });
                                return;
                              }
                              await _run(
                                () async {
                                  final error = await cubit.resetPassword(
                                    phone: phone,
                                    otp: _otp.text.trim(),
                                    password: _password.text,
                                  );
                                  if (error == null && mounted) {
                                    setState(() => _passwordResetDone = true);
                                  }
                                  return error;
                                },
                                successMessage:
                                    'Password updated. You can now sign in.',
                              );
                            }
                          },
                child: _busy
                    ? const _ButtonProgress()
                    : Text(
                        _passwordResetDone
                            ? 'Done'
                            : !_requested
                                ? 'Send reset code'
                                : !_verified
                                    ? 'Verify code'
                                    : 'Update password',
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
