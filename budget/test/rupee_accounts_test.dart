import 'package:budget/database/tables.dart';
import 'package:budget/struct/rupeeAccounts.dart';
import 'package:flutter_test/flutter_test.dart';

TransactionWallet wallet(String pk, String? currency) => TransactionWallet(
      walletPk: pk,
      name: "Bank",
      dateCreated: DateTime(2026),
      order: 0,
      currency: currency,
      decimals: 2,
      isCreditCard: false,
    );

void main() {
  TransactionWallet? switched(List<TransactionWallet> w,
          {bool transactions = false, bool budgets = false}) =>
      starterAccountToSwitch(w,
          hasTransactions: transactions, hasBudgets: budgets);

  test("Only rupee accounts take bank messages", () {
    expect(holdsRupees(wallet("0", "inr")), true);
    expect(holdsRupees(wallet("0", "INR")), true);
    expect(holdsRupees(wallet("0", "usd")), false);
  });

  test("An empty dollar starter account becomes a rupee account", () {
    expect(switched([wallet("0", "usd")])?.walletPk, "0");
  });

  test("An account in use, or one you made, is never changed", () {
    expect(switched([wallet("0", "usd")], transactions: true), null);
    expect(switched([wallet("0", "usd")], budgets: true), null);
    expect(switched([wallet("0", "usd"), wallet("5", "usd")]), null);
    expect(switched([wallet("5", "usd")]), null);
    expect(switched([wallet("0", "inr")]), null);
  });
}
