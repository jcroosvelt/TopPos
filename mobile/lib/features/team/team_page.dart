import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/shell/app_shell.dart';
import '../../app/theme/app_theme.dart';
import '../../app/theme/brand_colors.dart';
import '../catalog/presentation/catalog_providers.dart';
import '../catalog/presentation/products_page.dart';
import '../sectors/presentation/sector_providers.dart';
import 'team_repository.dart';

/// Droits qui ouvrent l'écran « Équipe » (un seul suffit).
const teamPermissions = [
  'users.manage',
  'roles.manage',
  'branches.manage',
  'devices.manage',
];

/// Employés, rôles, succursales et appareils. Chaque onglet suit son propre droit.
class TeamPage extends ConsumerWidget {
  const TeamPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = profileOf(ref);
    bool can(String p) => me?.can(p) ?? false;
    final tabs = <(String, Widget)>[
      if (can('users.manage')) ('Employés', const _Users()),
      if (can('users.manage')) ('Rôles', const _Roles()),
      if (can('branches.manage')) ('Succursales', const _Branches()),
      if (can('devices.manage')) ('Appareils', const _Devices()),
    ];
    return AppShell(
      title: 'Équipe',
      child: tabs.isEmpty
          ? const Center(child: Text("Vous n'avez pas accès à cet écran."))
          : DefaultTabController(
              length: tabs.length,
              child: Column(
                children: [
                  Material(
                    color: Colors.white,
                    child: TabBar(
                      isScrollable: true,
                      labelColor: BrandColors.blue,
                      indicatorColor: BrandColors.blue,
                      tabs: [for (final t in tabs) Tab(text: t.$1)],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(children: [for (final t in tabs) t.$2]),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Liste commune : chargement, erreur avec « Réessayer », vide, bouton d'ajout.
class _ListFrame extends ConsumerWidget {
  const _ListFrame({
    required this.provider,
    required this.empty,
    required this.tile,
    this.addLabel,
    this.onAdd,
    this.header,
  });

  final FutureProvider<List<Json>> provider;
  final String empty;
  final Widget Function(Json item) tile;
  final String? addLabel;
  final VoidCallback? onAdd;
  final String? header;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    backgroundColor: Colors.transparent,
    floatingActionButton: onAdd == null
        ? null
        : FloatingActionButton.extended(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text(addLabel!),
          ),
    body: ref
        .watch(provider)
        .when(
          skipLoadingOnRefresh: true,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(errorText(e)),
                const SizedBox(height: AppSpacing.sm),
                FilledButton(
                  onPressed: () => ref.invalidate(provider),
                  child: const Text('Réessayer'),
                ),
              ],
            ),
          ),
          data: (list) => list.isEmpty
              ? Center(child: Text(empty))
              : RefreshIndicator(
                  onRefresh: () async => ref.invalidate(provider),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          AppSpacing.md,
                          AppSpacing.md,
                          96,
                        ),
                        children: [
                          if (header != null)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: AppSpacing.sm,
                              ),
                              child: Text(header!),
                            ),
                          for (final item in list)
                            Card(color: Colors.white, child: tile(item)),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
  );
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<void> _showPassword(BuildContext context, String who, String password) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('Mot de passe provisoire'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('À remettre à $who. Il ne sera plus jamais affiché.'),
            const SizedBox(height: AppSpacing.md),
            SelectableText(
              password,
              key: const Key('temporary-password'),
              style: Theme.of(c).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.md),
            const Text('Un nouveau mot de passe sera demandé à la connexion.'),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: password)),
            icon: const Icon(Icons.copy),
            label: const Text('Copier'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: const Text("C'est noté"),
          ),
        ],
      ),
    );

/// Rôles qu'on a le droit d'attribuer : aucun droit de plus que les siens.
List<Json> _assignable(WidgetRef ref, List<Json> roles) {
  final mine = profileOf(ref)?.permissions ?? const <String>{};
  return [
    for (final r in roles)
      if (mine.containsAll((r['permissions'] as List).cast<String>())) r,
  ];
}

class _Users extends ConsumerWidget {
  const _Users();

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
    String done,
  ) async {
    if (await runAction(context, action, done: done)) {
      ref.invalidate(teamUsersProvider);
    }
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, Json? user) async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => _UserDialog(user: user),
    );
    if (password == null) return;
    ref.invalidate(teamUsersProvider);
    if (password.isNotEmpty && context.mounted) {
      await _showPassword(context, 'cet employé', password);
    }
  }

  Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    Json u,
    String action,
  ) async {
    final repo = ref.read(teamRepositoryProvider);
    final id = u['id'] as String;
    final name = u['fullName'] as String;
    switch (action) {
      case 'edit':
        await _edit(context, ref, u);
      case 'password':
        if (!await _confirm(
          context,
          title: 'Nouveau mot de passe ?',
          text: '$name sera déconnecté partout.',
          action: 'Réinitialiser',
        )) {
          return;
        }
        if (!context.mounted) return;
        String? password;
        if (await runAction(
              context,
              () async => password = await repo.resetPassword(id),
            ) &&
            context.mounted) {
          await _showPassword(context, name, password!);
        }
      case 'sessions':
        await _run(
          context,
          ref,
          () => repo.revokeSessions(id),
          '$name est déconnecté de tous ses appareils.',
        );
      case 'suspend':
        if (!await _confirm(
          context,
          title: 'Suspendre $name ?',
          text:
              "L'accès est coupé immédiatement. Ses ventes et son historique "
              'sont conservés. Les ventes hors ligne restées sur son appareil '
              'pourront être reprises par un responsable.',
          action: 'Suspendre',
        )) {
          return;
        }
        if (!context.mounted) return;
        await _run(
          context,
          ref,
          () => repo.updateUser(id, {'status': 'suspended'}),
          '$name est suspendu.',
        );
      case 'activate':
        await _run(
          context,
          ref,
          () => repo.updateUser(id, {'status': 'active'}),
          '$name peut de nouveau se connecter.',
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = profileOf(ref)?.userId;
    final branches = {
      for (final b in ref.watch(teamBranchesProvider).value ?? const <Json>[])
        b['id']: b['name'],
    };
    return _ListFrame(
      provider: teamUsersProvider,
      empty: 'Aucun employé.',
      addLabel: 'Nouvel employé',
      onAdd: () => _edit(context, ref, null),
      tile: (u) {
        final suspended = u['status'] != 'active';
        final branch = u['branchId'] == null
            ? 'Toutes les succursales'
            : branches[u['branchId']] ?? 'Une succursale';
        return ListTile(
          key: Key('user-${u['id']}'),
          leading: CircleAvatar(
            child: Text((u['fullName'] as String).characters.first),
          ),
          title: Text(
            '${u['fullName']}${u['id'] == me ? ' (vous)' : ''}'
            '${suspended ? ' — suspendu' : ''}',
          ),
          subtitle: Text(
            '${(u['role'] as Json)['name']} · $branch\n${u['email']}',
          ),
          isThreeLine: true,
          // Personne ne modifie son propre accès (refusé aussi par le serveur).
          trailing: u['id'] == me
              ? null
              : PopupMenuButton<String>(
                  tooltip: 'Actions',
                  onSelected: (a) => _act(context, ref, u, a),
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('Rôle et succursale'),
                    ),
                    const PopupMenuItem(
                      value: 'password',
                      child: Text('Nouveau mot de passe'),
                    ),
                    const PopupMenuItem(
                      value: 'sessions',
                      child: Text('Déconnecter partout'),
                    ),
                    suspended
                        ? const PopupMenuItem(
                            value: 'activate',
                            child: Text('Réactiver'),
                          )
                        : const PopupMenuItem(
                            value: 'suspend',
                            child: Text('Suspendre'),
                          ),
                  ],
                ),
        );
      },
    );
  }
}

/// Création (`user` nul) ou changement de rôle / succursale. Renvoie le mot de
/// passe provisoire, ou une chaîne vide après une modification.
class _UserDialog extends ConsumerStatefulWidget {
  const _UserDialog({this.user});

  final Json? user;

  @override
  ConsumerState<_UserDialog> createState() => _UserDialogState();
}

class _UserDialogState extends ConsumerState<_UserDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  late String? _role = (widget.user?['role'] as Json?)?['id'] as String?;
  late String? _branch = widget.user?['branchId'] as String?;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(teamRepositoryProvider);
    try {
      var password = '';
      final user = widget.user;
      if (user == null) {
        password = await repo.createUser(
          fullName: _name.text,
          email: _email.text,
          roleId: _role!,
          branchId: _branch,
        );
      } else {
        await repo.updateUser(user['id'] as String, {
          'roleId': _role,
          'branchId': _branch,
        });
      }
      if (mounted) Navigator.pop(context, password);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = _assignable(
      ref,
      ref.watch(teamRolesProvider).value ?? const [],
    );
    final branches = [
      for (final b in ref.watch(teamBranchesProvider).value ?? const <Json>[])
        if (b['isActive'] == true || b['id'] == _branch) b,
    ];
    final creating = widget.user == null;
    return AlertDialog(
      title: Text(
        creating ? 'Nouvel employé' : widget.user!['fullName'] as String,
      ),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (creating) ...[
                  TextFormField(
                    key: const Key('user-name'),
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Nom complet'),
                    validator: (v) =>
                        (v ?? '').trim().isEmpty ? 'Nom obligatoire.' : null,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextFormField(
                    key: const Key('user-email'),
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'E-mail de connexion',
                    ),
                    validator: (v) =>
                        RegExp(r'^\S+@\S+\.\S+$').hasMatch((v ?? '').trim())
                        ? null
                        : 'E-mail invalide.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                DropdownButtonFormField<String>(
                  // La clé change quand la liste arrive : la valeur initiale est relue.
                  key: Key('user-role-${roles.length}'),
                  initialValue: roles.any((r) => r['id'] == _role)
                      ? _role
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Rôle'),
                  items: [
                    for (final r in roles)
                      DropdownMenuItem(
                        value: r['id'] as String,
                        child: Text(r['name'] as String),
                      ),
                  ],
                  onChanged: (v) => _role = v,
                  validator: (v) => v == null ? 'Choisissez un rôle.' : null,
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String?>(
                  key: Key('user-branch-${branches.length}'),
                  initialValue: branches.any((b) => b['id'] == _branch)
                      ? _branch
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Succursale'),
                  items: [
                    const DropdownMenuItem(
                      child: Text('Toutes les succursales'),
                    ),
                    for (final b in branches)
                      DropdownMenuItem(
                        value: b['id'] as String,
                        child: Text(b['name'] as String),
                      ),
                  ],
                  onChanged: (v) => _branch = v,
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.md),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: BrandColors.error),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(creating ? 'Créer' : 'Enregistrer'),
        ),
      ],
    );
  }
}

class _Roles extends ConsumerWidget {
  const _Roles();

  Future<void> _edit(BuildContext context, WidgetRef ref, Json? role) async {
    var name = role?['name'] as String?;
    if (role == null) {
      name = await askText(
        context,
        title: 'Nouveau rôle',
        label: 'Nom (ex. Chef de rayon)',
        minLength: 2,
        confirm: 'Suivant',
      );
      if (name == null || !context.mounted) return;
    }
    final picked = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _PermissionsDialog(
        title: name!,
        initial: {...?(role?['permissions'] as List?)?.cast<String>()},
      ),
    );
    if (picked == null || !context.mounted) return;
    final repo = ref.read(teamRepositoryProvider);
    if (await runAction(
      context,
      () => role == null
          ? repo.createRole(name!, picked.toList())
          : repo.setPermissions(role['id'] as String, picked.toList()),
      done: 'Rôle enregistré.',
    )) {
      ref.invalidate(teamRolesProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = profileOf(ref)?.can('roles.manage') ?? false;
    return _ListFrame(
      provider: teamRolesProvider,
      empty: 'Aucun rôle.',
      header: 'Un changement de droits s’applique à tous les employés du rôle.',
      addLabel: 'Nouveau rôle',
      onAdd: canEdit ? () => _edit(context, ref, null) : null,
      tile: (r) {
        final owner = r['code'] == 'owner';
        return ListTile(
          key: Key('role-${r['id']}'),
          title: Text(r['name'] as String),
          subtitle: Text(
            '${r['memberCount']} employé(s) · '
            '${owner ? 'tous les droits' : '${(r['permissions'] as List).length} droit(s)'}',
          ),
          onTap: canEdit && !owner ? () => _edit(context, ref, r) : null,
          trailing: canEdit && r['isSystem'] != true
              ? IconButton(
                  tooltip: 'Supprimer le rôle',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (!await _confirm(
                      context,
                      title: 'Supprimer « ${r['name']} » ?',
                      text: 'Possible uniquement si aucun employé ne l’a.',
                      action: 'Supprimer',
                    )) {
                      return;
                    }
                    if (!context.mounted) return;
                    if (await runAction(
                      context,
                      () => ref
                          .read(teamRepositoryProvider)
                          .deleteRole(r['id'] as String),
                    )) {
                      ref.invalidate(teamRolesProvider);
                    }
                  },
                )
              : (owner ? const Icon(Icons.lock_outline) : null),
        );
      },
    );
  }
}

class _PermissionsDialog extends ConsumerStatefulWidget {
  const _PermissionsDialog({required this.title, required this.initial});

  final String title;
  final Set<String> initial;

  @override
  ConsumerState<_PermissionsDialog> createState() => _PermissionsDialogState();
}

class _PermissionsDialogState extends ConsumerState<_PermissionsDialog> {
  late final _picked = {...widget.initial};

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
    content: SizedBox(
      width: 460,
      height: 520,
      child: ref
          .watch(teamPermissionsProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(errorText(e))),
            data: (all) => ListView(
              children: [
                for (final p in all)
                  CheckboxListTile(
                    key: Key('perm-${p['code']}'),
                    dense: true,
                    title: Text(p['description'] as String),
                    value: _picked.contains(p['code']),
                    onChanged: (on) => setState(
                      () => on!
                          ? _picked.add(p['code'] as String)
                          : _picked.remove(p['code']),
                    ),
                  ),
              ],
            ),
          ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        // Tant que la liste n'est pas là, valider effacerait des droits à l'aveugle.
        onPressed: ref.watch(teamPermissionsProvider).hasValue
            ? () => Navigator.pop(context, _picked)
            : null,
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

class _Branches extends ConsumerWidget {
  const _Branches();

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
  ) async {
    if (await runAction(context, action, done: 'Succursale enregistrée.')) {
      ref.invalidate(teamBranchesProvider);
      ref.invalidate(branchesProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(teamRepositoryProvider);
    return _ListFrame(
      provider: teamBranchesProvider,
      empty: 'Aucune succursale.',
      addLabel: 'Nouvelle succursale',
      onAdd: () async {
        final code = await askText(
          context,
          title: 'Nouvelle succursale',
          label: 'Code court (ex. CAP)',
          confirm: 'Suivant',
        );
        if (code == null || !context.mounted) return;
        final name = await askText(
          context,
          title: 'Succursale ${code.toUpperCase()}',
          label: 'Nom (ex. Cap-Haïtien)',
          confirm: 'Créer',
        );
        if (name == null || !context.mounted) return;
        await _run(
          context,
          ref,
          () => repo.createBranch(code.toUpperCase(), name),
        );
      },
      tile: (b) {
        final active = b['isActive'] == true;
        return ListTile(
          key: Key('branch-${b['id']}'),
          leading: const Icon(Icons.store_outlined),
          title: Text('${b['name']}${active ? '' : ' — désactivée'}'),
          subtitle: Text('Code ${b['code']}'),
          trailing: Wrap(
            children: [
              IconButton(
                tooltip: 'Renommer',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () async {
                  final name = await askText(
                    context,
                    title: 'Renommer la succursale',
                    label: 'Nom',
                    initial: b['name'] as String,
                  );
                  if (name == null || !context.mounted) return;
                  await _run(
                    context,
                    ref,
                    () => repo.updateBranch(b, {'name': name}),
                  );
                },
              ),
              TextButton(
                onPressed: () => _run(
                  context,
                  ref,
                  () => repo.updateBranch(b, {'isActive': !active}),
                ),
                child: Text(active ? 'Désactiver' : 'Réactiver'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Devices extends ConsumerWidget {
  const _Devices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(teamRepositoryProvider);
    return _ListFrame(
      provider: teamDevicesProvider,
      empty: 'Aucun appareil enregistré.',
      header:
          'Appareil perdu ou volé : révoquez-le. Il ne pourra plus ni se '
          'connecter ni envoyer de données.',
      tile: (d) {
        final revoked = d['status'] == 'revoked';
        final seen = d['lastSeenAt'] as String?;
        return ListTile(
          key: Key('device-${d['id']}'),
          leading: Icon(
            d['platform'] == 'web' ? Icons.computer : Icons.phone_android,
          ),
          title: Text('${d['name']}${revoked ? ' — révoqué' : ''}'),
          subtitle: Text(
            seen == null
                ? 'Jamais utilisé'
                : 'Vu le ${DateTime.parse(seen).toLocal().toString().substring(0, 16)}',
          ),
          trailing: TextButton(
            onPressed: () async {
              if (!revoked &&
                  !await _confirm(
                    context,
                    title: 'Révoquer « ${d['name']} » ?',
                    text:
                        'Il est déconnecté immédiatement. Les ventes hors ligne '
                        'pas encore envoyées y restent : réactivez l’appareil '
                        'si vous devez les récupérer.',
                    action: 'Révoquer',
                  )) {
                return;
              }
              if (!context.mounted) return;
              final id = d['id'] as String;
              if (await runAction(
                context,
                () =>
                    revoked ? repo.reactivateDevice(id) : repo.revokeDevice(id),
                done: revoked ? 'Appareil réactivé.' : 'Appareil révoqué.',
              )) {
                ref.invalidate(teamDevicesProvider);
              }
            },
            child: Text(revoked ? 'Réactiver' : 'Révoquer'),
          ),
        );
      },
    );
  }
}
