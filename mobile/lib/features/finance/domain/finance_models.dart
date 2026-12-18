class FinanceAccount {
  const FinanceAccount({
    required this.id,
    required this.name,
    required this.kind,
    required this.balance,
  });

  factory FinanceAccount.fromJson(Map<String, dynamic> j) => FinanceAccount(
    id: j['id'] as String,
    name: j['name'] as String,
    kind: j['kind'] as String,
    balance: j['balance'] as String,
  );

  final String id;
  final String name;
  final String kind;
  final String balance;
}

class ExpenseCategory {
  const ExpenseCategory({required this.id, required this.name});

  factory ExpenseCategory.fromJson(Map<String, dynamic> j) =>
      ExpenseCategory(id: j['id'] as String, name: j['name'] as String);

  final String id;
  final String name;
}

class Expense {
  const Expense({
    required this.id,
    required this.amount,
    required this.description,
    required this.expenseDate,
    required this.status,
  });

  factory Expense.fromJson(Map<String, dynamic> j) => Expense(
    id: j['id'] as String,
    amount: j['amount'] as String,
    description: j['description'] as String,
    expenseDate: j['expenseDate'] as String,
    status: j['status'] as String,
  );

  final String id;
  final String amount;
  final String description;
  final String expenseDate;
  final String status;

  bool get isVoided => status == 'voided';
}

class FinanceSummary {
  const FinanceSummary({
    required this.currency,
    required this.revenueExTax,
    required this.costOfGoodsSold,
    required this.grossMargin,
    required this.expenses,
    required this.estimatedResult,
    required this.receivables,
    required this.payables,
    required this.stockValueAtCost,
    required this.accountsTotal,
    required this.notice,
  });

  factory FinanceSummary.fromJson(Map<String, dynamic> j) => FinanceSummary(
    currency: j['currency'] as String,
    revenueExTax: j['revenueExTax'] as String,
    costOfGoodsSold: j['costOfGoodsSold'] as String,
    grossMargin: j['grossMargin'] as String,
    expenses: j['expenses'] as String,
    estimatedResult: j['estimatedResult'] as String,
    receivables: j['receivables'] as String,
    payables: j['payables'] as String,
    stockValueAtCost: j['stockValueAtCost'] as String,
    accountsTotal: j['accountsTotal'] as String,
    notice: j['notice'] as String,
  );

  final String currency;
  final String revenueExTax;
  final String costOfGoodsSold;
  final String grossMargin;
  final String expenses;
  final String estimatedResult;
  final String receivables;
  final String payables;
  final String stockValueAtCost;
  final String accountsTotal;
  final String notice;
}
