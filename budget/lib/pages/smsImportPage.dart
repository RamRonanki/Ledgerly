import 'package:budget/struct/bankEmail.dart';
import 'dart:io';

import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/main.dart' show navigatorKey;
import 'package:budget/pages/addWalletPage.dart' show createCorrectionTransaction;
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/smartCategoriser.dart';
import 'package:budget/struct/rupeeAccounts.dart';
import 'package:budget/struct/smsParser.dart';
import 'package:budget/struct/subscriptionMatch.dart';
import 'package:budget/struct/titleSuggester.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/categoryIcon.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/framework/popupFramework.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/globalSnackBar.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/selectCategory.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:drift/drift.dart' hide Column, Table;
import 'package:provider/provider.dart';

const MethodChannel _smsChannel = MethodChannel('cashew/sms');

/// How many recent bank SMS to read, and how many transactions to show.
const int smsReadLimit = 250;
const int smsImportLimit = 60;

/// Opens the import page when the app is launched from a bank SMS
/// notification. Call once the navigator is ready.
Future<void> initSmsLaunchHandling(BuildContext context) async {
  if (!Platform.isAndroid) return;
  _smsChannel.setMethodCallHandler((call) async {
    if (call.method == "openSmsImport") {
      pushRoute(navigatorKey.currentContext ?? context, SmsImportPage());
    }
  });
  try {
    String? action =
        await _smsChannel.invokeMethod<String>('consumeLaunchAction');
    if (action == "smsImport") {
      pushRoute(context, SmsImportPage());
      return;
    }
    bool canRead = await _smsChannel.invokeMethod<bool>('canReadSms') ?? false;
    bool hasAll = await _smsChannel.invokeMethod<bool>('hasPermission') ?? false;
    // Reading was allowed before notifications existed: ask once for the
    // "receive SMS" permission so new messages can notify
    if (canRead && !hasAll && appStateSettings["smsAskedReceive"] != true) {
      await updateSettings("smsAskedReceive", true, updateGlobalState: false);
      await _smsChannel.invokeMethod<bool>('requestPermission');
    }
    await checkForNewBankSms();
  } catch (e) {
    print("SMS launch action: " + e.toString());
  }
}

final Set<String> _smsAlreadyAnnounced = {};

/// When the app opens or comes back, offers to add bank SMS from the last
/// 3 days that haven't been added (or skipped) yet.
DateTime? _lastEmailCheck;

Future<void> checkForNewBankSms() async {
  if (!Platform.isAndroid) return;
  try {
    bool canRead = await _smsChannel.invokeMethod<bool>('canReadSms') ?? false;
    BankEmailAccount? mail = await loadBankEmailAccount();
    if (!canRead && mail == null) return;
    Set<String> done = Set<String>.from(
        (appStateSettings["importedSmsIds"] as List?)?.cast<String>() ?? []);
    DateTime since = DateTime.now().subtract(Duration(days: 3));
    List<SmsMessage> messages = canRead ? await readBankSms(limit: 40) : [];
    // Email needs the network: check at most every 10 minutes
    if (mail != null &&
        (_lastEmailCheck == null ||
            DateTime.now().difference(_lastEmailCheck!) > Duration(minutes: 10))) {
      _lastEmailCheck = DateTime.now();
      try {
        messages.addAll(await fetchBankEmails(days: 3, limit: 40, account: mail));
      } catch (e) {
        print("Check bank emails: " + e.toString());
      }
    }
    List<ParsedSms> fresh = [
      for (SmsMessage m in messages)
        if (m.receivedAt.isAfter(since) &&
            !done.contains(m.id) &&
            !_smsAlreadyAnnounced.contains(m.id))
          ...[parseBankSms(m)].whereType<ParsedSms>(),
    ];
    // Subscriptions add themselves: nothing to offer
    Map<String, Transaction> subscriptions =
        await findSubscriptionPayments(fresh);
    fresh.removeWhere((p) => subscriptions.containsKey(p.smsId));
    if (fresh.isEmpty) return;
    _smsAlreadyAnnounced.addAll(fresh.map((p) => p.smsId));
    ParsedSms first = fresh.first;
    openSnackbar(SnackbarMessage(
      title: "sms-new-found".tr(namedArgs: {"count": fresh.length.toString()}),
      description: (first.income ? "+" : "−") +
          "₹" +
          first.amount.toStringAsFixed(first.amount % 1 == 0 ? 0 : 2) +
          " · " +
          first.merchant +
          " · " +
          "sms-tap-to-add".tr(),
      icon: Icons.sms_rounded,
      timeout: Duration(seconds: 8),
      onTap: () {
        BuildContext? c = navigatorKey.currentContext;
        if (c != null) pushRoute(c, SmsImportPage());
      },
    ));
  } catch (e) {
    print("Check for new bank SMS: " + e.toString());
  }
}


Future<List<SmsMessage>> readBankSms({int limit = smsReadLimit}) async {
  if (!Platform.isAndroid) return [];
  List<Map<Object?, Object?>>? rows =
      await _smsChannel.invokeListMethod<Map<Object?, Object?>>('readInbox', {
    'limit': limit,
    'senderContains': appStateSettings["smsSenderFilter"] ?? "HDFC",
  });
  return [
    for (Map<Object?, Object?> r in rows ?? [])
      SmsMessage(
        id: r['id'] as String,
        sender: r['sender'] as String,
        body: r['body'] as String,
        receivedAt: DateTime.fromMillisecondsSinceEpoch(r['date'] as int),
      ),
  ];
}

/// Picks a category, then always offers its subcategories (with + to
/// create one, or None). Returns (null, null) if cancelled.
Future<(TransactionCategory?, TransactionCategory?)> pickCategoryAndSubcategory(
BuildContext context, {
bool? income,
TransactionCategory? current,
TransactionCategory? currentSub,
}) async {
  TransactionCategory? main;
  await openBottomSheet(
    context,
    PopupFramework(
      title: "select-category".tr(),
      child: SelectCategory(
        selectedCategory: current,
        selectedIncome: income,
        setSelectedCategory: (TransactionCategory c) => main = c,
      ),
    ),
  );
  if (main == null) return (null, null);
  // Always offer subcategories, with + to create one on the spot
  TransactionCategory? sub;
  bool none = false;
  dynamic result = await openBottomSheet(
    context,
    PopupFramework(
      title: "select-subcategory".tr(),
      subtitle: "sms-subcategory-hint".tr(namedArgs: {"category": main!.name}),
      child: SelectCategory(
        selectedCategory:
            currentSub?.mainCategoryPk == main!.categoryPk ? currentSub : null,
        setSelectedCategory: (TransactionCategory c) => sub = c,
        mainCategoryPks: [main!.categoryPk],
        selectedIncome: main!.income,
        allowRearrange: false,
        header: [
          LayoutBuilder(builder: (context, constraints) {
            double size = constraints.maxWidth < 70 ? constraints.maxWidth : 66;
            return Column(
              children: [
                Tappable(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: 18,
                  onTap: () {
                    none = true;
                    Navigator.pop(context, false);
                  },
                  child: SizedBox(
                    height: size,
                    width: size,
                    child: Icon(Icons.block_rounded, size: 40),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: TextFont(
                    text: "none".tr(),
                    fontSize: 10,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            );
          }),
        ],
      ),
    ),
  );
  if (result is TransactionCategory) sub = result;
return (main, sub);
}

String smsWalletName({required bool isCard, String? last4}) =>
    (isCard ? "Card" : "Bank") + (last4 == null ? "" : " ••$last4");

/// On a new install set to another region, turns the empty starter account
/// into a rupee account so bank messages can use it.
Future<void> useRupeesForStarterAccount() async {
  TransactionWallet? starter = starterAccountToSwitch(
    await database.getAllWallets(),
    hasTransactions: (await (database.select(database.transactions)..limit(1))
            .get())
        .isNotEmpty,
    hasBudgets: (await database.getAllBudgets()).isNotEmpty,
  );
  if (starter == null) return;
  await database.createOrUpdateWallet(starter.copyWith(currency: Value("inr")));
}

Future<String> createWalletForSms(
  {required bool isCard, String? last4}) async {
  List<TransactionWallet> wallets = await database.getAllWallets();
  String name = smsWalletName(isCard: isCard, last4: last4);
  int rowId = await database.createOrUpdateWallet(
    insert: true,
    TransactionWallet(
      walletPk: "-1",
      name: name,
      colour: null,
      iconName: null,
      dateCreated: DateTime.now(),
      dateTimeModified: null,
      order: wallets.length,
      currency: "inr",
      decimals: 2,
      homePageWidgetDisplay: defaultWalletHomePageWidgetDisplay,
      isCreditCard: isCard,
      billingDay: isCard ? 1 : null,
      dueDay: isCard ? 20 : null,
    ),
  );
  return (await database.getWalletFromRowId(rowId)).walletPk;
}


class _Row {
  _Row(this.sms);
  final ParsedSms sms;
  String title = "";
  bool include = true;

  /// Wallet picked for this row only (SMS without an account number).
  String? walletPk;
  TransactionCategory? category;
  TransactionCategory? subCategory;

  /// Recorded as a transfer (not income or spending)
  bool transfer = false;
  String? transferNote;

  /// For a card bill paid from the bank: the card's wallet
  String? transferToWalletPk;

  /// Set when this looks like a transaction that's already recorded
  String? duplicateOf;

  /// Set while the category is the model's guess, not your choice.
  SmartCategorySuggestion? suggestion;
  bool chosenByYou = false;

  SmartCategoryInput get input => SmartCategoryInput(
        title: title,
        amount: sms.amount,
        income: sms.income,
        date: sms.date,
        payee: sms.merchant,
      );

  /// You typed this title, so nothing may replace it
  bool titledByYou = false;
}

class SmsImportPage extends StatefulWidget {
  const SmsImportPage({super.key});

  @override
  State<SmsImportPage> createState() => _SmsImportPageState();
}

class _SmsImportPageState extends State<SmsImportPage> {
  bool loading = true;
  String? error;
  List<_Row> rows = [];
  int alreadyImported = 0;
  int notTransactions = 0;
  Map<String, String> accountMap = {};

  /// Only the last 3 days, unless you ask for older messages
  bool showOlder = false;
  static const Duration recentWindow = Duration(days: 3);
  int olderHidden = 0;

  @override
  void initState() {
    super.initState();
    accountMap = Map<String, String>.from(
        (appStateSettings["smsAccountMap"] as Map?)?.cast<String, String>() ??
            {});
    Future.delayed(Duration.zero, load);
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      bool granted =
          await _smsChannel.invokeMethod<bool>('requestPermission') ?? false;
      BankEmailAccount? mail = await loadBankEmailAccount();
      if (!granted && mail == null) {
        setState(() {
          loading = false;
          error = "sms-permission-needed".tr();
        });
        return;
      }
      List<SmsMessage> messages = granted ? await readBankSms() : [];
      if (mail != null) {
        try {
          messages.addAll(await fetchBankEmails(
              days: showOlder ? 30 : 3, account: mail));
        } catch (e) {
          openSnackbar(SnackbarMessage(
            title: "email-fetch-failed".tr(),
            description: e.toString(),
            icon: Icons.mail_outline_rounded,
          ));
        }
        messages.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
      }
      Set<String> done = Set<String>.from(
          (appStateSettings["importedSmsIds"] as List?)?.cast<String>() ?? []);
      List<_Row> newRows = [];
      int skipped = 0;
      int ignored = 0;
      int older = 0;
      Map<String, String> payees = {};
      DateTime since = DateTime.now().subtract(recentWindow);
      for (SmsMessage m in messages) {
        if (done.contains(m.id)) {
          skipped++;
          ParsedSms? old = parseBankSms(m);
          if (old != null) payees[payeeLogKeyFor(old)] = old.merchant;
          continue;
        }
        ParsedSms? parsed = parseBankSms(m);
        if (parsed == null) {
          ignored++;
          continue;
        }
        if (!showOlder && parsed.date.isBefore(since)) {
          older++;
          continue;
        }
        if (newRows.length >= smsImportLimit) break;
        newRows.add(_Row(parsed)..title = parsed.merchant);
      }
      await SmartCategoryService.rememberPayees(payees);
      await SmartCategoryService.instance.prepare();
      rows = newRows;
      alreadyImported = skipped;
      olderHidden = older;
      notTransactions = ignored;
      await guessAccounts();
      await analyse();
      await suggestAll();
      setState(() => loading = false);
    } catch (e) {
      setState(() {
        loading = false;
        error = e.toString();
      });
    }
  }

  /// Maps a bank account to your only bank wallet when that's unambiguous.
  Future<void> guessAccounts() async {
    if (rows.isNotEmpty) await useRupeesForStarterAccount();
    List<TransactionWallet> wallets =
        (await database.getAllWallets()).where(holdsRupees).toList();
    bool looksLikeCard(TransactionWallet w) =>
        w.isCreditCard == true || w.name.toLowerCase().contains("card");
    List<TransactionWallet> banks =
        wallets.where((w) => !looksLikeCard(w)).toList();
    for (_Row r in rows) {
      String key = r.sms.accountKey;
      if (accountMap.containsKey(key) &&
          wallets.any((w) => w.walletPk == accountMap[key])) continue;
      accountMap.remove(key);
      // A wallet named after the number ("Card 2002") wins
      TransactionWallet? named = r.sms.last4 == null
          ? null
          : wallets
              .where((w) =>
                  w.name.contains(r.sms.last4!) &&
                  looksLikeCard(w) == r.sms.isCard)
              .firstOrNull;
      if (named != null) {
        accountMap[key] = named.walletPk;
      } else if (!r.sms.isCard && banks.length == 1) {
        accountMap[key] = banks.first.walletPk;
      }
    }
    await saveAccountMap();
  }

  Map<String, String> get payeeNames => Map<String, String>.from(
      (appStateSettings["smsPayeeNames"] as Map?)?.cast<String, String>() ?? {});
  Map<String, String> get alwaysNames => Map<String, String>.from(
      (appStateSettings["smsPayeeAlways"] as Map?)?.cast<String, String>() ??
          {});

  String payeeLogKeyFor(ParsedSms p) =>
      SmartCategoryService.payeeLogKey(p.date, p.income ? p.amount : -p.amount);

  /// Titles from look-alike earlier payments: same payee, similar amount
  /// and time of day. Everything else keeps the bank's payee name.
  Future<void> suggestTitles() async {
    TitleSuggester titles = TitleSuggester(
      examples: [
        ...await SmartCategoryService.instance.titleExamples(),
        for (_Row r in rows)
          if (r.titledByYou)
            TitleExample(
              payee: r.sms.merchant,
              title: r.title,
              amount: r.sms.amount,
              income: r.sms.income,
              date: r.sms.date,
            ),
      ],
      alwaysNames: alwaysNames,
      oldNames: payeeNames,
    );
    for (_Row r in rows) {
      if (r.titledByYou) continue;
      r.title = titles.suggest(
            payee: r.sms.merchant,
            amount: r.sms.amount,
            income: r.sms.income,
            date: r.sms.date,
          ) ??
          r.sms.merchant;
    }
  }

  List<String> get transferPayees =>
      (appStateSettings["smsTransferPayees"] as List?)?.cast<String>() ?? [];

  bool closeInTime(DateTime a, DateTime b, Duration within) =>
      a.difference(b).abs() <= within;

  String timeLabel(DateTime d) =>
      DateFormat.MMMd(context.locale.toString()).add_jm().format(d);

  /// Payee names, duplicates and transfers.
  Future<void> analyse() async {
    Map<String, String> names = payeeNames;
    List<String> transfers = transferPayees;
    await suggestTitles();

    // 1. Duplicates inside this batch: same account, amount and direction
    //    within 3 hours (e.g. a debit SMS and a UPI SMS for one payment).
    for (int i = 0; i < rows.length; i++) {
      for (int j = i + 1; j < rows.length; j++) {
        _Row a = rows[i], b = rows[j];
        if (a.duplicateOf != null || b.duplicateOf != null) continue;
        if (a.sms.accountKey != b.sms.accountKey ||
            a.sms.income != b.sms.income ||
            (a.sms.amount - b.sms.amount).abs() > 0.009 ||
            !closeInTime(a.sms.date, b.sms.date, Duration(hours: 3))) continue;
        // Keep the one with a real payee name
        bool aGeneric = isGenericPayee(a.sms.merchant);
        _Row dup = aGeneric ? a : b;
        _Row keep = aGeneric ? b : a;
        dup.duplicateOf = keep.title + ", " + timeLabel(keep.sms.date);
        dup.include = false;
      }
    }

    // 2. Duplicates of transactions already in Cashew
    for (_Row r in rows) {
      if (r.duplicateOf != null) continue;
      String? walletPk = walletFor(r);
      if (walletPk == null) continue;
      double signed = r.sms.income ? r.sms.amount : -r.sms.amount;
      List<Transaction> existing = await (database.select(database.transactions)
            ..where((t) =>
                t.walletFk.equals(walletPk) &
                t.amount.isBetweenValues(signed - 0.009, signed + 0.009) &
                t.dateCreated.isBetweenValues(
                    r.sms.date.subtract(Duration(hours: 3)),
                    r.sms.date.add(Duration(hours: 3))))
            ..limit(1))
          .get();
      if (existing.isNotEmpty) {
        r.duplicateOf = "sms-already-in-cashew".tr(namedArgs: {
          "title": existing.first.name,
          "date": timeLabel(existing.first.dateCreated),
        });
        r.include = false;
      }
    }

    // Subscriptions and repeating payments, which are added by themselves
    List<_Row> open = rows.where((r) => r.duplicateOf == null).toList();
    Map<String, Transaction> subscriptions =
        await findSubscriptionPayments([for (_Row r in open) r.sms]);
    for (_Row r in open) {
      Transaction? t = subscriptions[r.sms.smsId];
      if (t == null) continue;
      r.duplicateOf = (t.paid ? "sms-subscription-added" : "sms-subscription-due")
          .tr(namedArgs: {
        "title": t.name.trim().isEmpty ? "subscription".tr() : t.name,
        "date": DateFormat.MMMd(context.locale.toString()).format(t.dateCreated),
      });
      r.include = false;
    }

    // 3. Card bills: the bank debit is a transfer to the card, and the
    //    card's "payment received" SMS is the other half of it.
    for (_Row bank in rows.where((r) => r.sms.cardBillPayment && !r.sms.income)) {
      bank.transfer = true;
      _Row? cardSide = rows
          .where((c) =>
              c.sms.isCard &&
              c.sms.income &&
              c.sms.cardBillPayment &&
              (c.sms.amount - bank.sms.amount).abs() < 0.01 &&
              closeInTime(c.sms.date, bank.sms.date, Duration(days: 4)) &&
              (bank.sms.paidCardLast4 == null ||
                  bank.sms.paidCardLast4 == c.sms.last4))
          .firstOrNull;
      String? cardKey = cardSide?.sms.accountKey ??
          (bank.sms.paidCardLast4 == null
              ? null
              : "card:" + bank.sms.paidCardLast4!);
      bank.transferToWalletPk = cardKey == null ? null : accountMap[cardKey];
      bank.transferNote = "sms-card-bill".tr();
      if (cardSide != null) {
        cardSide.transfer = true;
        cardSide.include = false;
        cardSide.transferNote = "sms-card-bill-matched".tr();
      }
    }
    for (_Row r in rows.where((r) => r.sms.cardBillPayment && r.sms.income)) {
      if (r.transferNote == null) {
        r.transfer = true;
        r.transferNote = "sms-card-bill".tr();
      }
    }

    // 4. Payees you've marked as transfers before (yourself, card bills)
    for (_Row r in rows) {
      String? oldName = names[payeeKey(r.sms.merchant)];
      if (!r.transfer &&
          (transfers.contains(titleKey(r.title)) ||
              transfers.contains(titleKey(r.sms.merchant)) ||
              (oldName != null && transfers.contains(titleKey(oldName))))) {
        r.transfer = true;
        r.transferNote = "sms-transfer-remembered".tr();
      }
    }

    // 5. Money passing through: in and straight back out (or out and back
    //    in) for the same amount within 3 hours.
    for (_Row a in rows) {
      if (a.transfer || a.duplicateOf != null) continue;
      _Row? b = rows
          .where((b) =>
              !identical(a, b) &&
              !b.transfer &&
              b.duplicateOf == null &&
              b.sms.income != a.sms.income &&
              b.sms.accountKey == a.sms.accountKey &&
              (b.sms.amount - a.sms.amount).abs() < 0.01 &&
              closeInTime(a.sms.date, b.sms.date, Duration(hours: 3)))
          .firstOrNull;
      if (b == null) continue;
      _Row into = a.sms.income ? a : b;
      _Row out = a.sms.income ? b : a;
      for (_Row r in [a, b]) {
        r.transfer = true;
        r.transferNote = "sms-passed-through".tr(namedArgs: {
          "from": into.title,
          "to": out.title,
        });
      }
    }
  }

  Future<void> toggleTransfer(_Row r) async {
    r.transfer = !r.transfer;
    r.transferNote = null;
    r.include = true;
    List<String> transfers = [...transferPayees];
    String key = titleKey(r.title);
    if (r.transfer && !transfers.contains(key)) transfers.add(key);
    if (!r.transfer) {
      String? oldName = payeeNames[payeeKey(r.sms.merchant)];
      transfers.remove(key);
      transfers.remove(titleKey(r.sms.merchant));
      if (oldName != null) transfers.remove(titleKey(oldName));
    }
    await updateSettings("smsTransferPayees", transfers,
        updateGlobalState: false);
    setState(() {});
  }

  Future<void> saveAccountMap() => updateSettings(
      "smsAccountMap", Map<String, String>.from(accountMap),
      updateGlobalState: false);

  Future<void> suggestAll() async {
    for (_Row r in rows) {
      if (r.chosenByYou) continue;
      SmartCategorySuggestion? s =
          await SmartCategoryService.instance.suggest(r.input);
      r.suggestion = s;
      r.category =
          s == null ? null : await database.getCategoryInstanceOrNull(s.categoryPk);
      r.subCategory = s?.subCategoryPk == null
          ? null
          : await database.getCategoryInstanceOrNull(s!.subCategoryPk!);
    }
  }

  Future<void> chooseCategory(_Row r) async {
    var (TransactionCategory? main, TransactionCategory? sub) =
        await pickCategoryAndSubcategory(context,
            income: r.sms.income, current: r.category, currentSub: r.subCategory);
    if (main == null || !mounted) return;
    r.category = main;
    r.subCategory = sub;
    r.suggestion = null;
    r.chosenByYou = true;
    r.include = true;
    // Teach the model now so the rest of the list improves
    await SmartCategoryService.instance
        .learnNow(r.input, main!.categoryPk, sub?.categoryPk);
    await suggestAll();
    if (mounted) setState(() {});
  }

  Future<void> editTitle(_Row r) async {
    String value = r.title;
    bool everyPayment = false;
    await openBottomSheet(
      context,
      PopupFramework(
        title: "enter-title".tr(),
        child: Column(
          children: [
            TextInput(
              labelText: "title-placeholder".tr(),
              initialValue: r.title,
              autoFocus: true,
              padding: EdgeInsets.zero,
              onChanged: (t) => value = t,
              onSubmitted: (_) => Navigator.pop(context),
            ),
            SizedBox(height: 15),
            Button(
              label: "sms-title-this".tr(),
              onTap: () => Navigator.pop(context),
            ),
            if (!isGenericPayee(r.sms.merchant)) ...[
              SizedBox(height: 10),
              Button(
                label: "sms-title-every"
                    .tr(namedArgs: {"payee": r.sms.merchant}),
                color: Theme.of(context).colorScheme.secondaryContainer,
                textColor: Theme.of(context).colorScheme.onSecondaryContainer,
                onTap: () {
                  everyPayment = true;
                  Navigator.pop(context);
                },
              ),
            ],
          ],
        ),
      ),
    );
    value = value.trim();
    if (value.isEmpty || (value == r.title && !everyPayment)) return;
    r.title = value;
    r.titledByYou = true;
    if (everyPayment) {
      Map<String, String> names = alwaysNames;
      names[payeeKey(r.sms.merchant)] = value;
      await updateSettings("smsPayeeAlways", names, updateGlobalState: false);
    }
    await suggestTitles();
    await suggestAll();
    if (mounted) setState(() {});
  }

  Future<void> chooseWallet(String accountKey, ParsedSms sample,
      {_Row? onlyRow}) async {
    List<TransactionWallet> wallets =
        (await database.getAllWallets()).where(holdsRupees).toList();
    String ending = sample.last4 ?? "????";
    Future<void> pick(String walletPk) async {
      if (onlyRow != null) {
        onlyRow.walletPk = walletPk;
      } else {
        accountMap[accountKey] = walletPk;
        await saveAccountMap();
      }
    }

    await openBottomSheet(
      context,
      PopupFramework(
        title: sample.last4 == null
            ? "sms-choose-wallet".tr()
            : (sample.isCard ? "credit-card".tr() : "account".tr()) +
                " ••" +
                ending,
        child: Column(
          children: [
            for (TransactionWallet w in wallets)
              _PickerRow(
                selected: (onlyRow?.walletPk ?? accountMap[accountKey]) ==
                    w.walletPk,
                icon: w.isCreditCard == true
                    ? Icons.credit_card_rounded
                    : Icons.account_balance_rounded,
                label: w.name,
                onTap: () async {
                  await pick(w.walletPk);
                  Navigator.pop(context);
                },
              ),
            if (sample.last4 != null || wallets.isEmpty)
            _PickerRow(
              selected: false,
              icon: Icons.add_rounded,
              label: "sms-create-wallet".tr(namedArgs: {
                "name":
                    smsWalletName(isCard: sample.isCard, last4: sample.last4)
              }),
              onTap: () async {
                String pk = await createWalletFor(sample);
                await pick(pk);
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<String> createWalletFor(ParsedSms sample) =>
      createWalletForSms(isCard: sample.isCard, last4: sample.last4);

  String? walletFor(_Row r) =>
      r.walletPk ?? (r.sms.last4 == null ? null : accountMap[r.sms.accountKey]);

  List<_Row> get ready => rows
      .where((r) =>
          r.include &&
          (r.transfer || r.category != null) &&
          walletFor(r) != null)
      .toList();

  Future<void> addTransactions() async {
    List<_Row> toAdd = ready;
    await SmartCategoryService.rememberPayees({
      for (_Row r in toAdd)
        if (!r.transfer) payeeLogKeyFor(r.sms): r.sms.merchant,
    });
    for (_Row r in toAdd) {
      if (r.transfer) {
        double signed = r.sms.income ? r.sms.amount : -r.sms.amount;
        TransactionWallet from = await database.getWalletInstance(walletFor(r)!);
        await createCorrectionTransaction(signed, from,
            title: r.title, dateTime: r.sms.date, note: r.transferNote ?? "");
        if (r.transferToWalletPk != null &&
            r.transferToWalletPk != from.walletPk) {
          TransactionWallet to =
              await database.getWalletInstance(r.transferToWalletPk!);
          await createCorrectionTransaction(-signed, to,
              title: r.title, dateTime: r.sms.date, note: r.transferNote ?? "");
        }
        continue;
      }
      await database.createOrUpdateTransaction(
        insert: true,
        Transaction(
          transactionPk: "-1",
          name: r.title,
          amount: r.sms.income ? r.sms.amount : -r.sms.amount,
          note: "",
          categoryFk: r.category!.categoryPk,
          subCategoryFk: r.subCategory?.categoryPk,
          walletFk: walletFor(r)!,
          dateCreated: r.sms.date,
          dateTimeModified: null,
          income: r.sms.income,
          paid: true,
          skipPaid: false,
        ),
      );
    }
    // Remember added ones and the ones you unticked, so they don't come back
    List<String> done =
        (appStateSettings["importedSmsIds"] as List?)?.cast<String>() ?? [];
    done = [
      ...rows
          .where((r) =>
              !r.include ||
              toAdd.contains(r) ||
              r.transferNote == "sms-card-bill-matched".tr())
          .map((r) => r.sms.smsId),
      ...done,
    ].take(1000).toList();
    await updateSettings("importedSmsIds", done, updateGlobalState: false);
    SmartCategoryService.instance.invalidate();
    openSnackbar(SnackbarMessage(
      title: "sms-added".tr(namedArgs: {"count": toAdd.length.toString()}),
      icon: Icons.check_rounded,
    ));
    await load();
  }

  @override
  Widget build(BuildContext context) {
    AllWallets allWallets = Provider.of<AllWallets>(context);
    Map<String, ParsedSms> accounts = {
      for (_Row r in rows)
        if (r.sms.last4 != null) r.sms.accountKey: r.sms,
    };
    int readyCount = ready.length;
    return PageFramework(
      title: "sms-import".tr(),
      dragDownToDismiss: true,
      listWidgets: [
        if (loading)
          Padding(
            padding: const EdgeInsets.all(40),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (error != null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                TextFont(text: error!, maxLines: 6, fontSize: 15),
                SizedBox(height: 15),
                Button(label: "try-again".tr(), onTap: load),
              ],
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
            child: TextFont(
              text: "sms-import-summary".tr(namedArgs: {
                "count": rows.length.toString(),
                "done": alreadyImported.toString(),
                "ignored": notTransactions.toString(),
              }),
              fontSize: 14,
              maxLines: 4,
              textColor: getColor(context, "textLight"),
            ),
          ),
          if (accounts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 20, right: 20, top: 10),
              child: TextFont(
                text: "sms-accounts".tr(),
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          for (MapEntry<String, ParsedSms> a in accounts.entries)
            _PickerRow(
              selected: false,
              icon: a.value.isCard
                  ? Icons.credit_card_rounded
                  : Icons.account_balance_rounded,
              label: (a.value.isCard ? "credit-card".tr() : "account".tr()) +
                  " ••" +
                  (a.value.last4 ?? "????") +
                  "  →  " +
                  (allWallets.indexedByPk[accountMap[a.key]]?.name ??
                      "sms-choose-wallet".tr()),
              warning: allWallets.indexedByPk[accountMap[a.key]] == null,
              onTap: () => chooseWallet(a.key, a.value),
            ),
          SizedBox(height: 10),
          for (_Row r in rows) _buildRow(r, allWallets),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: TextFont(
                text: "sms-nothing-recent".tr(),
                fontSize: 15,
                maxLines: 3,
                textAlign: TextAlign.center,
              ),
            ),
          if (!showOlder && olderHidden > 0)
            Padding(
              padding: const EdgeInsets.only(left: 20, right: 20, top: 10),
              child: Button(
                label: "sms-show-older"
                    .tr(namedArgs: {"count": olderHidden.toString()}),
                color: Theme.of(context).colorScheme.secondaryContainer,
                textColor: Theme.of(context).colorScheme.onSecondaryContainer,
                onTap: () {
                  showOlder = true;
                  load();
                },
              ),
            ),
          SizedBox(height: 15),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Button(
              label: "sms-add-transactions"
                  .tr(namedArgs: {"count": readyCount.toString()}),
              onTap: readyCount == 0 ? () {} : addTransactions,
              color: readyCount == 0
                  ? Theme.of(context).colorScheme.surfaceContainerHighest
                  : null,
            ),
          ),
          SizedBox(height: 30),
        ],
      ],
    );
  }

  Widget _buildRow(_Row r, AllWallets allWallets) {
    String? walletPk = walletFor(r);
    bool mapped = walletPk != null;
    String amount = (r.sms.income ? "+" : "−") +
        convertToMoney(allWallets, r.sms.amount,
            currencyKey: allWallets.indexedByPk[walletPk]?.currency);
    return Opacity(
      opacity: r.include ? 1 : 0.4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        child: Row(
          children: [
            Checkbox(
              value: r.include,
              onChanged: (v) => setState(() => r.include = v ?? false),
            ),
            r.transfer
                ? Tappable(
                    borderRadius: 100,
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    onTap: () => toggleTransfer(r),
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: Icon(Icons.swap_horiz_rounded, size: 20),
                    ),
                  )
                : CategoryIcon(
                    categoryPk: "-1",
                    category: r.category,
                    size: 28,
                    margin: EdgeInsets.zero,
                    onTap: () => chooseCategory(r),
                  ),
            SizedBox(width: 10),
            Expanded(
              child: Tappable(
                borderRadius: 10,
                color: Colors.transparent,
                onTap: () => r.transfer ? toggleTransfer(r) : chooseCategory(r),
                onLongPress: () => editTitle(r),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Tappable(
                              color: Colors.transparent,
                              onTap: () => editTitle(r),
                              child: TextFont(
                                text: r.title,
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                maxLines: 1,
                              ),
                            ),
                          ),
                          TextFont(
                            text: amount,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            textColor: r.sms.income
                                ? getColor(context, "incomeAmount")
                                : getColor(context, "expenseAmount"),
                          ),
                        ],
                      ),
                      TextFont(
                        text: [
                          DateFormat.MMMd(context.locale.toString())
                              .add_jm()
                              .format(r.sms.date),
                          r.transfer
                              ? "sms-transfer".tr() +
                                  (r.transferNote == null
                                      ? ""
                                      : " · " + r.transferNote!)
                              : r.category == null
                              ? "sms-pick-category".tr()
                              : r.category!.name +
                                  (r.subCategory == null
                                      ? ""
                                      : " › " + r.subCategory!.name) +
                                  (r.suggestion != null && !r.chosenByYou
                                      ? " (" +
                                          (r.suggestion!.confidence * 100)
                                              .round()
                                              .toString() +
                                          "%)"
                                      : ""),
                        ].join(" · "),
                        fontSize: 13,
                        maxLines: 2,
                        textColor: r.category == null && !r.transfer
                            ? getColor(context, "expenseAmount")
                            : getColor(context, "textLight"),
                      ),
                      if (r.duplicateOf != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Row(
                            children: [
                              Icon(Icons.content_copy_rounded,
                                  size: 14,
                                  color: getColor(context, "expenseAmount")),
                              SizedBox(width: 4),
                              Expanded(
                                child: TextFont(
                                  text: "sms-possible-duplicate".tr(
                                      namedArgs: {"of": r.duplicateOf!}),
                                  fontSize: 13,
                                  maxLines: 2,
                                  textColor: getColor(context, "expenseAmount"),
                                ),
                              ),
                            ],
                          ),
                        ),
                      SizedBox(height: 3),
                      Tappable(
                        borderRadius: 8,
                        color: Colors.transparent,
                        onTap: () =>
                            chooseWallet(r.sms.accountKey, r.sms, onlyRow: r),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              r.sms.isCard
                                  ? Icons.credit_card_rounded
                                  : Icons.account_balance_rounded,
                              size: 15,
                              color: mapped
                                  ? getColor(context, "textLight")
                                  : getColor(context, "expenseAmount"),
                            ),
                            SizedBox(width: 4),
                            TextFont(
                              text: (mapped
                                      ? allWallets.indexedByPk[walletPk]?.name ??
                                          ""
                                      : "sms-choose-wallet".tr()) +
                                  (r.sms.last4 == null
                                      ? ""
                                      : "  ••" + r.sms.last4!),
                              fontSize: 13,
                              textColor: mapped
                                  ? getColor(context, "textLight")
                                  : getColor(context, "expenseAmount"),
                            ),
                            Icon(Icons.arrow_drop_down_rounded,
                                size: 18,
                                color: getColor(context, "textLight")),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: "sms-transfer".tr(),
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.swap_horiz_rounded,
                color: r.transfer
                    ? Theme.of(context).colorScheme.primary
                    : getColor(context, "textLight").withValues(alpha: 0.5),
              ),
              onPressed: () => toggleTransfer(r),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
    this.warning = false,
  });
  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 3),
      child: Tappable(
        borderRadius: 12,
        color: selected
            ? Theme.of(context).colorScheme.secondaryContainer
            : Colors.transparent,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Icon(icon,
                  color: warning
                      ? getColor(context, "expenseAmount")
                      : Theme.of(context).colorScheme.primary),
              SizedBox(width: 12),
              Expanded(
                child: TextFont(text: label, fontSize: 15, maxLines: 2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
