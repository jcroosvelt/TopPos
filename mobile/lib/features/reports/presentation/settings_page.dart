import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../catalog/presentation/products_page.dart';
import '../../operations/settings_cards.dart';
import '../domain/report_models.dart';
import 'reports_providers.dart';

/// Paramètres du commerce. La devise de base est affichée mais non modifiable (ADR-004).
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = profileOf(ref);
    final canEdit = profile?.can('settings.manage') ?? false;
    final settings = ref.watch(settingsProvider);
    return AppShell(
      title: 'Paramètres',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: settings.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(errorText(e))),
            data: (s) => _SettingsForm(
              key: ValueKey(s.version),
              settings: s,
              canEdit: canEdit,
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsForm extends ConsumerStatefulWidget {
  const _SettingsForm({
    super.key,
    required this.settings,
    required this.canEdit,
  });
  final BusinessSettings settings;
  final bool canEdit;

  @override
  ConsumerState<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<_SettingsForm> {
  late final _name = TextEditingController(text: widget.settings.name);
  late final _trade = TextEditingController(
    text: widget.settings.tradeName ?? '',
  );
  late final _tz = TextEditingController(text: widget.settings.timezone);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _trade.dispose();
    _tz.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Le nom du commerce est obligatoire.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(reportsRepositoryProvider)
          .saveSettings(
            version: widget.settings.version,
            name: _name.text,
            tradeName: _trade.text,
            timezone: _tz.text,
          );
      ref.invalidate(settingsProvider);
      messenger.showSnackBar(
        const SnackBar(content: Text('Paramètres enregistrés.')),
      );
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.canEdit;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        TextField(
          controller: _name,
          enabled: edit,
          decoration: const InputDecoration(labelText: 'Nom du commerce'),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _trade,
          enabled: edit,
          decoration: const InputDecoration(labelText: 'Nom commercial'),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _tz,
          enabled: edit,
          decoration: const InputDecoration(
            labelText: 'Fuseau horaire (ex. America/Port-au-Prince)',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        InputDecorator(
          decoration: const InputDecoration(
            labelText: 'Devise de base (non modifiable)',
          ),
          child: Text(widget.settings.baseCurrency),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        if (edit)
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Enregistrement…' : 'Enregistrer'),
          )
        else
          const Text(
            'Vous pouvez consulter ces paramètres mais pas les modifier.',
          ),
        const OperationsSettingsCards(),
      ],
    );
  }
}
