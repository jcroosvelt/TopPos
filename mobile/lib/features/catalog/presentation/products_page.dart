import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/network/api_client.dart';
import '../../auth/domain/auth_models.dart';
import '../../auth/presentation/auth_controller.dart';
import 'catalog_providers.dart';

String errorText(Object e) =>
    e is ApiException ? e.message : 'Une erreur est survenue.';

UserProfile? profileOf(WidgetRef ref) {
  final auth = ref.watch(authControllerProvider);
  return auth is Authenticated ? auth.profile : null;
}

/// Liste du catalogue avec recherche (nom, SKU ou code-barres).
class ProductsPage extends ConsumerWidget {
  const ProductsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(productsProvider);
    final canCreate = profileOf(ref)?.can('products.create') ?? false;
    final canEdit = profileOf(ref)?.can('products.edit') ?? false;
    return AppShell(
      title: 'Produits',
      child: Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: canCreate
            ? FloatingActionButton.extended(
                onPressed: () => context.push('/products/new'),
                icon: const Icon(Icons.add),
                label: const Text('Nouveau produit'),
              )
            : null,
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Rechercher (nom, SKU, code-barres)',
                ),
                onSubmitted: (v) =>
                    ref.read(productSearchProvider.notifier).set(v),
              ),
            ),
            Expanded(
              child: products.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(errorText(e)),
                      const SizedBox(height: AppSpacing.sm),
                      FilledButton(
                        onPressed: () => ref.invalidate(productsProvider),
                        child: const Text('Réessayer'),
                      ),
                    ],
                  ),
                ),
                data: (items) => items.isEmpty
                    ? const Center(child: Text('Aucun produit.'))
                    : Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 900),
                          child: Card(
                            color: Colors.white,
                            margin: const EdgeInsets.fromLTRB(
                              AppSpacing.md,
                              0,
                              AppSpacing.md,
                              AppSpacing.md,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: RefreshIndicator(
                              onRefresh: () async =>
                                  ref.invalidate(productsProvider),
                              child: ListView.separated(
                                itemCount: items.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (context, i) {
                                  final p = items[i];
                                  final v = p.variants.first;
                                  return ListTile(
                                    onTap: canEdit
                                        ? () => context.push(
                                            '/products/${p.id}/edit',
                                          )
                                        : null,
                                    title: Text(p.name),
                                    subtitle: Text(
                                      'SKU ${v.sku} · ${p.unit.code}'
                                      '${p.variants.length > 1 ? ' · ${p.variants.length} variantes' : ''}',
                                    ),
                                    trailing: Text(
                                      v.salePrice,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
