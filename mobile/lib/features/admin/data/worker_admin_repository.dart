import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/features/admin/domain/managed_worker.dart';

/// Operaciones de alta/baja y edicion de trabajadores (solo admin, via Edge Function).
class WorkerAdminRepository {
  static const _fn = 'admin-manage-workers';

  Future<List<ManagedWorker>> listWorkers() async {
    final res = await SupabaseService.client.functions.invoke(
      _fn,
      body: const {'action': 'list'},
    );

    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw Exception('Respuesta invalida del servidor.');
    }
    if (res.status != 200) {
      throw Exception(data['error']?.toString() ?? 'Error ${res.status}');
    }
    final err = data['error']?.toString();
    if (err != null && err.isNotEmpty) {
      throw Exception(err);
    }

    final raw = data['workers'];
    if (raw is! List<dynamic>) {
      return const [];
    }
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ManagedWorker.fromJson)
        .toList();
  }

  Future<void> createWorker({
    required String email,
    required String password,
    required String fullName,
    String phone = '',
    String jobTitle = '',
    String notes = '',
    String employeeCode = '',
  }) async {
    await _invoke({
      'action': 'create',
      'email': email.trim(),
      'password': password,
      'full_name': fullName.trim(),
      'phone': phone.trim(),
      'job_title': jobTitle.trim(),
      'notes': notes.trim(),
      'employee_code': employeeCode.trim(),
    });
  }

  Future<void> updateWorker({
    required String userId,
    required String email,
    String? password,
    required String fullName,
    String phone = '',
    String jobTitle = '',
    String notes = '',
    String employeeCode = '',
  }) async {
    final body = <String, dynamic>{
      'action': 'update',
      'user_id': userId,
      'email': email.trim(),
      'full_name': fullName.trim(),
      'phone': phone.trim(),
      'job_title': jobTitle.trim(),
      'notes': notes.trim(),
      'employee_code': employeeCode.trim(),
    };
    if (password != null && password.isNotEmpty) body['password'] = password;
    await _invoke(body);
  }

  Future<void> setSuspended({
    required String userId,
    required bool suspended,
  }) async {
    await _invoke({
      'action': 'set_status',
      'user_id': userId,
      'suspended': suspended,
    });
  }

  Future<void> deleteWorker(String userId) async {
    await _invoke({
      'action': 'delete',
      'user_id': userId,
    });
  }

  Future<void> _invoke(Map<String, dynamic> body) async {
    final res = await SupabaseService.client.functions.invoke(_fn, body: body);
    final data = res.data;
    if (data is Map<String, dynamic>) {
      final err = data['error']?.toString();
      if (err != null && err.isNotEmpty) {
        throw Exception(err);
      }
    }
    if (res.status != 200) {
      final msg = data is Map ? data['error']?.toString() : null;
      throw Exception(msg ?? 'Error ${res.status}');
    }
  }
}
