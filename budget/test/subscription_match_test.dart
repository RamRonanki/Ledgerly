import 'package:budget/database/tables.dart';
import 'package:budget/struct/smsParser.dart';
import 'package:budget/struct/subscriptionMatch.dart';
import 'package:flutter_test/flutter_test.dart';

ParsedSms sms(String id, double amount, DateTime date,
        {String payee = "Google Play - App Pu"}) =>
    ParsedSms(
      smsId: id,
      amount: amount,
      income: false,
      merchant: payee,
      last4: "2002",
      isCard: true,
      date: date,
      body: "",
    );

Transaction sub(String pk, String name, double amount, DateTime date,
        {TransactionSpecialType? type = TransactionSpecialType.subscription,
        bool paid = true,
        bool skipped = false,
        BudgetReoccurence every = BudgetReoccurence.monthly}) =>
    Transaction(
      transactionPk: pk,
      name: name,
      amount: -amount,
      note: "",
      categoryFk: "1",
      walletFk: "another-account",
      dateCreated: date,
      income: false,
      paid: paid,
      skipPaid: skipped,
      type: type,
      reoccurrence: every,
      periodLength: 1,
    );

void main() {
  DateTime due = DateTime(2026, 12, 28);

  test("bank message for a subscription is matched across days and accounts",
      () {
    var m = matchSubscriptions([sms("a", 99, DateTime(2026, 12, 29, 10))],
        [sub("s", "YouTube", 99, due)]);
    expect(m["a"]?.transactionPk, "s");
  });

  test("charged before the due date: matches the upcoming payment", () {
    var m = matchSubscriptions([sms("a", 99, DateTime(2026, 12, 27, 9))],
        [sub("s", "YouTube", 99, due, paid: false)]);
    expect(m["a"]?.transactionPk, "s");
  });

  test("another amount, a far date, a skipped or a normal payment don't match",
      () {
    List<ParsedSms> one = [sms("a", 99, due)];
    expect(matchSubscriptions(one, [sub("s", "YouTube", 149, due)]), isEmpty);
    expect(
        matchSubscriptions(
            one, [sub("s", "YouTube", 99, DateTime(2026, 12, 20))]),
        isEmpty);
    expect(matchSubscriptions(one, [sub("s", "YouTube", 99, due, skipped: true)]),
        isEmpty);
    expect(matchSubscriptions(one, [sub("s", "YouTube", 99, due, type: null)]),
        isEmpty);
  });

  test("a slightly different price needs the same name", () {
    List<ParsedSms> one = [sms("a", 104, due, payee: "NETFLIX COM")];
    expect(matchSubscriptions(one, [sub("s", "Netflix", 99, due)]), isNotEmpty);
    expect(matchSubscriptions(one, [sub("s", "Spotify", 99, due)]), isEmpty);
  });

  test("one subscription hides only one message, the best match", () {
    var m = matchSubscriptions([
      sms("milk", 99, DateTime(2026, 12, 28, 8), payee: "Dairy"),
      sms("sub", 99, DateTime(2026, 12, 29, 8), payee: "Netflix com"),
    ], [
      sub("s", "Netflix", 99, due)
    ]);
    expect(m.keys, ["sub"]);
  });

  test("daily payments match the right day", () {
    var m = matchSubscriptions([
      sms("a", 34, DateTime(2026, 12, 28, 8))
    ], [
      sub("y", "Milk", 34, DateTime(2026, 12, 27, 8),
          every: BudgetReoccurence.daily),
      sub("t", "Milk", 34, DateTime(2026, 12, 28, 7),
          every: BudgetReoccurence.daily),
    ]);
    expect(m["a"]?.transactionPk, "t");
  });
}
