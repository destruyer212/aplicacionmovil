import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/features/auth/domain/user_role.dart';

class AuthResult {
  AuthResult({
    required this.userId,
    required this.username,
    required this.role,
  });

  final String userId;
  final String username;
  final UserRole role;
}

class AuthRepository {
  Future<AuthResult> signIn({
    required String email,
    required String password,
    required UserRole selectedRole,
  }) async {
    final response = await SupabaseService.client.auth.signInWithPassword(
      email: email,
      password: password,
    );

    final user = response.user;
    if (user == null) {
      throw Exception('No se pudo iniciar sesion en Supabase.');
    }

    final roleFromMetadata = UserRoleX.fromString(
      user.userMetadata?['role']?.toString(),
    );

    if (roleFromMetadata == null) {
      await SupabaseService.client.auth.signOut();
      throw Exception(
        'Tu cuenta no tiene rol asignado. Pide al administrador que configure role en Supabase.',
      );
    }

    if (roleFromMetadata != selectedRole) {
      await SupabaseService.client.auth.signOut();
      throw RoleMismatchException(
        expectedSelection: selectedRole,
        actualRole: roleFromMetadata,
      );
    }

    return AuthResult(
      userId: user.id,
      username: user.email ?? email,
      role: roleFromMetadata,
    );
  }
}

class RoleMismatchException implements Exception {
  RoleMismatchException({
    required this.expectedSelection,
    required this.actualRole,
  });

  final UserRole expectedSelection;
  final UserRole actualRole;

  @override
  String toString() {
    if (expectedSelection == UserRole.admin && actualRole == UserRole.worker) {
      return 'Este usuario es trabajador. Selecciona Trabajador o usa una cuenta de administrador.';
    }
    if (expectedSelection == UserRole.worker && actualRole == UserRole.admin) {
      return 'Este usuario es administrador. Selecciona Administrador o usa una cuenta de trabajador.';
    }
    return 'El rol seleccionado no coincide con tu cuenta.';
  }
}
