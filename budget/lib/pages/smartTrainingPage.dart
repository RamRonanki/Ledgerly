import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/pages/smsImportPage.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/rupeeAccounts.dart';
import 'package:budget/struct/smartCategoriser.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/categoryIcon.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/framework/popupFramework.dart';
import 'package:budget/widgets/globalSnackBar.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// One place to teach and check the smart categoriser: your own rules,
/// which accounts and cards SMS map to, bank senders, payee names.
class SmartTrainingPage extends StatefulWidget {
  const SmartTrainingPage({super.key});

  @override
  State<SmartTrainingPage> createState() => _SmartTrainingPageState();
}

class _SmartTrainingPageState extends State<SmartTrainingPage> {
  int? learned;
  Map<String, TransactionCategory> categories = {};
  Map<String, TransactionWallet> wallets = {};

  String tryTitle = "";
  bool tryIncome = false;
  SmartCategorySuggestion? trySuggestion;

  Map<String, String> settingMap(String key) => Map<String, String>.from(
      (appStateSettings[key] as Map?)?.cast<String, String>() ?? {});
  List<String> settingList(String key) =>
      List<String>.from((appStateSettings[key] as List?)?.cast<String>() ?? []);

  Map<String, String> get rules => settingMap("smartCategoryRules");
  Map<String, String> get accountMap => settingMap("smsAccountMap");
  Map<String, String> get payeeNames => settingMap("smsPayeeNames");
  Map<String, String> get alwaysNames => settingMap("smsPayeeAlways");
  List<String> get transferPayees => settingList("smsTransferPayees");

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration.zero, reload);
  }

  Future<void> reload({bool retrain = true}) async {
    if (retrain) learned = await SmartCategoryService.instance.retrain();
    categories = {
      for (TransactionCategory c
          in await database.getAllCategories(includeSubCategories: true))
        c.categoryPk: c
    };
    wallets = {
      for (TransactionWallet w in await database.getAllWallets()) w.walletPk: w
    };
    await runTry();
    if (mounted) setState(() {});
  }

  Future<void> save(String key, dynamic value) async {
    await updateSettings(key, value, updateGlobalState: false);
    SmartCategoryService.instance.invalidate();
    await reload(retrain: key == "smartCategoryRules");
  }

  String labelName(String label) {
    List<String> parts = label.split("|");
    String main = categories[parts[0]]?.name ?? "sms-deleted-category".tr();
    if (parts.length > 1 && categories[parts[1]] != null) {
      main += " › " + categories[parts[1]]!.name;
    }
    return main;
  }

  String sourceName(SmartSuggestionSource s) => switch (s) {
        SmartSuggestionSource.yourRule => "train-source-rule".tr(),
        SmartSuggestionSource.titleMemory => "train-source-memory".tr(),
        SmartSuggestionSource.learnedModel => "train-source-model".tr(),
        SmartSuggestionSource.keywordRule => "train-source-keywords".tr(),
      };

  Future<void> runTry() async {
    if (tryTitle.trim().length < 2) {
      trySuggestion = null;
      return;
    }
    trySuggestion = await SmartCategoryService.instance.explain(
      SmartCategoryInput(
        title: tryTitle,
        amount: null,
        income: tryIncome,
        date: DateTime.now(),
      ),
    );
  }

  Future<String?> askText(String title, String label,
      {String initial = "", TextInputType? keyboardType}) async {
    String value = initial;
    bool submitted = false;
    await openBottomSheet(
      context,
      PopupFramework(
        title: title,
        child: Column(
          children: [
            TextInput(
              labelText: label,
              initialValue: initial,
              autoFocus: true,
              keyboardType: keyboardType,
              padding: EdgeInsets.zero,
              onChanged: (t) => value = t,
              onSubmitted: (_) {
                submitted = true;
                Navigator.pop(context);
              },
            ),
            SizedBox(height: 15),
            Button(
              label: "train-next".tr(),
              onTap: () {
                submitted = true;
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
    if (!submitted || value.trim().isEmpty) return null;
    return value.trim();
  }

  Future<void> addRule({String? keyword, bool? income}) async {
    keyword ??= await askText("train-add-rule".tr(), "train-rule-keyword".tr());
    if (keyword == null || !mounted) return;
    var (TransactionCategory? main, TransactionCategory? sub) =
        await pickCategoryAndSubcategory(context, income: income);
    if (main == null) return;
    Map<String, String> r = rules;
    r[keyword] = sub == null ? main.categoryPk : "${main.categoryPk}|${sub.categoryPk}";
    await save("smartCategoryRules", r);
    openSnackbar(SnackbarMessage(
      title: "train-rule-saved".tr(namedArgs: {
        "keyword": keyword,
        "category": labelName(r[keyword]!),
      }),
      icon: Icons.school_rounded,
    ));
  }

  Future<String?> pickWallet({required bool isCard, String? last4}) async {
    String? picked;
    await openBottomSheet(
      context,
      PopupFramework(
        title: "sms-choose-wallet".tr(),
        child: Column(
          children: [
            for (TransactionWallet w in wallets.values.where(holdsRupees))
              _Line(
                icon: w.isCreditCard == true
                    ? Icons.credit_card_rounded
                    : Icons.account_balance_rounded,
                text: w.name,
                onTap: () {
                  picked = w.walletPk;
                  Navigator.pop(context);
                },
              ),
            if (last4 != null)
              _Line(
                icon: Icons.add_rounded,
                text: "sms-create-wallet".tr(namedArgs: {
                  "name": (isCard ? "Card ••" : "Bank ••") + last4
                }),
                onTap: () async {
                  picked = await createWalletForSms(isCard: isCard, last4: last4);
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
    return picked;
  }

  Future<void> addAccount() async {
    bool? isCard;
    await openBottomSheet(
      context,
      PopupFramework(
        title: "train-add-account".tr(),
        child: Column(
          children: [
            _Line(
              icon: Icons.account_balance_rounded,
              text: "account".tr(),
              onTap: () {
                isCard = false;
                Navigator.pop(context);
              },
            ),
            _Line(
              icon: Icons.credit_card_rounded,
              text: "credit-card".tr(),
              onTap: () {
                isCard = true;
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
    if (isCard == null || !mounted) return;
    String? digits = await askText(
        "train-last-4".tr(), "train-last-4-label".tr(),
        keyboardType: TextInputType.number);
    if (digits == null) return;
    if (!RegExp(r'^\d{4}$').hasMatch(digits)) {
      openSnackbar(SnackbarMessage(
          title: "train-last-4-invalid".tr(), icon: Icons.error_rounded));
      return;
    }
    String? walletPk = await pickWallet(isCard: isCard!, last4: digits);
    if (walletPk == null) return;
    Map<String, String> m = accountMap;
    m[(isCard! ? "card:" : "acct:") + digits] = walletPk;
    await save("smsAccountMap", m);
  }

  Widget header(String text, {String? description}) => Padding(
        padding: const EdgeInsets.only(left: 20, right: 20, top: 22, bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFont(text: text, fontSize: 18, fontWeight: FontWeight.bold),
            if (description != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: TextFont(
                  text: description,
                  fontSize: 13,
                  maxLines: 4,
                  textColor: getColor(context, "textLight"),
                ),
              ),
          ],
        ),
      );

  Widget categoryIconFor(String label) {
    List<String> parts = label.split("|");
    return CategoryIcon(
      categoryPk: "-1",
      category: categories[parts.length > 1 ? parts[1] : parts[0]] ??
          categories[parts[0]],
      size: 25,
      margin: EdgeInsets.zero,
    );
  }

  @override
  Widget build(BuildContext context) {
    Map<String, String> r = rules;
    Map<String, String> accounts = Map.of(accountMap)..remove("acct:????");
    Map<String, String> names = {...payeeNames, ...alwaysNames};
    List<String> transfers = transferPayees;
    return PageFramework(
      title: "train-categories".tr(),
      dragDownToDismiss: true,
      listWidgets: [
        // Status
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
          child: Row(
            children: [
              Expanded(
                child: TextFont(
                  text: learned == null
                      ? "train-loading".tr()
                      : "train-status".tr(namedArgs: {
                          "count": learned.toString(),
                          "rules": r.length.toString(),
                          "accounts": accounts.length.toString(),
                        }),
                  fontSize: 14,
                  maxLines: 3,
                  textColor: getColor(context, "textLight"),
                ),
              ),
              TextButton.icon(
                onPressed: () async {
                  setState(() => learned = null);
                  await reload();
                  openSnackbar(SnackbarMessage(
                    title: "train-retrained"
                        .tr(namedArgs: {"count": learned.toString()}),
                    icon: Icons.school_rounded,
                  ));
                },
                icon: Icon(Icons.refresh_rounded),
                label: TextFont(text: "train-retrain".tr(), fontSize: 14),
              ),
            ],
          ),
        ),

        // Try it
        header("train-try".tr(), description: "train-try-description".tr()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: TextInput(
                  labelText: "title-placeholder".tr(),
                  padding: EdgeInsets.zero,
                  onChanged: (t) async {
                    tryTitle = t;
                    await runTry();
                    if (mounted && tryTitle == t) setState(() {});
                  },
                ),
              ),
              SizedBox(width: 8),
              ChoiceChip(
                label: Text(tryIncome ? "income".tr() : "expense".tr()),
                selected: tryIncome,
                onSelected: (v) async {
                  tryIncome = v;
                  await runTry();
                  setState(() {});
                },
              ),
            ],
          ),
        ),
        if (tryTitle.trim().length >= 2)
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 20, top: 10),
            child: Row(
              children: [
                if (trySuggestion != null) ...[
                  categoryIconFor(trySuggestion!.label),
                  SizedBox(width: 10),
                ],
                Expanded(
                  child: TextFont(
                    text: trySuggestion == null
                        ? "train-no-guess".tr()
                        : labelName(trySuggestion!.label) +
                            "\n" +
                            "train-guess-detail".tr(namedArgs: {
                              "percent": (trySuggestion!.confidence * 100)
                                  .round()
                                  .toString(),
                              "source": sourceName(trySuggestion!.source),
                            }),
                    fontSize: 15,
                    maxLines: 3,
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      addRule(keyword: tryTitle.trim(), income: tryIncome),
                  child: TextFont(
                    text: trySuggestion == null
                        ? "train-teach".tr()
                        : "train-correct".tr(),
                    fontSize: 14,
                    textColor: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),

        // Rules
        header("train-rules".tr(), description: "train-rules-description".tr()),
        for (MapEntry<String, String> e in r.entries)
          _Line(
            leading: categoryIconFor(e.value),
            text: "“${e.key}”  →  ${labelName(e.value)}",
            onTap: () => addRule(keyword: e.key),
            onDelete: () async {
              Map<String, String> m = rules..remove(e.key);
              await save("smartCategoryRules", m);
            },
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
          child: Button(
            label: "train-add-rule".tr(),
            icon: Icons.add_rounded,
            onTap: () => addRule(),
          ),
        ),

        // Accounts and cards
        header("train-accounts".tr(),
            description: "train-accounts-description".tr()),
        for (MapEntry<String, String> e in accounts.entries)
          _Line(
            icon: e.key.startsWith("card:")
                ? Icons.credit_card_rounded
                : Icons.account_balance_rounded,
            text: (e.key.startsWith("card:")
                    ? "credit-card".tr()
                    : "account".tr()) +
                " ••" +
                e.key.split(":").last +
                "  →  " +
                (wallets[e.value]?.name ?? "sms-choose-wallet".tr()),
            onTap: () async {
              String? w = await pickWallet(
                  isCard: e.key.startsWith("card:"),
                  last4: e.key.split(":").last);
              if (w == null) return;
              Map<String, String> m = accountMap;
              m[e.key] = w;
              await save("smsAccountMap", m);
            },
            onDelete: () async {
              Map<String, String> m = accountMap..remove(e.key);
              await save("smsAccountMap", m);
            },
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
          child: Button(
            label: "train-add-account".tr(),
            icon: Icons.add_rounded,
            onTap: addAccount,
          ),
        ),

        // Senders
        header("train-senders".tr(),
            description: "train-senders-description".tr()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: TextInput(
            labelText: "HDFC",
            initialValue: appStateSettings["smsSenderFilter"] ?? "HDFC",
            padding: EdgeInsets.zero,
            onChanged: (t) => updateSettings(
                "smsSenderFilter", t.trim().isEmpty ? "HDFC" : t.trim(),
                updateGlobalState: false),
          ),
        ),

        // Payee names
        if (names.isNotEmpty) ...[
          header("train-payees".tr(),
              description: "train-payees-description".tr()),
          for (MapEntry<String, String> e in names.entries)
            _Line(
              icon: Icons.person_rounded,
              text: "${e.key}  →  ${e.value}",
              onDelete: () async {
                await save("smsPayeeNames", payeeNames..remove(e.key));
                await save("smsPayeeAlways", alwaysNames..remove(e.key));
              },
            ),
        ],

        // Transfer payees
        if (transfers.isNotEmpty) ...[
          header("train-transfers".tr(),
              description: "train-transfers-description".tr()),
          for (String t in transfers)
            _Line(
              icon: Icons.swap_horiz_rounded,
              text: t,
              onDelete: () async {
                await save("smsTransferPayees", transferPayees..remove(t));
              },
            ),
        ],
        SizedBox(height: 40),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    this.icon,
    this.leading,
    required this.text,
    this.onTap,
    this.onDelete,
  });
  final IconData? icon;
  final Widget? leading;
  final String text;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Tappable(
        borderRadius: 12,
        color: Colors.transparent,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              leading ??
                  Icon(icon, color: Theme.of(context).colorScheme.primary),
              SizedBox(width: 12),
              Expanded(child: TextFont(text: text, fontSize: 15, maxLines: 2)),
              if (onDelete != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close_rounded,
                      size: 20, color: getColor(context, "textLight")),
                  onPressed: onDelete,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
