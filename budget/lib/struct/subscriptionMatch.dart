import 'package:budget/database/tables.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/smartCategoriser.dart' show normaliseTitle;
import 'package:budget/struct/smsParser.dart';
import 'package:drift/drift.dart';

/// Links bank messages to subscriptions and repeating payments, which the
/// app adds by itself on their due date. The bank may charge a little
/// earlier or later, or on another account, so the usual duplicate check
/// (same account, within 3 hours) misses them.

const Duration subscriptionWindow = Duration(days: 3);

bool _nameMatches(String title, String payee) {
  Set<String> words(String s) =>
      normaliseTitle(s).split(' ').where((w) => w.length >= 4).toSet();
  return words(title).intersection(words(payee)).isNotEmpty;
}

/// How well [message] fits [t], or null when it isn't the same payment.
double? subscriptionMatchScore(ParsedSms message, Transaction t) {
  if (t.type != TransactionSpecialType.subscription &&
      t.type != TransactionSpecialType.repetitive) return null;
  if (t.skipPaid || t.income != message.income) return null;
  Duration apart = t.dateCreated.difference(message.date).abs();
  // Daily payments: don't match yesterday's or tomorrow's
  Duration window = t.reoccurrence == BudgetReoccurence.daily
      ? Duration(hours: 12)
      : subscriptionWindow;
  if (apart > window) return null;
  double amount = t.amount.abs();
  bool named = _nameMatches(t.name, message.merchant);
  double off = (amount - message.amount).abs();
  // Taxes and exchange rates can move the price a little: then the name
  // has to agree too
  if (off > 0.009 && !(named && off <= message.amount * 0.1)) return null;
  return (named ? 2 : 0) +
      (off <= 0.009 ? 1 : 0) +
      (1 - apart.inMinutes / window.inMinutes);
}

/// smsId -> the subscription payment it's for. Each payment is matched to
/// one message only, so a second, real purchase isn't hidden.
Map<String, Transaction> matchSubscriptions(
    List<ParsedSms> messages, List<Transaction> payments) {
  List<(double, ParsedSms, Transaction)> pairs = [
    for (ParsedSms m in messages)
      for (Transaction t in payments)
        if (subscriptionMatchScore(m, t) case double score) (score, m, t),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  Map<String, Transaction> matched = {};
  Set<String> used = {};
  for (var (_, m, t) in pairs) {
    if (matched.containsKey(m.smsId) || used.contains(t.transactionPk)) {
      continue;
    }
    matched[m.smsId] = t;
    used.add(t.transactionPk);
  }
  return matched;
}

Future<Map<String, Transaction>> findSubscriptionPayments(
    List<ParsedSms> messages) async {
  if (messages.isEmpty) return {};
  List<DateTime> dates = [for (ParsedSms m in messages) m.date]..sort();
  List<Transaction> payments = await (database.select(database.transactions)
        ..where((t) =>
            t.type.isInValues([
              TransactionSpecialType.subscription,
              TransactionSpecialType.repetitive,
            ]) &
            t.dateCreated.isBetweenValues(
                dates.first.subtract(subscriptionWindow),
                dates.last.add(subscriptionWindow))))
      .get();
  return matchSubscriptions(messages, payments);
}
