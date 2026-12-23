import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart';
import '../../core/network/api_client.dart';
import '../sectors/domain/sector_models.dart';
import 'admin_api.dart';

const _modules = {
  'loyalty': 'Fidélité',
  'multi_currency': 'Multi-devises',
  'purchase_orders': 'Bons de commande',
  'exports': 'Exports XLSX/PDF',
  ...Sector.labels,
};

String _err(Object e) => e is ApiException ? e.message : 'Action impossible.';

String _date(Object? iso) =>
    iso is String && iso.length >= 10 ? iso.substring(0, 10) : '—';

/// Espace Super Admin (éditeur). Aucun lien depuis l'écran de connexion des commerces :
/// l'adresse `/admin` est communiquée à l'équipe de l'éditeur ; aucun parcours d'inscription.
class AdminGatePage extends ConsumerWidget {
  const AdminGatePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(adminSessionProvider);
    return session == null
        ? const AdminLoginPage()
        : const AdminDashboardPage();
  }
}

class AdminLoginPage extends ConsumerStatefulWidget {
  const AdminLoginPage({super.key});

  @override
  ConsumerState<AdminLoginPage> createState() => _AdminLoginPageState();
}

class _AdminLoginPageState extends ConsumerState<AdminLoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _needCode = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final must = await ref
          .read(adminSessionProvider.notifier)
          .login(
            _email.text,
            _password.text,
            code: _code.text.trim().isEmpty ? null : _code.text.trim(),
          );
      if (must && mounted) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _ChangePasswordDialog(current: _password.text),
        );
      }
    } on ApiException catch (e) {
      if (e.code == 'mfa_required') {
        if (mounted) setState(() => _needCode = true);
      } else if (mounted) {
        setState(() => _error = e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('TopPos — Administration centrale')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Accès réservé à l’éditeur.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  key: const Key('admin-email'),
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'E-mail'),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextField(
                  key: const Key('admin-password'),
                  controller: _password,
                  obscureText: true,
                  onSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(labelText: 'Mot de passe'),
                ),
                if (_needCode) ...[
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    key: const Key('admin-code'),
                    controller: _code,
                    keyboardType: TextInputType.number,
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(
                      labelText: 'Code de vérification (6 chiffres)',
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    _error!,
                    style: const TextStyle(color: Color(0xFFB3261E)),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                FilledButton(
                  key: const Key('admin-login'),
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? 'Connexion…' : 'Se connecter'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChangePasswordDialog extends ConsumerStatefulWidget {
  const _ChangePasswordDialog({required this.current});
  final String current;

  @override
  ConsumerState<_ChangePasswordDialog> createState() =>
      _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends ConsumerState<_ChangePasswordDialog> {
  final _next = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _next.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Choisissez un nouveau mot de passe'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _next,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Nouveau mot de passe (12 caractères min.)',
            ),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () async {
            final navigator = Navigator.of(context);
            final notifier = ref.read(adminSessionProvider.notifier);
            try {
              await notifier.changePassword(widget.current, _next.text);
              // Le jeton émis avant le changement reste valable : on se reconnecte proprement.
              notifier.logout();
              navigator.pop();
            } catch (e) {
              setState(() => _error = _err(e));
            }
          },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

class _MfaDialog extends ConsumerStatefulWidget {
  const _MfaDialog({required this.enabled});
  final bool enabled;

  @override
  ConsumerState<_MfaDialog> createState() => _MfaDialogState();
}

class _MfaDialogState extends ConsumerState<_MfaDialog> {
  final _code = TextEditingController();
  final _password = TextEditingController();
  String? _secret;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (!widget.enabled) {
      ref
          .read(adminSessionProvider.notifier)
          .mfaSetup()
          .then((r) {
            if (mounted) setState(() => _secret = r['secret'] as String?);
          })
          .catchError((Object e) {
            if (mounted) setState(() => _error = _err(e));
          });
    }
  }

  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(adminSessionProvider.notifier);
    return AlertDialog(
      title: Text(
        widget.enabled
            ? 'Désactiver la double authentification'
            : 'Activer la double authentification',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.enabled) ...[
            const Text(
              'Saisissez cette clé dans votre application d’authentification '
              '(Google Authenticator, Aegis…), puis le code à 6 chiffres affiché.',
            ),
            SelectableText(
              _secret ?? '…',
              key: const Key('admin-mfa-secret'),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 16),
            ),
          ] else
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Mot de passe'),
            ),
          TextField(
            key: const Key('admin-mfa-code'),
            controller: _code,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Code (6 chiffres)'),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
        FilledButton(
          onPressed: () async {
            final navigator = Navigator.of(context);
            try {
              if (widget.enabled) {
                await notifier.mfaDisable(_code.text.trim(), _password.text);
                notifier.setMfa(false);
              } else {
                await notifier.mfaEnable(_code.text.trim());
                notifier.setMfa(true);
              }
              navigator.pop();
            } catch (e) {
              setState(() => _error = _err(e));
            }
          },
          child: const Text('Confirmer'),
        ),
      ],
    );
  }
}

class AdminDashboardPage extends ConsumerWidget {
  const AdminDashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(adminSessionProvider);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Administration centrale'),
          actions: [
            Center(child: Text(session?.fullName ?? '')),
            IconButton(
              key: const Key('admin-mfa'),
              tooltip: session?.mfaEnabled == true
                  ? 'Double authentification : active'
                  : 'Activer la double authentification',
              icon: Icon(
                session?.mfaEnabled == true
                    ? Icons.verified_user
                    : Icons.shield_outlined,
              ),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    _MfaDialog(enabled: session?.mfaEnabled == true),
              ),
            ),
            IconButton(
              tooltip: 'Se déconnecter',
              icon: const Icon(Icons.logout),
              onPressed: () => ref.read(adminSessionProvider.notifier).logout(),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Installations'),
              Tab(text: 'Clients'),
              Tab(text: 'Journal d’audit'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [_InstallationsTab(), _ClientsTab(), _AuditTab()],
        ),
      ),
    );
  }
}

String _stateLabel(Map<String, dynamic> i) {
  final lic = i['latestLicense'] as Map<String, dynamic>?;
  if (lic == null) return 'Aucune licence';
  final exp = lic['expiresAt'] as String?;
  return '${lic['status']} · échéance ${_date(exp)}';
}

class _InstallationsTab extends ConsumerWidget {
  const _InstallationsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(adminInstallationsProvider);
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('admin-new-installation'),
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('Préparer une installation'),
              onPressed: () async {
                final done = await showDialog<bool>(
                  context: context,
                  builder: (_) => const _NewInstallationDialog(),
                );
                if (done == true) ref.invalidate(adminInstallationsProvider);
              },
            ),
          ),
          Expanded(
            child: data.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text(_err(e))),
              data: (list) => list.isEmpty
                  ? const Center(child: Text('Aucune installation.'))
                  : ListView(
                      children: [
                        for (final i in list)
                          Card(
                            color: Colors.white,
                            child: ListTile(
                              title: Text(
                                '${(i['clientCompany'] as Map)['legalName']} · ${(i['tenant'] as Map)['slug']}',
                              ),
                              subtitle: Text(
                                '${i['status']} · ${_stateLabel(i)}\n'
                                'Dernière validation : ${_date(i['lastLicenseCheckAt'])} · version ${i['appVersion'] ?? '—'}',
                              ),
                              isThreeLine: true,
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () async {
                                await Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => _InstallationPage(
                                      id: i['id'] as String,
                                    ),
                                  ),
                                );
                                ref.invalidate(adminInstallationsProvider);
                              },
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NewInstallationDialog extends ConsumerStatefulWidget {
  const _NewInstallationDialog();

  @override
  ConsumerState<_NewInstallationDialog> createState() =>
      _NewInstallationDialogState();
}

class _NewInstallationDialogState
    extends ConsumerState<_NewInstallationDialog> {
  final _c = {
    for (final k in [
      'legalName',
      'slug',
      'baseCurrency',
      'ownerEmail',
      'ownerFullName',
    ])
      k: TextEditingController(),
  };
  final _mods = <String>{};
  bool _busy = false;
  String? _error;
  String? _temp;

  @override
  void initState() {
    super.initState();
    _c['baseCurrency']!.text = 'HTG';
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref.read(adminActionsProvider).createInstallation({
        for (final e in _c.entries) e.key: e.value.text.trim(),
        'modules': _mods.toList(),
      });
      setState(() => _temp = r['temporaryPassword'] as String?);
    } catch (e) {
      setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_temp != null) {
      return AlertDialog(
        title: const Text('Installation préparée'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Mot de passe temporaire du propriétaire — affiché UNE SEULE FOIS. '
              'Transmettez-le par un canal sûr. Créez ensuite la licence et activez l’installation.',
            ),
            const SizedBox(height: AppSpacing.sm),
            SelectableText(
              _temp!,
              key: const Key('admin-temp-password'),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 18),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: _temp!)),
            child: const Text('Copier'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Terminé'),
          ),
        ],
      );
    }
    Widget field(String key, String label) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: TextField(
        controller: _c[key],
        decoration: InputDecoration(labelText: label),
      ),
    );
    return AlertDialog(
      title: const Text('Préparer une installation'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            field('legalName', 'Raison sociale du client'),
            field('slug', 'Code entreprise (ex. acme)'),
            field('baseCurrency', 'Devise de base (ex. HTG)'),
            field('ownerEmail', 'E-mail du propriétaire'),
            field('ownerFullName', 'Nom du propriétaire'),
            Wrap(
              spacing: 6,
              children: [
                for (final m in _modules.entries)
                  FilterChip(
                    label: Text(m.value),
                    selected: _mods.contains(m.key),
                    onSelected: (v) => setState(
                      () => v ? _mods.add(m.key) : _mods.remove(m.key),
                    ),
                  ),
              ],
            ),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: const Text('Créer'),
        ),
      ],
    );
  }
}

class _InstallationPage extends ConsumerWidget {
  const _InstallationPage({required this.id});
  final String id;

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      ref.invalidate(adminInstallationProvider(id));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_err(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(adminInstallationProvider(id));
    final actions = ref.read(adminActionsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Installation')),
      body: data.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(_err(e))),
        data: (i) {
          final licenses = (i['licenses'] as List).cast<Map<String, dynamic>>();
          final modules = (i['modules'] as List).cast<String>().toSet();
          final status = i['status'] as String;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              Text(
                '${(i['clientCompany'] as Map)['legalName']} — ${(i['tenant'] as Map)['slug']}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                'État : $status · version ${i['appVersion'] ?? '—'} · dernière validation de licence : ${_date(i['lastLicenseCheckAt'])}',
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (status == 'planned')
                    FilledButton(
                      onPressed: () => _run(
                        context,
                        ref,
                        () => actions.installationAction(id, 'activate'),
                      ),
                      child: const Text('Activer l’installation'),
                    ),
                  if (status == 'active')
                    OutlinedButton(
                      onPressed: () => _run(
                        context,
                        ref,
                        () => actions.installationAction(
                          id,
                          'suspend',
                          reason: 'Suspendue par l’éditeur',
                        ),
                      ),
                      child: const Text('Suspendre'),
                    ),
                  if (status == 'suspended')
                    FilledButton(
                      onPressed: () => _run(
                        context,
                        ref,
                        () => actions.installationAction(id, 'reactivate'),
                      ),
                      child: const Text('Réactiver'),
                    ),
                  if (status != 'decommissioned')
                    OutlinedButton(
                      onPressed: () async {
                        final ok = await _confirm(
                          context,
                          'Désactiver définitivement cette installation ?',
                        );
                        if (ok && context.mounted) {
                          await _run(
                            context,
                            ref,
                            () =>
                                actions.installationAction(id, 'decommission'),
                          );
                        }
                      },
                      child: const Text('Désactiver définitivement'),
                    ),
                  OutlinedButton(
                    onPressed: () async {
                      final done = await showDialog<String>(
                        context: context,
                        builder: (_) => _NewLicenseDialog(installationId: id),
                      );
                      if (done != null) {
                        ref.invalidate(adminInstallationProvider(id));
                      }
                    },
                    child: const Text('Nouvelle licence'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Text('Modules', style: Theme.of(context).textTheme.titleMedium),
              Wrap(
                spacing: 6,
                children: [
                  for (final m in _modules.entries)
                    FilterChip(
                      label: Text(m.value),
                      selected: modules.contains(m.key),
                      onSelected: (v) => _run(context, ref, () {
                        final next = {...modules};
                        if (v) {
                          next.add(m.key);
                        } else {
                          next.remove(m.key);
                        }
                        return actions.setModules(id, next.toList());
                      }),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Text('Licences', style: Theme.of(context).textTheme.titleMedium),
              for (final l in licenses)
                Card(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${l['status']} · clé …${l['keyHint'] ?? ''} · ${l['planName'] ?? 'sans plan'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          'Du ${_date(l['startsAt'])} au ${_date(l['expiresAt'])} · tolérance hors ligne ${l['offlineGraceHours']} h · '
                          'limites : succursales ${l['maxBranches'] ?? '∞'}, appareils ${l['maxDevices'] ?? '∞'}, utilisateurs ${l['maxUsers'] ?? '∞'}',
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (l['status'] == 'draft' ||
                                l['status'] == 'suspended')
                              TextButton(
                                onPressed: () => _run(
                                  context,
                                  ref,
                                  () => actions.licenseAction(
                                    l['id'] as String,
                                    'activate',
                                  ),
                                ),
                                child: Text(
                                  l['status'] == 'draft'
                                      ? 'Activer'
                                      : 'Reprendre',
                                ),
                              ),
                            if (l['status'] == 'active' ||
                                l['status'] == 'suspended')
                              TextButton(
                                onPressed: () async {
                                  final iso = await _pickExpiry(context);
                                  if (iso != null && context.mounted) {
                                    await _run(
                                      context,
                                      ref,
                                      () => actions.licenseAction(
                                        l['id'] as String,
                                        'renew',
                                        body: {'expiresAt': iso},
                                      ),
                                    );
                                  }
                                },
                                child: const Text('Renouveler'),
                              ),
                            if (l['status'] == 'active')
                              TextButton(
                                onPressed: () => _run(
                                  context,
                                  ref,
                                  () => actions.licenseAction(
                                    l['id'] as String,
                                    'suspend',
                                    body: {'reason': 'Suspendue par l’éditeur'},
                                  ),
                                ),
                                child: const Text('Suspendre'),
                              ),
                            if (l['status'] != 'revoked')
                              TextButton(
                                key: Key('edit-${l['id']}'),
                                onPressed: () async {
                                  final done = await showDialog<bool>(
                                    context: context,
                                    builder: (_) =>
                                        _EditLicenseDialog(license: l),
                                  );
                                  if (done == true) {
                                    ref.invalidate(
                                      adminInstallationProvider(id),
                                    );
                                  }
                                },
                                child: const Text('Limites'),
                              ),
                            if (l['status'] != 'revoked')
                              TextButton(
                                onPressed: () async {
                                  final ok = await _confirm(
                                    context,
                                    'Réémettre la clé ? L’ancienne ne sera plus valable.',
                                  );
                                  if (!ok || !context.mounted) return;
                                  try {
                                    final r = await actions.rotateKey(
                                      l['id'] as String,
                                    );
                                    if (!context.mounted) return;
                                    await showDialog<void>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text('Nouvelle clé'),
                                        content: SelectableText(
                                          '${r['licenseKey']}\n\nAffichée une seule fois.',
                                        ),
                                        actions: [
                                          FilledButton(
                                            onPressed: () => Navigator.pop(ctx),
                                            child: const Text('Terminé'),
                                          ),
                                        ],
                                      ),
                                    );
                                    ref.invalidate(
                                      adminInstallationProvider(id),
                                    );
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(content: Text(_err(e))),
                                          );
                                    }
                                  }
                                },
                                child: const Text('Réémettre la clé'),
                              ),
                            if (l['status'] != 'revoked')
                              TextButton(
                                onPressed: () async {
                                  final ok = await _confirm(
                                    context,
                                    'Révoquer cette licence ? Action définitive.',
                                  );
                                  if (ok && context.mounted) {
                                    await _run(
                                      context,
                                      ref,
                                      () => actions.licenseAction(
                                        l['id'] as String,
                                        'revoke',
                                        body: {
                                          'reason': 'Révoquée par l’éditeur',
                                        },
                                      ),
                                    );
                                  }
                                },
                                child: const Text('Révoquer'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Suivi support / mises à jour / sauvegardes',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final text = await _prompt(context, 'Note de suivi');
                      if (text != null && context.mounted) {
                        await _run(
                          context,
                          ref,
                          () => actions.addSupport(id, 'support', text),
                        );
                      }
                    },
                    child: const Text('Ajouter'),
                  ),
                ],
              ),
              for (final r
                  in (i['supportRecords'] as List).cast<Map<String, dynamic>>())
                ListTile(
                  dense: true,
                  title: Text('${r['kind']} · ${r['summary']}'),
                  subtitle: Text(_date(r['createdAt'])),
                ),
            ],
          );
        },
      ),
    );
  }
}

Future<bool> _confirm(BuildContext context, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmer'),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> _prompt(BuildContext context, String label) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: TextField(
        controller: c,
        decoration: InputDecoration(labelText: label),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, c.text.trim()),
          child: const Text('Enregistrer'),
        ),
      ],
    ),
  );
}

Future<String?> _pickExpiry(BuildContext context) async {
  final now = DateTime.now();
  final d = await showDatePicker(
    context: context,
    initialDate: now.add(const Duration(days: 365)),
    firstDate: now.add(const Duration(days: 1)),
    lastDate: now.add(const Duration(days: 365 * 10)),
  );
  return d?.toUtc().toIso8601String();
}

class _EditLicenseDialog extends ConsumerStatefulWidget {
  const _EditLicenseDialog({required this.license});
  final Map<String, dynamic> license;

  @override
  ConsumerState<_EditLicenseDialog> createState() => _EditLicenseDialogState();
}

class _EditLicenseDialogState extends ConsumerState<_EditLicenseDialog> {
  late final _grace = TextEditingController(
    text: '${widget.license['offlineGraceHours'] ?? 72}',
  );
  late final _branches = TextEditingController(
    text: '${widget.license['maxBranches'] ?? ''}',
  );
  late final _devices = TextEditingController(
    text: '${widget.license['maxDevices'] ?? ''}',
  );
  late final _users = TextEditingController(
    text: '${widget.license['maxUsers'] ?? ''}',
  );
  String? _error;

  @override
  void dispose() {
    for (final c in [_grace, _branches, _devices, _users]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget f(TextEditingController c, String label, {Key? key}) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: TextField(
        key: key,
        controller: c,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label),
      ),
    );
    return AlertDialog(
      title: const Text('Limites et tolérance'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            f(
              _grace,
              'Tolérance hors ligne (heures)',
              key: const Key('edit-grace'),
            ),
            f(_branches, 'Max. succursales', key: const Key('edit-branches')),
            f(_devices, 'Max. appareils'),
            f(_users, 'Max. utilisateurs'),
            const Text('Vide = illimité. Effet immédiat côté serveur.'),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          key: const Key('edit-save'),
          onPressed: () async {
            int? n(TextEditingController c) => int.tryParse(c.text.trim());
            final navigator = Navigator.of(context);
            try {
              await ref.read(adminActionsProvider).updateLicense(
                widget.license['id'] as String,
                {
                  'offlineGraceHours': n(_grace) ?? 72,
                  'maxBranches': n(_branches),
                  'maxDevices': n(_devices),
                  'maxUsers': n(_users),
                },
              );
              navigator.pop(true);
            } catch (e) {
              setState(() => _error = _err(e));
            }
          },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

class _NewLicenseDialog extends ConsumerStatefulWidget {
  const _NewLicenseDialog({required this.installationId});
  final String installationId;

  @override
  ConsumerState<_NewLicenseDialog> createState() => _NewLicenseDialogState();
}

class _NewLicenseDialogState extends ConsumerState<_NewLicenseDialog> {
  final _days = TextEditingController(text: '365');
  final _grace = TextEditingController(text: '72');
  final _branches = TextEditingController();
  final _devices = TextEditingController();
  final _users = TextEditingController();
  final _plan = TextEditingController();
  String? _error;
  String? _key;

  @override
  void dispose() {
    for (final c in [_days, _grace, _branches, _devices, _users, _plan]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _n(TextEditingController c) => int.tryParse(c.text.trim());

  Future<void> _submit() async {
    try {
      final days = _n(_days) ?? 365;
      final r = await ref.read(adminActionsProvider).createLicense({
        'installationId': widget.installationId,
        'expiresAt': DateTime.now()
            .toUtc()
            .add(Duration(days: days))
            .toIso8601String(),
        'offlineGraceHours': _n(_grace) ?? 72,
        'maxBranches': ?_n(_branches),
        'maxDevices': ?_n(_devices),
        'maxUsers': ?_n(_users),
        if (_plan.text.trim().isNotEmpty) 'planName': _plan.text.trim(),
      });
      setState(() => _key = r['licenseKey'] as String?);
    } catch (e) {
      setState(() => _error = _err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_key != null) {
      return AlertDialog(
        title: const Text('Licence créée (brouillon)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Clé de licence — affichée UNE SEULE FOIS (seule son empreinte est conservée). '
              'Activez ensuite la licence pour autoriser l’installation.',
            ),
            SelectableText(_key!, key: const Key('admin-license-key')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: _key!)),
            child: const Text('Copier'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'ok'),
            child: const Text('Terminé'),
          ),
        ],
      );
    }
    Widget f(TextEditingController c, String label, {bool number = true}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: TextField(
            controller: c,
            keyboardType: number ? TextInputType.number : TextInputType.text,
            decoration: InputDecoration(labelText: label),
          ),
        );
    return AlertDialog(
      title: const Text('Nouvelle licence'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            f(_days, 'Durée (jours)'),
            f(_grace, 'Tolérance hors ligne (heures)'),
            f(_branches, 'Max. succursales (vide = illimité)'),
            f(_devices, 'Max. appareils (vide = illimité)'),
            f(_users, 'Max. utilisateurs (vide = illimité)'),
            f(_plan, 'Formule (optionnel)', number: false),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Créer')),
      ],
    );
  }
}

class _ClientsTab extends ConsumerWidget {
  const _ClientsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(adminClientsProvider);
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Enregistrer un client'),
              onPressed: () async {
                final name = await _prompt(context, 'Raison sociale du client');
                if (name == null || name.length < 2) return;
                try {
                  await ref.read(adminActionsProvider).createClient({
                    'legalName': name,
                  });
                  ref.invalidate(adminClientsProvider);
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(_err(e))));
                  }
                }
              },
            ),
          ),
          Expanded(
            child: data.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text(_err(e))),
              data: (list) => ListView(
                children: [
                  for (final c in list)
                    ListTile(
                      title: Text('${c['legalName']}'),
                      subtitle: Text(
                        '${c['contactEmail'] ?? 'sans contact'} · ${(c['_count'] as Map<String, dynamic>?)?['installations'] ?? 0} installation(s)',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuditTab extends ConsumerWidget {
  const _AuditTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(adminAuditProvider);
    return data.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(_err(e))),
      data: (list) => ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          for (final a in list)
            ListTile(
              dense: true,
              title: Text('${a['action']}'),
              subtitle: Text(
                '${a['entityType']} · ${(a['createdAt'] as String).replaceFirst('T', ' ').substring(0, 19)}',
              ),
            ),
        ],
      ),
    );
  }
}
