import 'dart:math';

import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/addWalletPage.dart';
import 'package:budget/pages/editWalletsPage.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/notificationsGlobal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Returns the date with [day] in the given month, clamped to the month's
/// length (a billing day of 31 becomes 30 Nov, 28/29 Feb, ...).
DateTime _dayInMonth(int year, int month, int day) {
  int lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, min(day, lastDay));
}

enum CreditCardBillStatus { noBill, paid, due, overdue }

class CreditCardSummaryData {
  CreditCardSummaryData({
    required this.lastStatementDate,
    required this.nextStatementDate,
    required this.dueDate,
    required this.statementAmount,
    required this.paidSinceStatement,
    required this.paidDate,
    required this.cycleSpend,
    required this.outstanding,
    required this.creditLimit,
    required this.now,
  });

  /// The moment this summary was computed for.
  final DateTime now;

  /// Most recent statement (billing) date on or before today.
  final DateTime lastStatementDate;
  final DateTime nextStatementDate;

  /// When the bill from [lastStatementDate] has to be paid.
  final DateTime dueDate;

  /// What the card owed on the statement date (positive = money owed).
  final double statementAmount;

  /// Payments and refunds credited to the card since the statement date.
  final double paidSinceStatement;

  /// Date the bill was fully paid, if it has been.
  final DateTime? paidDate;

  /// Spending in the current (not yet billed) cycle.
  final double cycleSpend;

  /// Total currently owed on the card (positive = money owed).
  final double outstanding;
  final double? creditLimit;

  double get amountDue => max(0, statementAmount - paidSinceStatement);

  double? get availableLimit =>
      creditLimit == null ? null : max(0, creditLimit! - outstanding);

  CreditCardBillStatus get status {
    if (statementAmount <= 0.005) return CreditCardBillStatus.noBill;
    if (amountDue <= 0.005) return CreditCardBillStatus.paid;
    DateTime today = now;
    DateTime todayStart = DateTime(today.year, today.month, today.day);
    if (todayStart.isAfter(dueDate)) return CreditCardBillStatus.overdue;
    return CreditCardBillStatus.due;
  }

  int get daysUntilDue {
    DateTime today = now;
    DateTime todayStart = DateTime(today.year, today.month, today.day);
    return dueDate.difference(todayStart).inDays;
  }
}

/// Statement date on or before [now] for the given billing day.
DateTime lastStatementDateFor(int billingDay, DateTime now) {
  DateTime thisMonth = _dayInMonth(now.year, now.month, billingDay);
  DateTime todayStart = DateTime(now.year, now.month, now.day);
  if (!thisMonth.isAfter(todayStart)) return thisMonth;
  return _dayInMonth(now.year, now.month - 1, billingDay);
}

/// First date after [statementDate] that falls on [dueDay].
DateTime dueDateFor(DateTime statementDate, int dueDay) {
  DateTime sameMonth =
      _dayInMonth(statementDate.year, statementDate.month, dueDay);
  if (sameMonth.isAfter(statementDate)) return sameMonth;
  return _dayInMonth(statementDate.year, statementDate.month + 1, dueDay);
}

CreditCardSummaryData computeCreditCardSummary(
    TransactionWallet wallet, List<Transaction> transactions,
    {DateTime? now}) {
  now ??= DateTime.now();
  int billingDay = wallet.billingDay ?? 1;
  int dueDay = wallet.dueDay ?? 20;

  DateTime lastStatement = lastStatementDateFor(billingDay, now);
  // Statement covers everything up to the end of the statement day.
  DateTime statementCutoff = lastStatement.add(Duration(days: 1));
  DateTime nextStatement = _dayInMonth(
      lastStatement.year, lastStatement.month + 1, billingDay);
  DateTime dueDate = dueDateFor(lastStatement, dueDay);

  double balanceAtStatement = 0;
  double balanceNow = 0;
  double cycleSpend = 0;
  List<Transaction> creditsAfterStatement = [];

  for (Transaction t in transactions) {
    if (t.paid != true) continue;
    balanceNow += t.amount;
    if (t.dateCreated.isBefore(statementCutoff)) {
      balanceAtStatement += t.amount;
    } else {
      if (t.amount < 0) {
        cycleSpend += -t.amount;
      } else {
        creditsAfterStatement.add(t);
      }
    }
  }

  // A negative balance means the card owes money.
  double statementAmount = max(0, -balanceAtStatement);
  creditsAfterStatement.sort((a, b) => a.dateCreated.compareTo(b.dateCreated));
  double paid = 0;
  DateTime? paidDate;
  for (Transaction t in creditsAfterStatement) {
    paid += t.amount;
    if (paidDate == null &&
        statementAmount > 0 &&
        paid >= statementAmount - 0.005) {
      paidDate = t.dateCreated;
    }
  }

  return CreditCardSummaryData(
    lastStatementDate: lastStatement,
    nextStatementDate: nextStatement,
    dueDate: dueDate,
    statementAmount: statementAmount,
    paidSinceStatement: paid,
    paidDate: paidDate,
    cycleSpend: cycleSpend,
    outstanding: max(0, -balanceNow),
    creditLimit: wallet.creditLimit,
    now: now,
  );
}

Stream<List<Transaction>> watchWalletTransactions(String walletPk) {
  return (database.select(database.transactions)
        ..where((t) => t.walletFk.equals(walletPk)))
      .watch();
}

Future<List<Transaction>> getWalletTransactions(String walletPk) {
  return (database.select(database.transactions)
        ..where((t) => t.walletFk.equals(walletPk)))
      .get();
}

/// Opens the transfer sheet pre-filled to pay the card's bill from a bank
/// account. The transfer is what marks the bill as paid.
Future<void> openPayCreditCardBill(BuildContext context,
    {required TransactionWallet card, required double amountDue}) async {
  AllWallets allWallets = Provider.of<AllWallets>(context, listen: false);
  TransactionWallet? payFrom;
  for (TransactionWallet w in allWallets.list) {
    if (w.walletPk != card.walletPk && w.isCreditCard != true) {
      payFrom = w;
      break;
    }
  }
  if (payFrom == null) {
    payFrom = await selectWalletPopup(
      context,
      removeWalletPk: card.walletPk,
      subtitle: "pay-bill-from".tr(),
    );
  }
  if (payFrom == null) return;
  openBottomSheet(
    context,
    fullSnap: true,
    TransferBalancePopup(
      wallet: payFrom,
      initialWalletTo: card,
      initialAmount: amountDue,
      initialTitle: card.name + " " + "credit-card-bill-payment".tr(),
    ),
  );
}

class CreditCardSummary extends StatelessWidget {
  const CreditCardSummary({required this.wallet, super.key});
  final TransactionWallet wallet;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Transaction>>(
      stream: watchWalletTransactions(wallet.walletPk),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return SizedBox.shrink();
        CreditCardSummaryData data =
            computeCreditCardSummary(wallet, snapshot.data!);
        return _CreditCardSummaryCard(wallet: wallet, data: data);
      },
    );
  }
}

class _CreditCardSummaryCard extends StatelessWidget {
  const _CreditCardSummaryCard({required this.wallet, required this.data});
  final TransactionWallet wallet;
  final CreditCardSummaryData data;

  String money(BuildContext context, double amount) => convertToMoney(
        Provider.of<AllWallets>(context),
        amount,
        currencyKey: wallet.currency,
        decimals: wallet.decimals,
      );

  String date(BuildContext context, DateTime d) =>
      DateFormat.MMMd(context.locale.toString()).format(d);

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    Color statusColor;
    String statusText;
    switch (data.status) {
      case CreditCardBillStatus.noBill:
        statusColor = colors.onSecondaryContainer;
        statusText = "no-bill-due".tr();
        break;
      case CreditCardBillStatus.paid:
        statusColor = getColor(context, "incomeAmount");
        statusText = "bill-paid-on".tr(namedArgs: {
          "date": data.paidDate == null ? "" : date(context, data.paidDate!)
        });
        break;
      case CreditCardBillStatus.overdue:
        statusColor = getColor(context, "expenseAmount");
        statusText = "bill-overdue-since"
            .tr(namedArgs: {"date": date(context, data.dueDate)});
        break;
      case CreditCardBillStatus.due:
        statusColor = data.daysUntilDue <= 3
            ? getColor(context, "expenseAmount")
            : colors.onSecondaryContainer;
        statusText = data.daysUntilDue == 0
            ? "bill-due-today".tr()
            : "bill-due-in-days".tr(namedArgs: {
                "days": data.daysUntilDue.toString(),
                "date": date(context, data.dueDate),
              });
        break;
    }

    Widget row(String label, String value, {Color? valueColor}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: TextFont(
                  text: label,
                  fontSize: 15,
                  textColor: colors.onSecondaryContainer.withOpacity(0.75),
                ),
              ),
              SizedBox(width: 10),
              TextFont(
                text: value,
                fontSize: 15,
                fontWeight: FontWeight.bold,
                textColor: valueColor ?? colors.onSecondaryContainer,
              ),
            ],
          ),
        );

    return Padding(
      padding: const EdgeInsets.only(left: 13, right: 13, bottom: 13),
      child: Container(
        decoration: BoxDecoration(
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(18),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  appStateSettings["outlinedIcons"]
                      ? Icons.credit_card_outlined
                      : Icons.credit_card_rounded,
                  color: colors.onSecondaryContainer,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: TextFont(
                    text: statusText,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    textColor: statusColor,
                    maxLines: 2,
                  ),
                ),
              ],
            ),
            SizedBox(height: 10),
            if (data.statementAmount > 0.005) ...[
              row(
                "statement-amount".tr(namedArgs: {
                  "date": date(context, data.lastStatementDate),
                }),
                money(context, data.statementAmount),
              ),
              row(
                "amount-due".tr(),
                money(context, data.amountDue),
                valueColor: data.amountDue > 0.005 ? statusColor : null,
              ),
              row("payment-due-date".tr(), date(context, data.dueDate)),
            ],
            row(
              "spent-this-cycle".tr(namedArgs: {
                "date": date(context, data.nextStatementDate),
              }),
              money(context, data.cycleSpend),
            ),
            row("total-outstanding".tr(), money(context, data.outstanding)),
            if (data.availableLimit != null)
              row(
                "available-limit".tr(),
                money(context, data.availableLimit!) +
                    " / " +
                    money(context, data.creditLimit!),
              ),
            if (data.amountDue > 0.005) ...[
              SizedBox(height: 10),
              Button(
                expandedLayout: true,
                label: "pay-bill".tr() + " " + money(context, data.amountDue),
                icon: appStateSettings["outlinedIcons"]
                    ? Icons.payments_outlined
                    : Icons.payments_rounded,
                onTap: () => openPayCreditCardBill(
                  context,
                  card: wallet,
                  amountDue: data.amountDue,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

const int _creditCardNotificationIdStart = 500;
const int _creditCardNotificationIdEnd = 599;

/// Schedules a reminder 3 days before, and on, each credit card's due date
/// while its bill is unpaid. Safe to call repeatedly: it clears old ones first.
Future<void> scheduleCreditCardNotifications() async {
  if (kIsWeb) return;
  for (int id = _creditCardNotificationIdStart;
      id <= _creditCardNotificationIdEnd;
      id++) {
    await flutterLocalNotificationsPlugin.cancel(id: id);
  }
  if (appStateSettings["notifications"] == false) return;

  NotificationDetails details = NotificationDetails(
    android: AndroidNotificationDetails(
      'creditCardBills',
      'Credit Card Bills',
      importance: Importance.max,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(threadIdentifier: 'creditCardBills'),
  );

  int id = _creditCardNotificationIdStart;
  List<TransactionWallet> wallets = await database.getAllWallets();
  for (TransactionWallet wallet in wallets) {
    if (wallet.isCreditCard != true) continue;
    CreditCardSummaryData data = computeCreditCardSummary(
        wallet, await getWalletTransactions(wallet.walletPk));
    if (data.amountDue <= 0.005) continue;
    String amount = data.amountDue.toStringAsFixed(wallet.decimals);
    for (int daysBefore in [3, 0]) {
      DateTime day = data.dueDate.subtract(Duration(days: daysBefore));
      tz.TZDateTime when =
          tz.TZDateTime(tz.local, day.year, day.month, day.day, 10);
      if (when.isBefore(tz.TZDateTime.now(tz.local))) continue;
      if (id > _creditCardNotificationIdEnd) return;
      await flutterLocalNotificationsPlugin.zonedSchedule(
        id: id++,
        title: "credit-card-bill-reminder-title"
            .tr(namedArgs: {"card": wallet.name}),
        body: (daysBefore == 0
                ? "credit-card-bill-reminder-today"
                : "credit-card-bill-reminder-soon")
            .tr(namedArgs: {
          "amount": amount + " " + (wallet.currency ?? "").toUpperCase(),
          "days": daysBefore.toString(),
        }),
        scheduledDate: when,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }
}