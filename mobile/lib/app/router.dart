import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/admin/admin_pages.dart';
import '../features/auth/presentation/auth_controller.dart';
import '../features/auth/presentation/brand_logo.dart';
import '../features/auth/presentation/change_password_page.dart';
import '../features/auth/presentation/login_page.dart';
import '../features/catalog/presentation/product_edit_page.dart';
import '../features/catalog/presentation/product_form_page.dart';
import '../features/customers/presentation/customer_detail_page.dart';
import '../features/customers/presentation/customers_page.dart';
import '../features/finance/presentation/finance_page.dart';
import '../features/reports/presentation/audit_page.dart';
import '../features/reports/presentation/reports_page.dart';
import '../features/reports/presentation/settings_page.dart';
import '../features/purchasing/presentation/purchase_form_page.dart';
import '../features/purchasing/presentation/purchases_page.dart';
import '../features/catalog/presentation/products_page.dart';
import '../features/catalog/presentation/stock_page.dart';
import '../features/offline/presentation/sync_page.dart';
import '../features/operations/purchase_orders_page.dart';
import '../features/operations/transfers_page.dart';
import '../features/sales/presentation/cash_page.dart';
import '../features/sales/presentation/pos_page.dart';
import '../features/sales/presentation/sales_history_page.dart';
import '../features/sectors/presentation/aisles_page.dart';
import '../features/sectors/presentation/kitchen_page.dart';
import '../features/sectors/presentation/lots_page.dart';
import '../features/sectors/presentation/order_page.dart';
import '../features/sectors/presentation/restaurant_page.dart';
import '../features/system_status/presentation/home_page.dart';
import '../features/team/team_page.dart';

abstract final class AppRoutes {
  static const home = '/';
  static const login = '/login';
  static const changePassword = '/change-password';
  static const products = '/products';
  static const newProduct = '/products/new';
  static const stock = '/stock';
  static const pos = '/pos';
  static const cash = '/cash';
  static const sales = '/sales';
  static const sync = '/sync';
  static const customers = '/customers';
  static const purchases = '/purchases';
  static const newPurchase = '/purchases/new';
  static const finance = '/finance';
  static const purchaseOrders = '/purchase-orders';
  static const transfers = '/transfers';
  static const reports = '/reports';
  static const audit = '/audit';
  static const settings = '/settings';
  static const restaurant = '/restaurant';
  static const kitchen = '/kitchen';
  static const lots = '/lots';
  static const aisles = '/aisles';
  static const team = '/team';

  /// Espace de l'éditeur : aucun lien depuis l'application des commerces.
  static const admin = '/admin';
}

/// Règle d'accès unique, testable : où doit se trouver l'utilisateur selon son état ?
String? redirectFor(AuthState auth, String location) {
  // L'espace éditeur a sa propre authentification (jeton distinct, en mémoire).
  if (location == AppRoutes.admin) return null;
  switch (auth) {
    case AuthUnknown():
      return null; // écran de chargement affiché par le routeur lui-même
    case Unauthenticated():
      return location == AppRoutes.login ? null : AppRoutes.login;
    case Authenticated(:final profile):
      if (profile.mustChangePassword) {
        return location == AppRoutes.changePassword
            ? null
            : AppRoutes.changePassword;
      }
      if (location == AppRoutes.login || location == AppRoutes.changePassword) {
        return AppRoutes.home;
      }
      return null;
  }
}

GoRouter buildRouter({
  required AuthState Function() readAuth,
  required Listenable refresh,
}) {
  return GoRouter(
    initialLocation: AppRoutes.home,
    refreshListenable: refresh,
    redirect: (context, state) =>
        redirectFor(readAuth(), state.matchedLocation),
    routes: [
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => const _HomeGate(),
      ),
      GoRoute(
        path: AppRoutes.products,
        builder: (context, state) => const ProductsPage(),
      ),
      GoRoute(
        path: AppRoutes.newProduct,
        builder: (context, state) => const ProductFormPage(),
      ),
      GoRoute(
        path: '/products/:id/edit',
        builder: (context, state) =>
            ProductEditPage(productId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.stock,
        builder: (context, state) => const StockPage(),
      ),
      GoRoute(
        path: AppRoutes.pos,
        builder: (context, state) => const PosPage(),
      ),
      GoRoute(
        path: AppRoutes.cash,
        builder: (context, state) => const CashPage(),
      ),
      GoRoute(
        path: AppRoutes.sync,
        builder: (context, state) => const SyncPage(),
      ),
      GoRoute(
        path: AppRoutes.sales,
        builder: (context, state) => const SalesHistoryPage(),
      ),
      GoRoute(
        path: '/sales/:id',
        builder: (context, state) =>
            ReceiptPage(saleId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.customers,
        builder: (context, state) => const CustomersPage(),
      ),
      GoRoute(
        path: '/customers/:id',
        builder: (context, state) =>
            CustomerDetailPage(customerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.purchases,
        builder: (context, state) => const PurchasesPage(),
      ),
      GoRoute(
        path: AppRoutes.newPurchase,
        builder: (context, state) => const PurchaseFormPage(),
      ),
      GoRoute(
        path: AppRoutes.purchaseOrders,
        builder: (context, state) => const PurchaseOrdersPage(),
      ),
      GoRoute(
        path: AppRoutes.transfers,
        builder: (context, state) => const TransfersPage(),
      ),
      GoRoute(
        path: AppRoutes.finance,
        builder: (context, state) => const FinancePage(),
      ),
      GoRoute(
        path: AppRoutes.reports,
        builder: (context, state) => const ReportsPage(),
      ),
      GoRoute(
        path: AppRoutes.audit,
        builder: (context, state) => const AuditPage(),
      ),
      GoRoute(
        path: AppRoutes.settings,
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: AppRoutes.restaurant,
        builder: (context, state) => const RestaurantPage(),
      ),
      GoRoute(
        path: '/restaurant/orders/:id',
        builder: (context, state) =>
            OrderPage(orderId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.kitchen,
        builder: (context, state) => const KitchenPage(),
      ),
      GoRoute(
        path: AppRoutes.lots,
        builder: (context, state) => const LotsPage(),
      ),
      GoRoute(
        path: AppRoutes.aisles,
        builder: (context, state) => const AislesPage(),
      ),
      GoRoute(
        path: AppRoutes.team,
        builder: (context, state) => const TeamPage(),
      ),
      GoRoute(
        path: AppRoutes.admin,
        builder: (context, state) => const AdminGatePage(),
      ),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: AppRoutes.changePassword,
        builder: (context, state) => const ChangePasswordPage(),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('TopPos')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Page introuvable'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go(AppRoutes.home),
              child: const Text("Retour à l'accueil"),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Écran de chargement tant que la reprise de session n'est pas terminée.
class _HomeGate extends ConsumerWidget {
  const _HomeGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(authControllerProvider) is AuthUnknown
        ? const _Splash()
        : const HomePage();
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: BrandLogo(height: 96)));
  }
}
