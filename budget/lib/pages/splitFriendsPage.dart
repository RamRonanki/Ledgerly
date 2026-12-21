import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/billSplitter.dart';
import 'package:budget/pages/smsImportPage.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/categoryIcon.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/framework/popupFramework.dart';
import 'package:budget/widgets/globalSnackBar.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:drift/drift.dart' hide Column, Table;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// A friend's share of a bill is stored as a "lent" transaction named
/// "Friend - Title", the same format Cashew's bill splitter uses.
/// paid = true means they still owe it; marking it paid sets paid = false,
/// which is how Cashew records a collected loan (the money is back).
const String splitSeparator = " - ";

String friendOf(Transaction t) {
  int i = t.name.indexOf(splitSeparator);
  return (i > 0 ? t.name.substring(0, i) : t.name).trim();
}

String billOf(Transaction t) {
  int i = t.name.indexOf(splitSeparator);
  return i > 0 ? t.name.substring(i + splitSeparator.length).trim() : t.name;
}

Stream<List<Transaction>> watchLentTransactions() =>
    (database.select(database.transactions)
          ..where((t) => t.type.equals(TransactionSpecialType.credit.index))
          ..orderBy([(t) => OrderingTerm.desc(t.dateCreated)]))
        .watch();

Future<void> setSharePaid(Transaction t, bool paidBack) async {
  await database.createOrUpdateTransaction(t.copyWith(paid: !paidBack));
}

String money(BuildContext context, double amount) => convertToMoney(
    Provider.of<AllWallets>(context, listen: false), amount);

class SplitFriendsPage extends StatelessWidget {
  const SplitFriendsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Transaction>>(
      stream: watchLentTransactions(),
      builder: (context, snapshot) {
        List<Transaction> all = snapshot.data ?? [];
        Map<String, double> owed = {};
        Map<String, int> lastSeen = {};
        for (Transaction t in all) {
          String f = friendOf(t);
          lastSeen[f] ??= t.dateCreated.millisecondsSinceEpoch;
          if (t.paid) owed[f] = (owed[f] ?? 0) + t.amount.abs();
          owed[f] ??= 0;
        }
        List<String> friends = owed.keys.toList()
          ..sort((a, b) {
            int c = (owed[b]! > 0 ? 1 : 0).compareTo(owed[a]! > 0 ? 1 : 0);
            return c != 0 ? c : lastSeen[b]!.compareTo(lastSeen[a]!);
          });
        double total = owed.values.fold(0, (a, b) => a + b);
        return PageFramework(
          title: "split-friends".tr(),
          dragDownToDismiss: true,
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => pushRoute(context, SplitBillPage()),
            icon: Icon(Icons.call_split_rounded),
            label: Text("split-a-bill".tr()),
          ),
          listWidgets: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFont(
                    text: total > 0
                        ? "split-friends-owe-you".tr()
                        : "split-all-settled".tr(),
                    fontSize: 15,
                    textColor: getColor(context, "textLight"),
                  ),
                  if (total > 0)
                    TextFont(
                      text: money(context, total),
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      textColor: getColor(context, "incomeAmount"),
                    ),
                ],
              ),
            ),
            if (friends.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: TextFont(
                  text: "split-empty".tr(),
                  fontSize: 15,
                  maxLines: 5,
                  textAlign: TextAlign.center,
                ),
              ),
            for (String f in friends)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                child: Tappable(
                  borderRadius: 15,
                  color: getColor(context, "lightDarkAccent"),
                  onTap: () => pushRoute(context, SplitFriendPage(friend: f)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor:
                              Theme.of(context).colorScheme.secondaryContainer,
                          child: Text(
                            f.isEmpty ? "?" : f.characters.first.toUpperCase(),
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSecondaryContainer),
                          ),
                        ),
                        SizedBox(width: 14),
                        Expanded(
                          child: TextFont(
                              text: f, fontSize: 17, fontWeight: FontWeight.bold),
                        ),
                        TextFont(
                          text: owed[f]! > 0
                              ? "split-owes".tr(
                                  namedArgs: {"amount": money(context, owed[f]!)})
                              : "split-settled".tr(),
                          fontSize: 15,
                          textColor: owed[f]! > 0
                              ? getColor(context, "incomeAmount")
                              : getColor(context, "textLight"),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            SizedBox(height: 90),
          ],
        );
      },
    );
  }
}

class SplitFriendPage extends StatelessWidget {
  const SplitFriendPage({required this.friend, super.key});
  final String friend;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Transaction>>(
      stream: watchLentTransactions(),
      builder: (context, snapshot) {
        List<Transaction> mine =
            (snapshot.data ?? []).where((t) => friendOf(t) == friend).toList();
        List<Transaction> open = mine.where((t) => t.paid).toList();
        List<Transaction> done = mine.where((t) => !t.paid).toList();
        double owed = open.fold(0, (a, t) => a + t.amount.abs());
        return PageFramework(
          title: friend,
          dragDownToDismiss: true,
          listWidgets: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextFont(
                      text: owed > 0
                          ? "split-owes-you".tr(namedArgs: {
                              "name": friend,
                              "amount": money(context, owed)
                            })
                          : "split-all-settled".tr(),
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      maxLines: 2,
                    ),
                  ),
                  if (open.length > 1)
                    Button(
                      label: "split-settle-all".tr(),
                      onTap: () async {
                        dynamic ok = await openPopup(
                          context,
                          icon: Icons.done_all_rounded,
                          title: "split-settle-all".tr() + "?",
                          description: "split-settle-all-description".tr(
                              namedArgs: {
                                "name": friend,
                                "amount": money(context, owed)
                              }),
                          onCancelLabel: "cancel".tr(),
                          onCancel: () => Navigator.pop(context, false),
                          onSubmitLabel: "split-mark-paid".tr(),
                          onSubmit: () => Navigator.pop(context, true),
                        );
                        if (ok != true) return;
                        for (Transaction t in open) {
                          await setSharePaid(t, true);
                        }
                      },
                    ),
                ],
              ),
            ),
            for (Transaction t in open) _ShareRow(t: t),
            if (done.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 20, top: 20, bottom: 5),
                child: TextFont(
                  text: "split-paid-back".tr(),
                  fontSize: 15,
                  textColor: getColor(context, "textLight"),
                ),
              ),
            for (Transaction t in done) _ShareRow(t: t),
            SizedBox(height: 40),
          ],
        );
      },
    );
  }
}

class _ShareRow extends StatelessWidget {
  const _ShareRow({required this.t});
  final Transaction t;

  @override
  Widget build(BuildContext context) {
    bool owing = t.paid;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Row(
        children: [
          SizedBox(width: 8),
          CategoryIcon(
            categoryPk: t.categoryFk,
            size: 25,
            margin: EdgeInsets.zero,
          ),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFont(text: billOf(t), fontSize: 16, maxLines: 1),
                TextFont(
                  text: DateFormat.yMMMd(context.locale.toString())
                      .format(t.dateCreated),
                  fontSize: 13,
                  textColor: getColor(context, "textLight"),
                ),
              ],
            ),
          ),
          TextFont(
            text: money(context, t.amount.abs()),
            fontSize: 16,
            fontWeight: FontWeight.bold,
            textColor: owing ? null : getColor(context, "textLight"),
          ),
          SizedBox(width: 6),
          owing
              ? TextButton(
                  onPressed: () async {
                    await setSharePaid(t, true);
                    openSnackbar(SnackbarMessage(
                      title: "split-marked-paid".tr(namedArgs: {
                        "name": friendOf(t),
                        "amount": money(context, t.amount.abs())
                      }),
                      icon: Icons.done_rounded,
                      onTap: () => setSharePaid(t, false),
                      description: "split-tap-to-undo".tr(),
                    ));
                  },
                  child: Text("split-mark-paid".tr()),
                )
              : IconButton(
                  tooltip: "split-undo-paid".tr(),
                  icon: Icon(Icons.undo_rounded,
                      size: 20, color: getColor(context, "textLight")),
                  onPressed: () => setSharePaid(t, false),
                ),
        ],
      ),
    );
  }
}

/// Split a new bill, or one you already recorded, between you and friends.
class SplitBillPage extends StatefulWidget {
  const SplitBillPage({super.key});

  @override
  State<SplitBillPage> createState() => _SplitBillPageState();
}

class _SplitBillPageState extends State<SplitBillPage> {
  Transaction? existing;
  String title = "";
  double total = 0;
  DateTime date = DateTime.now();
  String walletPk = appStateSettings["selectedWalletPk"] ?? "0";
  TransactionCategory? category;
  TransactionCategory? subCategory;
  List<String> people = [];
  List<String> chosen = [];
  bool includeMe = true;
  bool equal = true;
  Map<String, double> custom = {};
  int formKey = 0; // rebuilds the text fields when prefilled

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration.zero, () async {
      people = (await getBillSplitterPersonList()).map((p) => p.name).toList();
      // Friends you've split with before come first
      List<Transaction> lent = await watchLentTransactions().first;
      for (Transaction t in lent) {
        String f = friendOf(t);
        if (!people.contains(f)) people.add(f);
      }
      if (mounted) setState(() {});
    });
  }

  Map<String, double> shares() {
    Map<String, double> out = {};
    if (equal) {
      int n = chosen.length + (includeMe ? 1 : 0);
      if (n == 0 || total <= 0) return out;
      double each = (total / n * 100).floorToDouble() / 100;
      for (String f in chosen) {
        out[f] = each;
      }
      // Rounding leftovers go to you (or the first friend)
      double rest = double.parse(
          (total - each * chosen.length - (includeMe ? each : 0))
              .toStringAsFixed(2));
      if (includeMe) {
        out[""] = each + rest;
      } else if (chosen.isNotEmpty) {
        out[chosen.first] = out[chosen.first]! + rest;
      }
    } else {
      double friends = 0;
      for (String f in chosen) {
        out[f] = custom[f] ?? 0;
        friends += out[f]!;
      }
      if (includeMe) out[""] = total - friends;
    }
    return out;
  }

  String? problem(Map<String, double> s) {
    if (title.trim().isEmpty) return "split-need-title".tr();
    if (total <= 0) return "split-need-amount".tr();
    if (chosen.isEmpty) return "split-need-friend".tr();
    if (category == null) return "split-need-category".tr();
    double sum = s.values.fold(0, (a, b) => a + b);
    if (s.values.any((v) => v < 0) || (sum - total).abs() > 0.01) {
      return "split-amounts-mismatch".tr(namedArgs: {
        "sum": money(context, sum),
        "total": money(context, total)
      });
    }
    return null;
  }

  Future<void> pickExisting() async {
    List<Transaction> recent = await (database.select(database.transactions)
          ..where((t) =>
              t.income.equals(false) &
              t.type.isNull() &
              t.categoryFk.equals("0").not())
          ..orderBy([(t) => OrderingTerm.desc(t.dateCreated)])
          ..limit(40))
        .get();
    Transaction? picked;
    await openBottomSheet(
      context,
      PopupFramework(
        title: "split-pick-transaction".tr(),
        child: Column(
          children: [
            for (Transaction t in recent)
              Tappable(
                borderRadius: 12,
                color: Colors.transparent,
                onTap: () {
                  picked = t;
                  Navigator.pop(context);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                  child: Row(
                    children: [
                      CategoryIcon(
                          categoryPk: t.categoryFk,
                          size: 25,
                          margin: EdgeInsets.zero),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextFont(text: t.name, fontSize: 15, maxLines: 1),
                            TextFont(
                              text: DateFormat.yMMMd(context.locale.toString())
                                  .format(t.dateCreated),
                              fontSize: 12,
                              textColor: getColor(context, "textLight"),
                            ),
                          ],
                        ),
                      ),
                      TextFont(
                          text: money(context, t.amount.abs()), fontSize: 15),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    existing = picked;
    title = picked!.name;
    total = picked!.amount.abs();
    date = picked!.dateCreated;
    walletPk = picked!.walletFk;
    category = await database.getCategoryInstanceOrNull(picked!.categoryFk);
    subCategory = picked!.subCategoryFk == null
        ? null
        : await database.getCategoryInstanceOrNull(picked!.subCategoryFk!);
    formKey++;
    if (mounted) setState(() {});
  }

  Future<void> addFriend() async {
    String name = "";
    bool done = false;
    await openBottomSheet(
      context,
      PopupFramework(
        title: "split-add-friend".tr(),
        child: Column(
          children: [
            TextInput(
              labelText: "split-friend-name".tr(),
              autoFocus: true,
              padding: EdgeInsets.zero,
              onChanged: (t) => name = t,
              onSubmitted: (_) {
                done = true;
                Navigator.pop(context);
              },
            ),
            SizedBox(height: 15),
            Button(
              label: "add".tr(),
              onTap: () {
                done = true;
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
    name = name.trim().replaceAll(splitSeparator, " ");
    if (!done || name.isEmpty) return;
    if (!people.contains(name)) {
      people.add(name);
      await billSplitterAddPerson(SplitPerson(name));
    }
    if (!chosen.contains(name)) chosen.add(name);
    setState(() {});
  }

  Future<void> save() async {
    Map<String, double> s = shares();
    String? p = problem(s);
    if (p != null) {
      openSnackbar(SnackbarMessage(title: p, icon: Icons.error_rounded));
      return;
    }
    String note = "split-note".tr(namedArgs: {
      "total": money(context, total),
      "people": [if (includeMe) "split-you".tr(), ...chosen].join(", "),
    });
    for (String f in chosen) {
      if ((s[f] ?? 0) <= 0) continue;
      await database.createOrUpdateTransaction(
        insert: true,
        Transaction(
          transactionPk: "-1",
          name: f + splitSeparator + title.trim(),
          amount: -s[f]!,
          note: note,
          categoryFk: category!.categoryPk,
          subCategoryFk: subCategory?.categoryPk,
          walletFk: walletPk,
          dateCreated: date,
          income: false,
          paid: true,
          skipPaid: false,
          type: TransactionSpecialType.credit,
        ),
      );
    }
    double me = s[""] ?? 0;
    if (existing != null) {
      if (me > 0) {
        await database.createOrUpdateTransaction(existing!.copyWith(
          amount: -me,
          note: (existing!.note.trim().isEmpty ? "" : existing!.note + "\n") +
              note,
        ));
      } else {
        await database.deleteTransaction(existing!.transactionPk);
      }
    } else if (me > 0) {
      await database.createOrUpdateTransaction(
        insert: true,
        Transaction(
          transactionPk: "-1",
          name: title.trim(),
          amount: -me,
          note: note,
          categoryFk: category!.categoryPk,
          subCategoryFk: subCategory?.categoryPk,
          walletFk: walletPk,
          dateCreated: date,
          income: false,
          paid: true,
          skipPaid: false,
        ),
      );
    }
    openSnackbar(SnackbarMessage(
      title: "split-saved".tr(namedArgs: {"count": chosen.length.toString()}),
      icon: Icons.call_split_rounded,
    ));
    if (mounted) Navigator.pop(context);
  }

  Widget label(String text) => Padding(
        padding: const EdgeInsets.only(left: 20, right: 20, top: 18, bottom: 6),
        child: TextFont(
            text: text, fontSize: 16, fontWeight: FontWeight.bold),
      );

  @override
  Widget build(BuildContext context) {
    Map<String, double> s = shares();
    TransactionWallet? wallet = Provider.of<AllWallets>(context)
        .indexedByPk[walletPk];
    return PageFramework(
      title: "split-a-bill".tr(),
      dragDownToDismiss: true,
      listWidgets: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: pickExisting,
              icon: Icon(Icons.receipt_long_rounded),
              label: Text(existing == null
                  ? "split-pick-transaction".tr()
                  : "split-splitting".tr(namedArgs: {"title": existing!.name})),
            ),
          ),
        ),
        Padding(
          key: ValueKey("title$formKey"),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
          child: TextInput(
            labelText: "title-placeholder".tr(),
            initialValue: title,
            padding: EdgeInsets.zero,
            onChanged: (t) => setState(() => title = t),
          ),
        ),
        Padding(
          key: ValueKey("total$formKey"),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
          child: TextInput(
            labelText: "split-total".tr(),
            initialValue: total > 0 ? total.toStringAsFixed(2) : "",
            keyboardType: TextInputType.numberWithOptions(decimal: true),
            padding: EdgeInsets.zero,
            onChanged: (t) =>
                setState(() => total = double.tryParse(t.trim()) ?? 0),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ActionChip(
                avatar: category == null
                    ? Icon(Icons.category_rounded, size: 18)
                    : CategoryIcon(
                        categoryPk: "-1",
                        category: subCategory ?? category,
                        size: 16,
                        margin: EdgeInsets.zero,
                        noBackground: true,
                      ),
                label: Text(category == null
                    ? "select-category".tr()
                    : category!.name +
                        (subCategory == null ? "" : " › " + subCategory!.name)),
                onPressed: () async {
                  var (TransactionCategory? m, TransactionCategory? sub) =
                      await pickCategoryAndSubcategory(context,
                          income: false,
                          current: category,
                          currentSub: subCategory);
                  if (m == null) return;
                  setState(() {
                    category = m;
                    subCategory = sub;
                  });
                },
              ),
              ActionChip(
                avatar: Icon(Icons.account_balance_wallet_rounded, size: 18),
                label: Text(wallet?.name ?? "account".tr()),
                onPressed: () async {
                  String? picked;
                  await openBottomSheet(
                    context,
                    PopupFramework(
                      title: "split-paid-from".tr(),
                      child: Column(
                        children: [
                          for (TransactionWallet w
                              in Provider.of<AllWallets>(context, listen: false)
                                  .list)
                            ListTile(
                              leading: Icon(w.walletPk == walletPk
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded),
                              title: Text(w.name),
                              onTap: () {
                                picked = w.walletPk;
                                Navigator.pop(context);
                              },
                            ),
                        ],
                      ),
                    ),
                  );
                  if (picked != null) setState(() => walletPk = picked!);
                },
              ),
              ActionChip(
                avatar: Icon(Icons.calendar_today_rounded, size: 18),
                label: Text(DateFormat.yMMMd(context.locale.toString())
                    .format(date)),
                onPressed: () async {
                  DateTime? d = await showDatePicker(
                    context: context,
                    initialDate: date,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now().add(Duration(days: 365)),
                  );
                  if (d != null) {
                    setState(() => date = DateTime(d.year, d.month, d.day,
                        date.hour, date.minute));
                  }
                },
              ),
            ],
          ),
        ),
        label("split-with".tr()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilterChip(
                label: Text("split-you".tr()),
                selected: includeMe,
                onSelected: (v) => setState(() => includeMe = v),
              ),
              for (String f in people)
                FilterChip(
                  label: Text(f),
                  selected: chosen.contains(f),
                  onSelected: (v) => setState(
                      () => v ? chosen.add(f) : chosen.remove(f)),
                ),
              ActionChip(
                avatar: Icon(Icons.person_add_rounded, size: 18),
                label: Text("split-add-friend".tr()),
                onPressed: addFriend,
              ),
            ],
          ),
        ),
        label("split-how".tr()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text("split-equally".tr())),
              ButtonSegment(value: false, label: Text("split-by-amount".tr())),
            ],
            selected: {equal},
            onSelectionChanged: (v) => setState(() => equal = v.first),
          ),
        ),
        SizedBox(height: 8),
        for (String f in [if (includeMe) "", ...chosen])
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: TextFont(
                    text: f == "" ? "split-you".tr() : f,
                    fontSize: 16,
                  ),
                ),
                if (equal || f == "")
                  TextFont(
                    text: money(context, s[f] ?? 0),
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    textColor: (s[f] ?? 0) < 0
                        ? getColor(context, "expenseAmount")
                        : null,
                  )
                else
                  SizedBox(
                    width: 120,
                    child: TextInput(
                      key: ValueKey("amt$f"),
                      labelText: "0",
                      initialValue: custom[f]?.toString() ?? "",
                      keyboardType:
                          TextInputType.numberWithOptions(decimal: true),
                      padding: EdgeInsets.zero,
                      onChanged: (t) => setState(
                          () => custom[f] = double.tryParse(t.trim()) ?? 0),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(left: 20, right: 20, top: 8),
          child: TextFont(
            text: "split-explain".tr(),
            fontSize: 13,
            maxLines: 4,
            textColor: getColor(context, "textLight"),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Button(
            label: "split-save".tr(),
            onTap: save,
            expandedLayout: true,
          ),
        ),
      ],
    );
  }
}
