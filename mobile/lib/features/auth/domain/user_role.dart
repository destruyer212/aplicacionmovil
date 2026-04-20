enum UserRole { admin, worker }

extension UserRoleX on UserRole {
  String get label {
    switch (this) {
      case UserRole.admin:
        return 'Administrador';
      case UserRole.worker:
        return 'Trabajador';
    }
  }

  static UserRole? fromString(String? value) {
    switch (value?.toLowerCase()) {
      case 'admin':
      case 'administrador':
        return UserRole.admin;
      case 'worker':
      case 'trabajador':
        return UserRole.worker;
      default:
        return null;
    }
  }
}
