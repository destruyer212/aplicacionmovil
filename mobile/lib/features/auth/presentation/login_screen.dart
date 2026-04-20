import 'package:flutter/material.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/features/admin/presentation/admin_home_screen.dart';
import 'package:mobile/features/auth/presentation/auth_error_messages.dart';
import 'package:mobile/features/auth/data/auth_repository.dart';
import 'package:mobile/features/auth/domain/user_role.dart';
import 'package:mobile/features/worker/presentation/worker_home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const _prefRemember = 'remember_credentials';
  static const _prefEmail = 'saved_email';
  static const _prefPassword = 'saved_password';
  static const _prefRole = 'saved_role';

  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _authRepository = AuthRepository();
  UserRole _selectedRole = UserRole.worker;
  bool _isLoading = false;
  bool _rememberCredentials = true;
  bool _hidePassword = true;

  @override
  void initState() {
    super.initState();
    _loadSavedCredentials();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _goToHome({
    required UserRole role,
    required String userId,
    required String username,
  }) {
    if (role == UserRole.admin) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => AdminHomeScreen(username: username),
        ),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            WorkerHomeScreen(userId: userId, username: username),
      ),
    );
  }

  Future<void> _loadSavedCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    final remember = prefs.getBool(_prefRemember) ?? true;

    if (!mounted) return;
    setState(() {
      _rememberCredentials = remember;
    });

    if (!remember) return;

    final email = prefs.getString(_prefEmail) ?? '';
    final password = prefs.getString(_prefPassword) ?? '';
    final roleRaw = prefs.getString(_prefRole);
    final role = UserRoleX.fromString(roleRaw) ?? UserRole.worker;

    if (!mounted) return;
    setState(() {
      _emailController.text = email;
      _passwordController.text = password;
      _selectedRole = role;
    });
  }

  Future<void> _saveCredentials({
    required String email,
    required String password,
    required UserRole role,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefRemember, _rememberCredentials);
    if (_rememberCredentials) {
      await prefs.setString(_prefEmail, email);
      await prefs.setString(_prefPassword, password);
      await prefs.setString(_prefRole, role.name);
    } else {
      await prefs.remove(_prefEmail);
      await prefs.remove(_prefPassword);
      await prefs.remove(_prefRole);
    }
  }

  Future<void> _submit() async {
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) return;

    final email = _emailController.text.trim();
    final password = _passwordController.text;

    setState(() {
      _isLoading = true;
    });

    try {
      if (SupabaseService.canUseAuth) {
        final result = await _authRepository.signIn(
          email: email,
          password: password,
          selectedRole: _selectedRole,
        );
        await _saveCredentials(
          email: email,
          password: password,
          role: _selectedRole,
        );
        if (!mounted) return;
        _goToHome(
          role: result.role,
          userId: result.userId,
          username: result.username,
        );
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Supabase no configurado todavia. Entrando en modo base.',
            ),
          ),
        );
        _goToHome(
          role: _selectedRole,
          userId: 'local-$email',
          username: email,
        );
        await _saveCredentials(
          email: email,
          password: password,
          role: _selectedRole,
        );
      }
    } catch (error) {
      if (!mounted) return;
      final message = friendlyAuthErrorMessage(error);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.navy,
              AppColors.navyLight,
              Color(0xFF1A3A5C),
            ],
            stops: [0.0, 0.45, 1.0],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.accent.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.5),
                          width: 2,
                        ),
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          'assets/branding/app_icon.png',
                          width: 76,
                          height: 76,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Fleet Control',
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            color: AppColors.onDark,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Seguimiento de personal en tiempo real',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.onDark.withValues(alpha: 0.75),
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 32),
                    Material(
                      color: Colors.white,
                      elevation: 12,
                      shadowColor: Colors.black38,
                      borderRadius: BorderRadius.circular(24),
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Acceso',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.navy,
                                  ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Elige tu perfil y entra con tu correo corporativo.',
                              style: TextStyle(
                                color: Colors.grey.shade700,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 20),
                            SegmentedButton<UserRole>(
                              segments: [
                                ButtonSegment<UserRole>(
                                  value: UserRole.admin,
                                  label: Text(UserRole.admin.label),
                                  icon: const Icon(Icons.admin_panel_settings),
                                ),
                                ButtonSegment<UserRole>(
                                  value: UserRole.worker,
                                  label: Text(UserRole.worker.label),
                                  icon: const Icon(Icons.badge_outlined),
                                ),
                              ],
                              selected: {_selectedRole},
                              onSelectionChanged: (newSelection) {
                                setState(() {
                                  _selectedRole = newSelection.first;
                                });
                              },
                            ),
                            const SizedBox(height: 18),
                            AutofillGroup(
                              child: Column(
                                children: [
                                  TextFormField(
                                    controller: _emailController,
                                    keyboardType: TextInputType.emailAddress,
                                    autofillHints: const [AutofillHints.username, AutofillHints.email],
                                    decoration: const InputDecoration(
                                      labelText: 'Correo',
                                      prefixIcon: Icon(Icons.mail_outline_rounded),
                                    ),
                                    validator: (value) {
                                      final text = value?.trim() ?? '';
                                      if (text.isEmpty) {
                                        return 'Ingresa tu correo.';
                                      }
                                      if (!text.contains('@')) {
                                        return 'Ingresa un correo valido.';
                                      }
                                      return null;
                                    },
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: _passwordController,
                                    obscureText: _hidePassword,
                                    autofillHints: const [AutofillHints.password],
                                    decoration: InputDecoration(
                                      labelText: 'Contrasena',
                                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                                      suffixIcon: IconButton(
                                        onPressed: () {
                                          setState(() {
                                            _hidePassword = !_hidePassword;
                                          });
                                        },
                                        icon: Icon(
                                          _hidePassword
                                              ? Icons.visibility_rounded
                                              : Icons.visibility_off_rounded,
                                        ),
                                      ),
                                    ),
                                    validator: (value) {
                                      if ((value ?? '').isEmpty) {
                                        return 'Ingresa tu contrasena.';
                                      }
                                      return null;
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            CheckboxListTile(
                              value: _rememberCredentials,
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: const Text(
                                'Recordar usuario y contrasena',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: const Text(
                                'Se autocompleta cuando vuelvas a abrir la app',
                                style: TextStyle(fontSize: 12),
                              ),
                              onChanged: (value) {
                                setState(() {
                                  _rememberCredentials = value ?? true;
                                });
                              },
                            ),
                            const SizedBox(height: 22),
                            FilledButton.icon(
                              onPressed: _isLoading ? null : _submit,
                              icon: _isLoading
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.navy,
                                      ),
                                    )
                                  : const Icon(Icons.login_rounded),
                              label: Text(
                                _isLoading ? 'Validando...' : 'Entrar al panel',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Uso interno · datos protegidos',
                      style: TextStyle(
                        color: AppColors.onDark.withValues(alpha: 0.45),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
