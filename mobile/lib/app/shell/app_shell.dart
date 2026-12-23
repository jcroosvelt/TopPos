import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/domain/auth_models.dart';
import '../../features/auth/presentation/auth_controller.dart';
import '../../features/auth/presentation/brand_logo.dart';
import '../../features/offline/presentation/sync_widgets.dart';
import '../../features/team/team_page.dart' show teamPermissions;
import '../theme/app_theme.dart';
import '../theme/brand_colors.dart';

/// Largeur à partir de laquelle on affiche la barre latérale (tablette / PC / Web).
const double kWideBreakpoint = 900;

bool isWide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kWideBreakpoint;

class _NavItem {
  const _NavItem(
    this.label,
    this.icon,
    this.route, [
    this.permission,
    this.module,
    this.anyOf = const [],
  ]);

  final String label;
  final IconData icon;
  final String route;
  final String? permission;

  /// Extension sectorielle exigée ; null = noyau commun.
  final String? module;

  /// Droits dont un seul suffit (écran à onglets).
  final List<String> anyOf;

  bool visibleTo(UserProfile? p) =>
      (anyOf.isEmpty || anyOf.any((a) => p?.can(a) ?? false)) &&
      (permission == null || (p?.can(permission!) ?? false)) &&
      (module == null || (p?.license?.hasModule(module!) ?? false));
}

const _items = [
  _NavItem('Accueil', Icons.dashboard_outlined, '/'),
  _NavItem('Vente', Icons.point_of_sale, '/pos', 'sales.create'),
  _NavItem(
    'Caisse',
    Icons.account_balance_wallet_outlined,
    '/cash',
    'cash.manage',
  ),
  _NavItem(
    'Restaurant',
    Icons.restaurant_outlined,
    '/restaurant',
    'sales.create',
    'restaurant',
  ),
  _NavItem(
    'Cuisine',
    Icons.soup_kitchen_outlined,
    '/kitchen',
    'kitchen.manage',
    'restaurant',
  ),
  _NavItem('Ventes', Icons.receipt_long_outlined, '/sales', 'sales.view'),
  _NavItem(
    'Produits',
    Icons.inventory_2_outlined,
    '/products',
    'products.view',
  ),
  _NavItem('Stock', Icons.warehouse_outlined, '/stock', 'inventory.view'),
  _NavItem(
    'Lots',
    Icons.medication_outlined,
    '/lots',
    'inventory.view',
    'pharmacy',
  ),
  _NavItem('Rayons', Icons.shelves, '/aisles', 'products.view', 'supermarket'),
  _NavItem('Clients', Icons.groups_outlined, '/customers', 'customers.view'),
  _NavItem(
    'Achats',
    Icons.local_shipping_outlined,
    '/purchases',
    'purchases.manage',
  ),
  _NavItem(
    'Finances',
    Icons.account_balance_outlined,
    '/finance',
    'reports.view',
  ),
  _NavItem('Rapports', Icons.bar_chart_outlined, '/reports', 'reports.view'),
  _NavItem(
    'Équipe',
    Icons.badge_outlined,
    '/team',
    null,
    null,
    teamPermissions,
  ),
  _NavItem('Audit', Icons.fact_check_outlined, '/audit', 'audit.view'),
  _NavItem(
    'Paramètres',
    Icons.settings_outlined,
    '/settings',
    'settings.manage',
  ),
  _NavItem('Synchronisation', Icons.sync, '/sync'),
];

/// Cadre commun des écrans de travail : barre latérale sur grand écran,
/// barre d'application + tiroir sur téléphone.
class AppShell extends ConsumerWidget {
  const AppShell({
    required this.title,
    required this.child,
    this.actions = const [],
    this.showBack = false,
    super.key,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool showBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final profile = auth is Authenticated ? auth.profile : null;
    final location =
        GoRouter.maybeOf(context)
            ?.routerDelegate
            .currentConfiguration
            .uri
            .path ??
        '';
    final nav = _Nav(profile: profile, location: location);

    if (isWide(context)) {
      return Scaffold(
        backgroundColor: BrandColors.surface,
        body: Row(
          children: [
            SizedBox(width: 232, child: nav),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  _TopBar(title: title, profile: profile, actions: actions),
                  const Divider(height: 1),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        leading: showBack && context.canPop()
            ? BackButton(onPressed: () => context.pop())
            : null,
        actions: [
          if (profile != null)
            const Padding(
              padding: EdgeInsets.only(right: AppSpacing.sm),
              child: SyncStatusChip(),
            ),
          ...actions,
        ],
      ),
      drawer: Drawer(child: SafeArea(child: nav)),
      body: child,
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.title,
    required this.profile,
    required this.actions,
  });

  final String title;
  final UserProfile? profile;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: LayoutBuilder(
        builder: (context, box) {
          final showName = box.maxWidth > 820;
          return Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              ...actions,
              if (profile != null) ...[
                const SizedBox(width: AppSpacing.md),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: const SyncStatusChip(),
                ),
                const SizedBox(width: AppSpacing.md),
                CircleAvatar(
                  backgroundColor: BrandColors.blue,
                  foregroundColor: Colors.white,
                  child: Text(_initials(profile!.fullName)),
                ),
                if (showName) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile!.fullName,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        profile!.roleLabel,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  final s = parts.take(2).map((p) => p.isEmpty ? '' : p[0]).join();
  return s.toUpperCase();
}

class _Nav extends ConsumerWidget {
  const _Nav({required this.profile, required this.location});

  final UserProfile? profile;
  final String location;

  bool _selected(_NavItem i) =>
      i.route == '/' ? location == '/' : location.startsWith(i.route);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Align(
              alignment: Alignment.centerLeft,
              child: BrandLogo(height: 40),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          // Le menu défile : sa longueur dépend des droits et des extensions.
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final i in _items)
                    if (i.visibleTo(profile))
                      _NavTile(
                        item: i,
                        selected: _selected(i),
                        onTap: () {
                          final scaffold = Scaffold.maybeOf(context);
                          if (scaffold?.hasDrawer ?? false) {
                            Navigator.pop(context);
                          }
                          context.go(i.route);
                        },
                      ),
                ],
              ),
            ),
          ),
          _NavTile(
            item: const _NavItem('Déconnexion', Icons.logout, ''),
            selected: false,
            onTap: () => ref.read(authControllerProvider.notifier).logout(),
          ),
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? BrandColors.blue : const Color(0xFF4A5568);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? const Color(0xFFE6EDF8) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                Icon(item.icon, size: 22, color: fg),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    item.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
