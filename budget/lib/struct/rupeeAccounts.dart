import 'package:budget/database/tables.dart';

/// Bank messages are always in rupees, so they only go into rupee accounts.
/// (An account without a currency isn't tied to another one.)
bool holdsRupees(TransactionWallet w) =>
    w.currency == null || w.currency!.toLowerCase() == "inr";

/// The untouched account every new install starts with, when the phone's
/// region gave it another currency. Safe to switch to rupees only while
/// nothing has been recorded or planned in that currency.
TransactionWallet? starterAccountToSwitch(
  List<TransactionWallet> wallets, {
  required bool hasTransactions,
  required bool hasBudgets,
}) {
  if (wallets.length != 1 || hasTransactions || hasBudgets) return null;
  TransactionWallet only = wallets.single;
  return only.walletPk == "0" && !holdsRupees(only) ? only : null;
}
