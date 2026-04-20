import 'package:flutter/material.dart';
import 'package:mobile/core/services/supabase_service.dart';
import 'package:mobile/core/theme/app_theme.dart';
import 'package:mobile/core/utils/phone_launcher.dart';
import 'package:mobile/features/admin/data/worker_admin_repository.dart';
import 'package:mobile/features/admin/domain/managed_worker.dart';

enum _WorkerFilter { all, active, suspended }

/// Alta, edicion, suspension y baja de trabajadores (solo admin; requiere Edge Function).
class AdminTeamManagementTab extends StatefulWidget {
  const AdminTeamManagementTab({
    super.key,
    required this.username,
    this.isActive = true,
  });

  final String username;
  final bool isActive;

  @override
  State<AdminTeamManagementTab> createState() => _AdminTeamManagementTabState();
}

class _AdminTeamManagementTabState extends State<AdminTeamManagementTab> {
  final _repo = WorkerAdminRepository();
  final _searchController = TextEditingController();

  List<ManagedWorker> _workers = const [];
  bool _loading = false;
  String? _loadError;
  _WorkerFilter _filter = _WorkerFilter.all;

  @override
  void initState() {
    super.initState();
    if (widget.isActive) {
      _load();
    }
  }

  @override
  void didUpdateWidget(AdminTeamManagementTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _load();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!SupabaseService.canUseAuth) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final list = await _repo.listWorkers();
      if (!mounted) return;
      setState(() {
        _workers = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _loading = false;
      });
    }
  }

  bool _matchesFilter(ManagedWorker w) {
    switch (_filter) {
      case _WorkerFilter.all:
        return true;
      case _WorkerFilter.active:
        return !w.suspended;
      case _WorkerFilter.suspended:
        return w.suspended;
    }
  }

  bool _matchesSearch(ManagedWorker w) {
    final q = _searchController.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    return w.displayName.toLowerCase().contains(q) ||
        w.email.toLowerCase().contains(q) ||
        w.employeeCode.toLowerCase().contains(q) ||
        w.phone.contains(q);
  }

  List<ManagedWorker> get _visible {
    return _workers
        .where(_matchesFilter)
        .where(_matchesSearch)
        .toList();
  }

  Future<void> _openCreate() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _WorkerFormDialog(
        title: 'Nuevo trabajador',
        submitLabel: 'Crear cuenta',
        requirePassword: true,
      ),
    );
    if (ok == true && mounted) await _load();
  }

  Future<void> _openEdit(ManagedWorker w) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _WorkerFormDialog(
        title: 'Editar trabajador',
        submitLabel: 'Guardar cambios',
        requirePassword: false,
        initial: w,
      ),
    );
    if (ok == true && mounted) await _load();
  }

  Future<void> _confirmDelete(ManagedWorker w) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar trabajador'),
        content: Text(
          'Se eliminara la cuenta de ${w.displayName} (${w.email}). '
          'Esta accion no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFC62828),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;

    try {
      await _repo.deleteWorker(w.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Trabajador eliminado')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  Future<void> _toggleSuspend(ManagedWorker w) async {
    try {
      await _repo.setSuspended(userId: w.id, suspended: !w.suspended);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            w.suspended ? 'Cuenta reactivada' : 'Cuenta suspendida',
          ),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!SupabaseService.canUseAuth) {
      return _placeholder(
        'Sin conexion',
        'Configura Supabase para gestionar personal.',
      );
    }

    return Scaffold(
      backgroundColor: AppColors.surface,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : _openCreate,
        icon: const Icon(Icons.person_add_rounded),
        label: const Text('Nuevo'),
      ),
      body: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            automaticallyImplyLeading: false,
            pinned: true,
            backgroundColor: AppColors.navy,
            foregroundColor: AppColors.onDark,
            expandedHeight: 112,
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: const EdgeInsets.only(left: 16, bottom: 14),
              title: Text(
                'Gestion de personal',
                style: TextStyle(
                  color: AppColors.onDark,
                  fontWeight: FontWeight.w800,
                  shadows: [
                    Shadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
              background: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.navy,
                      AppColors.navyLight,
                      Color(0xFF1A3A5C),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.username,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: AppColors.navy,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Crear cuentas, editar datos, suspender acceso o eliminar. '
                    'Requiere la funcion Edge `admin-manage-workers` desplegada.',
                    style: TextStyle(
                      color: Colors.grey.shade700,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverToBoxAdapter(
              child: TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Buscar por nombre, correo, codigo o telefono',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            sliver: SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    FilterChip(
                      label: const Text('Todos'),
                      selected: _filter == _WorkerFilter.all,
                      onSelected: (_) =>
                          setState(() => _filter = _WorkerFilter.all),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Activos'),
                      selected: _filter == _WorkerFilter.active,
                      onSelected: (_) =>
                          setState(() => _filter = _WorkerFilter.active),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Suspendidos'),
                      selected: _filter == _WorkerFilter.suspended,
                      onSelected: (_) =>
                          setState(() => _filter = _WorkerFilter.suspended),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Actualizar',
                      onPressed: _loading ? null : _load,
                      icon: _loading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_loadError != null)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverToBoxAdapter(
                child: Card(
                  color: const Color(0xFFFFEBEE),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      _loadError!,
                      style: const TextStyle(
                        color: Color(0xFFB71C1C),
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_loading && _workers.isEmpty)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.groups_outlined,
                          size: 56, color: Colors.grey.shade400),
                      const SizedBox(height: 12),
                      Text(
                        'No hay trabajadores que coincidan.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
              sliver: SliverList.separated(
                itemCount: _visible.length,
                separatorBuilder: (context, _) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  final w = _visible[i];
                  return _WorkerCard(
                    worker: w,
                    onEdit: () => _openEdit(w),
                    onSuspendToggle: () => _toggleSuspend(w),
                    onDelete: () => _confirmDelete(w),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _placeholder(String title, String sub) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off, size: 48, color: Colors.grey.shade600),
                const SizedBox(height: 16),
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  sub,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkerCard extends StatelessWidget {
  const _WorkerCard({
    required this.worker,
    required this.onEdit,
    required this.onSuspendToggle,
    required this.onDelete,
  });

  final ManagedWorker worker;
  final VoidCallback onEdit;
  final VoidCallback onSuspendToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isInactive = worker.accountStatus.toLowerCase() == 'inactive' || worker.suspended;
    final initials = worker.displayName.isNotEmpty
        ? worker.displayName[0].toUpperCase()
        : '?';

    return Card(
      elevation: 1,
      child: InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: worker.suspended
                    ? Colors.grey.shade300
                    : AppColors.accent.withValues(alpha: 0.25),
                child: Text(
                  initials,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: worker.suspended
                        ? Colors.grey.shade700
                        : AppColors.navy,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      worker.displayName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      worker.email,
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          Icons.phone_rounded,
                          size: 14,
                          color: Colors.grey.shade600,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            worker.phone.trim().isNotEmpty
                                ? worker.phone.trim()
                                : 'Telefono no registrado',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: worker.phone.trim().isNotEmpty
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: worker.phone.trim().isNotEmpty
                                  ? AppColors.navy
                                  : Colors.grey.shade500,
                            ),
                          ),
                        ),
                        if (worker.phone.trim().isNotEmpty)
                          IconButton(
                            tooltip: 'Llamar',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            onPressed: () async {
                              final ok = await launchPhoneDialer(worker.phone);
                              if (!context.mounted) return;
                              if (!ok) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'No se pudo abrir el marcador',
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: Icon(
                              Icons.call_rounded,
                              size: 18,
                              color: AppColors.accentDeep,
                            ),
                          ),
                      ],
                    ),
                    if (worker.employeeCode.isNotEmpty)
                      Text(
                        'Codigo: ${worker.employeeCode}',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 11,
                        ),
                      ),
                    if (worker.jobTitle.isNotEmpty)
                      Text(
                        worker.jobTitle,
                        style: TextStyle(
                          color: AppColors.accentDeep,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Chip(
                    label: Text(
                      isInactive ? 'Inactivo' : 'Activo',
                      style: const TextStyle(fontSize: 11),
                    ),
                    backgroundColor: isInactive
                        ? const Color(0xFFFFEBEE)
                        : const Color(0xFFE8F5E9),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert_rounded),
                    onSelected: (v) {
                      switch (v) {
                        case 'edit':
                          onEdit();
                          break;
                        case 'suspend':
                          onSuspendToggle();
                          break;
                        case 'delete':
                          onDelete();
                          break;
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                        value: 'edit',
                        child: ListTile(
                          leading: Icon(Icons.edit_outlined),
                          title: Text('Editar'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      PopupMenuItem(
                        value: 'suspend',
                        child: ListTile(
                          leading: Icon(
                            isInactive
                                ? Icons.check_circle_outline
                                : Icons.pause_circle_outline,
                          ),
                          title: Text(
                            isInactive ? 'Reactivar cuenta' : 'Suspender',
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          leading: Icon(Icons.delete_outline, color: Colors.red),
                          title: Text(
                            'Eliminar',
                            style: TextStyle(color: Colors.red),
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkerFormDialog extends StatefulWidget {
  const _WorkerFormDialog({
    required this.title,
    required this.submitLabel,
    required this.requirePassword,
    this.initial,
  });

  final String title;
  final String submitLabel;
  final bool requirePassword;
  final ManagedWorker? initial;

  @override
  State<_WorkerFormDialog> createState() => _WorkerFormDialogState();
}

class _WorkerFormDialogState extends State<_WorkerFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _fullName = TextEditingController();
  final _phone = TextEditingController();
  final _jobTitle = TextEditingController();
  final _employeeCode = TextEditingController();
  final _notes = TextEditingController();

  bool _obscure = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final w = widget.initial;
    if (w != null) {
      _email.text = w.email;
      _fullName.text = w.fullName;
      _phone.text = w.phone;
      _jobTitle.text = w.jobTitle;
      _employeeCode.text = w.employeeCode;
      _notes.text = w.notes;
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _fullName.dispose();
    _phone.dispose();
    _jobTitle.dispose();
    _employeeCode.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final repo = WorkerAdminRepository();
    try {
      if (widget.initial == null) {
        await repo.createWorker(
          email: _email.text,
          password: _password.text,
          fullName: _fullName.text,
          phone: _phone.text,
          jobTitle: _jobTitle.text,
          notes: _notes.text,
          employeeCode: _employeeCode.text,
        );
      } else {
        await repo.updateWorker(
          userId: widget.initial!.id,
          email: _email.text.trim(),
          password: _password.text.isNotEmpty ? _password.text : null,
          fullName: _fullName.text,
          phone: _phone.text,
          jobTitle: _jobTitle.text,
          notes: _notes.text,
          employeeCode: _employeeCode.text,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.initial != null;

    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Correo',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
                validator: (v) {
                  final s = v?.trim() ?? '';
                  if (s.isEmpty || !s.contains('@')) {
                    return 'Correo valido requerido';
                  }
                  return null;
                },
              ),
              if (widget.requirePassword) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: 'Contraseña inicial',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure ? Icons.visibility : Icons.visibility_off,
                      ),
                    ),
                  ),
                  validator: (v) {
                    final s = v ?? '';
                    if (s.length < 8) return 'Minimo 8 caracteres';
                    return null;
                  },
                ),
              ] else ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: 'Nueva contraseña (opcional)',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure ? Icons.visibility : Icons.visibility_off,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                controller: _fullName,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nombre completo',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
                validator: (v) {
                  if ((v ?? '').trim().isEmpty) return 'Obligatorio';
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Telefono',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _jobTitle,
                decoration: const InputDecoration(
                  labelText: 'Puesto / area',
                  prefixIcon: Icon(Icons.work_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _employeeCode,
                decoration: const InputDecoration(
                  labelText: 'Codigo interno (opcional)',
                  prefixIcon: Icon(Icons.tag),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notes,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Notas internas',
                  alignLabelWithHint: true,
                  prefixIcon: Icon(Icons.notes_outlined),
                ),
              ),
              if (edit) ...[
                const SizedBox(height: 12),
                Text(
                  'Si no cambias la contraseña, deja el campo vacio.',
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.submitLabel),
        ),
      ],
    );
  }
}
