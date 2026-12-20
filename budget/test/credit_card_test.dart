import 'package:budget/database/tables.dart';
import 'package:budget/struct/creditCard.dart';
import 'package:flutter_test/flutter_test.dart';

TransactionWallet card({int billingDay = 5, int dueDay = 25}) =>
    TransactionWallet(
      walletPk: "card",
      name: "Card",
      dateCreated: DateTime(2026, 1, 1),
      order: 0,
      decimals: 2,
      isCreditCard: true,
      creditLimit: 100000,
      billingDay: billingDay,
      dueDay: dueDay,
    );

Transaction tx(double amount, DateTime date) => Transaction(
      transactionPk: date.toIso8601String() + amount.toString(),
      name: "",
      amount: amount,
      note: "",
      categoryFk: "1",
      walletFk: "card",
      dateCreated: date,
      income: amount > 0,
      paid: true,
      skipPaid: false,
    );

void main() {
  test("statement and due dates", () {
    expect(lastStatementDateFor(5, DateTime(2026, 12, 20)),
        DateTime(2026, 12, 5));
    expect(lastStatementDateFor(25, DateTime(2026, 12, 20)),
        DateTime(2026, 11, 25));
    expect(lastStatementDateFor(31, DateTime(2027, 3, 1)),
        DateTime(2027, 2, 28));
    // Due day after billing day: same month
    expect(dueDateFor(DateTime(2026, 12, 5), 25), DateTime(2026, 12, 25));
    // Due day before billing day: next month
    expect(dueDateFor(DateTime(2026, 11, 25), 15), DateTime(2026, 12, 15));
  });

  test("bill due, then paid by transfer", () {
    DateTime now = DateTime(2026, 12, 20);
    List<Transaction> txs = [
      tx(-3000, DateTime(2026, 11, 20)), // last cycle
      tx(-2000, DateTime(2026, 12, 5, 18)), // on statement day: billed
      tx(-700, DateTime(2026, 12, 10)), // this cycle
    ];
    CreditCardSummaryData d = computeCreditCardSummary(card(), txs, now: now);
    expect(d.statementAmount, 5000);
    expect(d.amountDue, 5000);
    expect(d.cycleSpend, 700);
    expect(d.outstanding, 5700);
    expect(d.availableLimit, 94300);
    expect(d.dueDate, DateTime(2026, 12, 25));
    expect(d.status, CreditCardBillStatus.due);

    txs.add(tx(5000, DateTime(2026, 12, 18))); // bill payment transfer
    d = computeCreditCardSummary(card(), txs, now: now);
    expect(d.amountDue, 0);
    expect(d.status, CreditCardBillStatus.paid);
    expect(d.paidDate, DateTime(2026, 12, 18));
    expect(d.outstanding, 700);
  });
}
