/// Trabajador gestionado por RR.HH. (origen: Edge Function `admin-manage-workers`).
class ManagedWorker {
  const ManagedWorker({
    required this.id,
    required this.email,
    required this.fullName,
    required this.phone,
    required this.jobTitle,
    required this.notes,
    required this.employeeCode,
    required this.suspended,
    required this.accountStatus,
    this.bannedUntil,
    this.createdAt,
  });

  final String id;
  final String email;
  final String fullName;
  final String phone;
  final String jobTitle;
  final String notes;
  final String employeeCode;
  final bool suspended;
  final String accountStatus;
  final String? bannedUntil;
  final String? createdAt;

  factory ManagedWorker.fromJson(Map<String, dynamic> j) {
    return ManagedWorker(
      id: j['id']?.toString() ?? '',
      email: j['email']?.toString() ?? '',
      fullName: j['full_name']?.toString() ?? '',
      phone: j['phone']?.toString() ?? '',
      jobTitle: j['job_title']?.toString() ?? '',
      notes: j['notes']?.toString() ?? '',
      employeeCode: j['employee_code']?.toString() ?? '',
      suspended: j['suspended'] == true,
      accountStatus: j['account_status']?.toString() ?? '',
      bannedUntil: j['banned_until']?.toString(),
      createdAt: j['created_at']?.toString(),
    );
  }

  String get displayName {
    final n = fullName.trim();
    if (n.isNotEmpty) return n;
    return email.isNotEmpty ? email : 'Trabajador';
  }
}
