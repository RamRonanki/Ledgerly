import 'dart:io';

import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/smartCategoriser.dart';
import 'package:budget/struct/smsParser.dart';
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
import 'package:provider/provider.dart';

const MethodChannel _smsChannel = MethodChannel('cashew/sms');

/// How many recent bank SMS to read, and how many transactions to show.
const int smsReadLimit = 250;
const int smsImportLimit = 60;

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

class _Row {
  _Row(this.sms);
  final ParsedSms sms;
  String title = "";
  bool include = true;
  TransactionCategory? category;
  TransactionCategory? subCategory;

  /// Set while the category is the model's guess, not your choice.
  SmartCategorySuggestion? suggestion;
  bool chosenByYou = false;

  SmartCategoryInput get input => SmartCategoryInput(
        title: title,
        amount: sms.amount,
        income: sms.income,
        date: sms.date,
      );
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
      if (!granted) {
        setState(() {
          loading = false;
          error = "sms-permission-needed".tr();
        });
        return;
      }
      List<SmsMessage> messages = await readBankSms();
      Set<String> done = Set<String>.from(
          (appStateSettings["importedSmsIds"] as List?)?.cast<String>() ?? []);
      List<_Row> newRows = [];
      int skipped = 0;
      int ignored = 0;
      for (SmsMessage m in messages) {
        if (done.contains(m.id)) {
          skipped++;
          continue;
        }
        ParsedSms? parsed = parseBankSms(m);
        if (parsed == null) {
          ignored++;
          continue;
        }
        if (newRows.length >= smsImportLimit) break;
        newRows.add(_Row(parsed)..title = parsed.merchant);
      }
      await SmartCategoryService.instance.prepare();
      rows = newRows;
      alreadyImported = skipped;
      notTransactions = ignored;
      await guessAccounts();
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
    List<TransactionWallet> wallets = await database.getAllWallets();
    bool looksLikeCard(TransactionWallet w) =>
        w.isCreditCard == true || w.name.toLowerCase().contains("card");
    List<TransactionWallet> banks =
        wallets.where((w) => !looksLikeCard(w)).toList();
    for (_Row r in rows) {
      String key = r.sms.accountKey;
      if (accountMap.containsKey(key) &&
          wallets.any((w) => w.walletPk == accountMap[key])) continue;
      accountMap.remove(key);
      // A wallet named after the number ("Card 9724") wins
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
    await openBottomSheet(
      context,
      PopupFramework(
        title: "select-category".tr(),
        child: SelectCategory(
          selectedCategory: r.category,
          selectedIncome: r.sms.income,
          setSelectedCategory: (TransactionCategory c) async {
            r.category = c;
            r.subCategory = null;
            r.suggestion = null;
            r.chosenByYou = true;
            r.include = true;
            // Teach the model now so the rest of the list improves
            await SmartCategoryService.instance
                .learnNow(r.input, c.categoryPk, null);
            await suggestAll();
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  Future<void> editTitle(_Row r) async {
    String value = r.title;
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
              label: "set-title".tr(),
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
    if (value.trim().isEmpty || value == r.title) return;
    // Rename every row from the same sender, since they're the same payee
    String old = r.title;
    for (_Row other in rows) {
      if (other.title == old) other.title = value.trim();
    }
    await suggestAll();
    if (mounted) setState(() {});
  }

  Future<void> chooseWallet(String accountKey, ParsedSms sample) async {
    List<TransactionWallet> wallets = await database.getAllWallets();
    String ending = sample.last4 ?? "????";
    await openBottomSheet(
      context,
      PopupFramework(
        title: (sample.isCard ? "credit-card".tr() : "account".tr()) +
            " ••" +
            ending,
        child: Column(
          children: [
            for (TransactionWallet w in wallets)
              _PickerRow(
                selected: accountMap[accountKey] == w.walletPk,
                icon: w.isCreditCard == true
                    ? Icons.credit_card_rounded
                    : Icons.account_balance_rounded,
                label: w.name,
                onTap: () async {
                  accountMap[accountKey] = w.walletPk;
                  await saveAccountMap();
                  Navigator.pop(context);
                },
              ),
            _PickerRow(
              selected: false,
              icon: Icons.add_rounded,
              label: "sms-create-wallet".tr(namedArgs: {
                "name": (sample.isCard ? "HDFC Card ••" : "HDFC ••") + ending
              }),
              onTap: () async {
                String pk = await createWalletFor(sample);
                accountMap[accountKey] = pk;
                await saveAccountMap();
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<String> createWalletFor(ParsedSms sample) async {
    List<TransactionWallet> wallets = await database.getAllWallets();
    TransactionWallet base = wallets.firstWhere(
        (w) => w.walletPk == appStateSettings["selectedWalletPk"],
        orElse: () => wallets.first);
    String name =
        (sample.isCard ? "HDFC Card ••" : "HDFC ••") + (sample.last4 ?? "");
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
        currency: base.currency,
        decimals: base.decimals,
        homePageWidgetDisplay: defaultWalletHomePageWidgetDisplay,
        isCreditCard: sample.isCard,
        billingDay: sample.isCard ? 1 : null,
        dueDay: sample.isCard ? 20 : null,
      ),
    );
    return (await database.getWalletFromRowId(rowId)).walletPk;
  }

  List<_Row> get ready => rows
      .where((r) =>
          r.include &&
          r.category != null &&
          accountMap.containsKey(r.sms.accountKey))
      .toList();

  Future<void> addTransactions() async {
    List<_Row> toAdd = ready;
    for (_Row r in toAdd) {
      await database.createOrUpdateTransaction(
        insert: true,
        Transaction(
          transactionPk: "-1",
          name: r.title,
          amount: r.sms.income ? r.sms.amount : -r.sms.amount,
          note: "",
          categoryFk: r.category!.categoryPk,
          subCategoryFk: r.subCategory?.categoryPk,
          walletFk: accountMap[r.sms.accountKey]!,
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
          .where((r) => !r.include || toAdd.contains(r))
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
      for (_Row r in rows) r.sms.accountKey: r.sms,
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
    bool mapped = accountMap.containsKey(r.sms.accountKey);
    String amount = (r.sms.income ? "+" : "−") +
        convertToMoney(allWallets, r.sms.amount,
            currencyKey:
                allWallets.indexedByPk[accountMap[r.sms.accountKey]]?.currency);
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
            CategoryIcon(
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
                onTap: () => chooseCategory(r),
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
                          (r.sms.isCard ? "Card ••" : "A/c ••") +
                              (r.sms.last4 ?? "?"),
                          r.category == null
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
                          if (!mapped) "sms-choose-wallet".tr(),
                        ].join(" · "),
                        fontSize: 13,
                        maxLines: 2,
                        textColor: r.category == null || !mapped
                            ? getColor(context, "expenseAmount")
                            : getColor(context, "textLight"),
                      ),
                    ],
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
