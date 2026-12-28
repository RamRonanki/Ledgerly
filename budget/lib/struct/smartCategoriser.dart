import 'dart:math';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/titleSuggester.dart';
import 'package:drift/drift.dart';

/// On-device category suggestions, learned from your own history.
///
/// Ported from the expense tracker app. Three strategies, best first:
///  1. Title memory: "last time 'Swiggy' was Dining", counting earlier
///     payments of a similar amount and time of day the most.
///  2. A Naive Bayes model over title words, amount range, time of day,
///     weekday/weekend, start/middle/end of month and income/expense.
///  3. Starter keyword rules, matched against your category names, so it
///     helps before you have much history.
/// Nothing leaves the phone. The model is rebuilt from the database, so
/// edits and deletes are reflected automatically.

/// What the categoriser looks at for one transaction.
class SmartCategoryInput {
  const SmartCategoryInput({
    required this.title,
    required this.amount,
    required this.income,
    required this.date,
    this.payee,
  });

  final String title;

  /// Who the bank says was paid, when it came from a bank message.
  final String? payee;

  /// Absolute amount in the account's currency, if known.
  final double? amount;
  final bool income;
  final DateTime date;
}

enum SmartSuggestionSource { yourRule, titleMemory, learnedModel, keywordRule }

class SmartCategorySuggestion {
  const SmartCategorySuggestion({
    required this.categoryPk,
    required this.subCategoryPk,
    required this.confidence,
    required this.source,
  });

  final String categoryPk;
  final String? subCategoryPk;

  /// 0..1
  final double confidence;
  final SmartSuggestionSource source;

  String get label =>
      subCategoryPk == null ? categoryPk : "$categoryPk|$subCategoryPk";

  @override
  String toString() => "SmartCategorySuggestion($label, "
      "${confidence.toStringAsFixed(2)}, ${source.name})";
}

/// Lowercases and strips payment noise so "SWIGGY*ORDER 123", "swiggy" and
/// "Swiggy Ltd" look alike.
String normaliseTitle(String raw) {
  String s = raw.toLowerCase();
  s = s.replaceAll(RegExp(r'@[a-z]+$'), ''); // UPI handle bank suffix
  s = s.replaceAll(RegExp(r'[^a-z0-9 ]'), ' ');
  s = s.replaceAll(
      RegExp(r'\b(ltd|pvt|private|limited|india|order|payment|upi)\b'), ' ');
  s = s.replaceAll(RegExp(r'\b\d+\b'), ' ');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String titleKey(String raw) {
  String n = normaliseTitle(raw);
  return n.isEmpty ? raw.trim().toLowerCase() : n;
}

String _encode(String categoryPk, String? subCategoryPk) =>
    subCategoryPk == null ? categoryPk : "$categoryPk|$subCategoryPk";

(String, String?) _decode(String label) {
  int i = label.indexOf("|");
  if (i < 0) return (label, null);
  return (label.substring(0, i), label.substring(i + 1));
}

/// Sums votes for "category|sub" labels into the best main category, then
/// the best subcategory inside it. Subcategories that disagree no longer
/// split the main category's votes; the subcategory is left out when none
/// has at least half of them.
({String categoryPk, String? subCategoryPk, double share}) _bestOf(
    Map<String, double> votes) {
  Map<String, double> mains = {};
  double total = 0;
  votes.forEach((label, v) {
    String main = _decode(label).$1;
    mains[main] = (mains[main] ?? 0) + v;
    total += v;
  });
  MapEntry<String, double> main =
      mains.entries.reduce((a, b) => a.value >= b.value ? a : b);
  MapEntry<String, double> best = votes.entries
      .where((e) => _decode(e.key).$1 == main.key)
      .reduce((a, b) => a.value >= b.value ? a : b);
  return (
    categoryPk: main.key,
    subCategoryPk:
        best.value / main.value >= 0.5 ? _decode(best.key).$2 : null,
    share: main.value / total,
  );
}

class TitleMemory {
  /// title or payee key -> earlier payments and what you filed them under
  final Map<String, List<(SmartCategoryInput, String)>> _byTitle = {};
  final Map<String, List<(SmartCategoryInput, String)>> _byPayee = {};

  String? _payeeOf(SmartCategoryInput i) =>
      i.payee == null || isGenericPayee(i.payee!) ? null : payeeKey(i.payee!);

  void learn(SmartCategoryInput input, String label) {
    String key = titleKey(input.title);
    if (key.isNotEmpty && !isGenericPayee(input.title)) {
      _byTitle.putIfAbsent(key, () => []).add((input, label));
    }
    String? payee = _payeeOf(input);
    if (payee != null) {
      _byPayee.putIfAbsent(payee, () => []).add((input, label));
    }
  }

  /// 1 for a look-alike payment, down to 0.2 for one that only shares the
  /// name.
  static double _weight(SmartCategoryInput a, SmartCategoryInput b) {
    if (a.income != b.income) return 0.1;
    double amount = 0.5;
    if ((a.amount ?? 0) > 0 && (b.amount ?? 0) > 0) {
      double r = log(a.amount! / b.amount!) / 0.6;
      amount = exp(-0.5 * r * r);
    }
    double time = 0.5;
    if (hasTime(a.date) && hasTime(b.date)) {
      double h = hoursApart(a.date, b.date) / 3;
      time = exp(-0.5 * h * h);
    }
    return 0.2 + 0.5 * amount + 0.3 * time;
  }

  SmartCategorySuggestion? suggest(SmartCategoryInput input) {
    Map<String, double> votes = {};
    double seen = 0;
    void vote(List<(SmartCategoryInput, String)>? examples, double trust,
        [Set<SmartCategoryInput>? skip]) {
      for (var (example, label) in examples ??
          const <(SmartCategoryInput, String)>[]) {
        if (skip?.contains(example) == true) continue;
        double w = _weight(example, input) * trust;
        votes[label] = (votes[label] ?? 0) + w;
        seen += w;
      }
    }

    List<(SmartCategoryInput, String)>? sameTitle =
        _byTitle[titleKey(input.title)];
    vote(sameTitle, 1);
    String? payee = _payeeOf(input);
    if (payee != null) {
      vote(_byPayee[payee], 0.6, {
        for (var (example, _) in sameTitle ?? const <(SmartCategoryInput, String)>[])
          example,
      });
    }
    if (votes.isEmpty) return null;
    var best = _bestOf(votes);
    // One sighting is a good hint; several agreeing ones are near certain.
    double certainty = 1 - 1 / (seen * best.share + 1);
    return SmartCategorySuggestion(
      categoryPk: best.categoryPk,
      subCategoryPk: best.subCategoryPk,
      confidence: best.share * (0.5 + 0.5 * certainty),
      source: SmartSuggestionSource.titleMemory,
    );
  }
}

/// Multinomial Naive Bayes: learns from a handful of examples, needs no
/// training step, and every decision can be explained by its counts.
class NaiveBayesModel {
  NaiveBayesModel({this.minExamples = 3});
  final int minExamples;

  final Map<String, int> _docsPerLabel = {};
  final Map<String, Map<String, int>> _featureCounts = {};
  final Map<String, int> _featuresPerLabel = {};
  final Set<String> _vocabulary = {};

  int get examplesSeen => _docsPerLabel.values.fold(0, (a, b) => a + b);

  static List<String> features(SmartCategoryInput input) {
    Set<String> words = {
      ...normaliseTitle(input.title).split(' '),
      if (input.payee != null && !isGenericPayee(input.payee!))
        ...normaliseTitle(input.payee!).split(' '),
    }.where((w) => w.length >= 2).map((w) => 'w:$w').toSet();
    List<String> out = [...words];
    double? amount = input.amount?.abs();
    if (amount != null) {
      out.add(amount < 100
          ? 'amt:<100'
          : amount < 500
              ? 'amt:<500'
              : amount < 2000
                  ? 'amt:<2k'
                  : amount < 10000
                      ? 'amt:<10k'
                      : 'amt:10k+');
      if (amount >= 500 && amount % 100 == 0) out.add('amt:round');
    }
    DateTime at = input.date;
    if (at.hour != 0 || at.minute != 0) {
      int h = at.hour;
      out.add('tod:' +
          (h < 6
              ? 'night'
              : h < 12
                  ? 'morning'
                  : h < 17
                      ? 'afternoon'
                      : h < 22
                          ? 'evening'
                          : 'night'));
    }
    out.add(at.weekday >= DateTime.saturday ? 'day:weekend' : 'day:weekday');
    // Rent, EMIs, SIPs and salaries cluster at the start of the month.
    out.add(at.day <= 5
        ? 'dom:start'
        : at.day >= 25
            ? 'dom:end'
            : 'dom:mid');
    out.add(input.income ? 'dir:in' : 'dir:out');
    return out;
  }

  void learn(SmartCategoryInput input, String label) {
    _docsPerLabel[label] = (_docsPerLabel[label] ?? 0) + 1;
    Map<String, int> counts = _featureCounts.putIfAbsent(label, () => {});
    for (String f in features(input)) {
      counts[f] = (counts[f] ?? 0) + 1;
      _featuresPerLabel[label] = (_featuresPerLabel[label] ?? 0) + 1;
      _vocabulary.add(f);
    }
  }

  SmartCategorySuggestion? suggest(SmartCategoryInput input) {
    int total = examplesSeen;
    if (total < minExamples || _docsPerLabel.isEmpty) return null;
    List<String> feats = features(input);
    // Without any title words the model only sees amount/time, which is too
    // weak to be useful on its own.
    if (!feats.any((f) => f.startsWith('w:'))) return null;
    int vocab = _vocabulary.length;
    Map<String, double> logScores = {};
    for (String label in _docsPerLabel.keys) {
      double score = log(_docsPerLabel[label]! / total);
      Map<String, int> counts = _featureCounts[label]!;
      int denom = _featuresPerLabel[label]! + vocab;
      for (String f in feats) {
        score += log(((counts[f] ?? 0) + 1) / denom); // Laplace smoothing
      }
      logScores[label] = score;
    }
    double maxLog = logScores.values.reduce(max);
    Map<String, double> exps =
        logScores.map((k, v) => MapEntry(k, exp(v - maxLog)));
    var best = _bestOf(exps);
    return SmartCategorySuggestion(
      categoryPk: best.categoryPk,
      subCategoryPk: best.subCategoryPk,
      confidence: best.share,
      source: SmartSuggestionSource.learnedModel,
    );
  }
}

/// Starter knowledge for day one. Each rule maps title keywords to words
/// that may appear in your category names; the first of your categories
/// whose name contains one of those words is suggested, with low
/// confidence so your own history always wins.
class KeywordRules {
  const KeywordRules();

  static const List<(List<String>, List<String>)> rules = [
    (
      ['swiggy', 'zomato', 'eatsure', 'restaurant', 'cafe', 'dominos', 'pizza',
        'kfc', 'mcdonald', 'biryani', 'dhaba', 'starbucks', 'chaayos', 'tiffin'],
      ['dining', 'food', 'restaurant', 'eating']
    ),
    (
      ['blinkit', 'zepto', 'instamart', 'bigbasket', 'dmart', 'grocery',
        'kirana', 'supermarket', 'ratnadeep', 'vegetables', 'fruits', 'milk'],
      ['grocer']
    ),
    (
      ['uber', 'ola', 'rapido', 'metro', 'petrol', 'fuel', 'hpcl', 'iocl',
        'bpcl', 'parking', 'fastag', 'tsrtc', 'apsrtc', 'bmtc'],
      ['transit', 'transport', 'travel', 'fuel', 'commute']
    ),
    (
      ['irctc', 'redbus', 'makemytrip', 'indigo', 'goibibo', 'cleartrip',
        'airbnb', 'oyo', 'hotel', 'flight'],
      ['travel', 'trip', 'holiday']
    ),
    (
      ['amazon', 'flipkart', 'myntra', 'ajio', 'meesho', 'nykaa', 'zudio',
        'croma', 'decathlon', 'ikea'],
      ['shopping', 'shop']
    ),
    (
      ['netflix', 'spotify', 'hotstar', 'prime video', 'bookmyshow', 'pvr',
        'inox', 'steam', 'playstation'],
      ['entertain', 'subscription', 'fun']
    ),
    (
      ['airtel', 'jio', 'vodafone', 'broadband', 'recharge', 'electricity',
        'bescom', 'tsspdcl', 'gas', 'water', 'rent', 'maintenance',
        'insurance', 'emi', 'loan'],
      ['bill', 'fee', 'utilit', 'rent']
    ),
    (
      ['salon', 'barber', 'parlour', 'spa', 'lakme', 'naturals'],
      ['beauty', 'personal', 'care']
    ),
    (
      ['pharmacy', 'apollo', 'medplus', 'hospital', 'clinic', 'netmeds',
        'doctor'],
      ['health', 'medical']
    ),
    (
      ['gift', 'birthday', 'wedding', 'donation'],
      ['gift']
    ),
    (
      ['salary', 'payroll', 'stipend'],
      ['income', 'salary']
    ),
  ];

  SmartCategorySuggestion? suggest(
      SmartCategoryInput input, List<TransactionCategory> categories) {
    String title = normaliseTitle(input.title);
    if (title.isEmpty) return null;
    for (var (keywords, categoryHints) in rules) {
      bool matches = keywords.any((k) =>
          RegExp('\\b${RegExp.escape(k)}s?\\b').hasMatch(title));
      if (!matches) continue;
      for (TransactionCategory c in categories) {
        if (c.mainCategoryPk != null) continue;
        String name = c.name.toLowerCase();
        if (categoryHints.any(name.contains)) {
          return SmartCategorySuggestion(
            categoryPk: c.categoryPk,
            subCategoryPk: null,
            confidence: 0.55,
            source: SmartSuggestionSource.keywordRule,
          );
        }
      }
    }
    return null;
  }
}

class SmartCategoriser {
  final TitleMemory memory = TitleMemory();
  final NaiveBayesModel model = NaiveBayesModel();
  final KeywordRules rules = const KeywordRules();
  List<TransactionCategory> categories = [];

  /// Your own rules: keyword -> "categoryPk" or "categoryPk|subPk".
  /// They always win, so you can correct the model directly.
  Map<String, String> userRules = {};
  int examplesLearned = 0;

  SmartCategorySuggestion? ruleFor(String title) {
    String lower = title.toLowerCase();
    String normal = normaliseTitle(title);
    // Longest keyword first, so "amazon prime" beats "amazon"
    List<String> keys = userRules.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (String k in keys) {
      String key = k.toLowerCase().trim();
      if (key.isEmpty) continue;
      if (lower.contains(key) ||
          RegExp('\\b${RegExp.escape(normaliseTitle(key))}\\b').hasMatch(normal)) {
        var (category, sub) = _decode(userRules[k]!);
        return SmartCategorySuggestion(
          categoryPk: category,
          subCategoryPk: sub,
          confidence: 0.99,
          source: SmartSuggestionSource.yourRule,
        );
      }
    }
    return null;
  }

  void learn(SmartCategoryInput input, String categoryPk, String? subPk) {
    String label = _encode(categoryPk, subPk);
    memory.learn(input, label);
    model.learn(input, label);
    examplesLearned++;
  }

  SmartCategorySuggestion? suggest(SmartCategoryInput input) {
    if (input.title.trim().length < 2) return null;
    SmartCategorySuggestion? rule = ruleFor(input.title) ??
        (input.payee == null ? null : ruleFor(input.payee!));
    if (rule != null &&
        categories.any((c) => c.categoryPk == rule.categoryPk)) {
      return rule;
    }
    SmartCategorySuggestion? remembered = memory.suggest(input);
    SmartCategorySuggestion? learned = model.suggest(input);
    SmartCategorySuggestion? result;
    if (remembered != null) {
      if (learned == null) {
        result = remembered;
      } else if (learned.label == remembered.label) {
        // Agreeing sources are more certain than either alone.
        result = SmartCategorySuggestion(
          categoryPk: remembered.categoryPk,
          subCategoryPk: remembered.subCategoryPk,
          confidence:
              1 - (1 - remembered.confidence) * (1 - learned.confidence),
          source: remembered.source,
        );
      } else {
        // The model is overconfident; what you did with this very payee or
        // title counts for more.
        result = learned.confidence * 0.75 > remembered.confidence
            ? learned
            : remembered;
      }
    } else {
      SmartCategorySuggestion? rule = rules.suggest(input, categories);
      List<SmartCategorySuggestion> candidates =
          [learned, rule].whereType<SmartCategorySuggestion>().toList();
      if (candidates.isNotEmpty) {
        result = candidates
            .reduce((a, b) => b.confidence > a.confidence ? b : a);
      }
    }
    // Only suggest categories that still exist.
    if (result != null &&
        !categories.any((c) => c.categoryPk == result!.categoryPk)) {
      return null;
    }
    if (result != null &&
        result.subCategoryPk != null &&
        !categories.any((c) => c.categoryPk == result!.subCategoryPk)) {
      result = SmartCategorySuggestion(
        categoryPk: result.categoryPk,
        subCategoryPk: null,
        confidence: result.confidence,
        source: result.source,
      );
    }
    return result;
  }
}

/// Keeps one categoriser trained on the database, rebuilt when it may be
/// stale. Training a few thousand transactions takes milliseconds.
class SmartCategoryService {
  SmartCategoryService._();
  static final SmartCategoryService instance = SmartCategoryService._();

  /// Suggestions below this are not shown.
  static const double minConfidenceToShow = 0.45;

  /// How many recent transactions to learn from.
  static const int historyLimit = 3000;

  SmartCategoriser? _categoriser;
  List<TitleExample> _titleExamples = [];
  DateTime? _builtAt;
  Future<SmartCategoriser>? _building;

  /// Marks the model stale, e.g. after a transaction is saved.
  void invalidate() => _builtAt = null;

  Future<SmartCategoriser> _get() async {
    if (_categoriser != null &&
        _builtAt != null &&
        DateTime.now().difference(_builtAt!) < Duration(minutes: 5)) {
      return _categoriser!;
    }
    _building ??= _build().whenComplete(() => _building = null);
    return _building!;
  }

  Future<SmartCategoriser> _build() async {
    SmartCategoriser c = SmartCategoriser();
    c.categories =
        await database.getAllCategories(includeSubCategories: true);
    c.userRules = Map<String, String>.from(
        (appStateSettings["smartCategoryRules"] as Map?)?.cast<String, String>() ??
            {});
    List<Transaction> history = await (database.select(database.transactions)
          ..where((t) => t.categoryFk.equals("0").not())
          ..orderBy([(t) => OrderingTerm.desc(t.dateCreated)])
          ..limit(historyLimit))
        .get();
    Map<String, String> payees = savedPayees;
    List<TitleExample> titles = [];
    for (Transaction t in history) {
      if (t.name.trim().isEmpty) continue;
      String? payee = payees[payeeLogKey(t.dateCreated, t.amount)];
      if (payee != null) {
        titles.add(TitleExample(
          payee: payee,
          title: t.name,
          amount: t.amount.abs(),
          income: t.income,
          date: t.dateCreated,
        ));
      }
      c.learn(
        SmartCategoryInput(
          title: t.name,
          amount: t.amount.abs(),
          income: t.income,
          date: t.dateCreated,
          payee: payee,
        ),
        t.categoryFk,
        t.subCategoryFk,
      );
    }
    _titleExamples = titles;
    _categoriser = c;
    _builtAt = DateTime.now();
    return c;
  }

  /// Which bank payee each imported transaction came from. Titles and
  /// categories are read from the transactions themselves, so later edits
  /// are learned too.
  static String payeeLogKey(DateTime date, double signedAmount) =>
      "${date.millisecondsSinceEpoch ~/ 1000}|${signedAmount.toStringAsFixed(2)}";

  static Map<String, String> get savedPayees => Map<String, String>.from(
      (appStateSettings["smsPayeeLog"] as Map?)?.cast<String, String>() ?? {});

  static Future<void> rememberPayees(Map<String, String> added) async {
    Map<String, String> log = savedPayees;
    int before = log.length;
    log.addAll(added);
    if (log.length == before) return;
    // Oldest first out
    List<String> keys = log.keys.toList()
      ..sort((a, b) =>
          int.parse(b.split("|")[0]).compareTo(int.parse(a.split("|")[0])));
    await updateSettings("smsPayeeLog", {for (String k in keys.take(1500)) k: log[k]!},
        updateGlobalState: false);
    instance.invalidate();
  }

  /// Earlier bank payments with the titles you gave them.
  Future<List<TitleExample>> titleExamples() async {
    await _get();
    return _titleExamples;
  }

  /// Teaches the loaded model right away, before anything is saved, so
  /// the next suggestions already use this choice.
  Future<void> learnNow(
      SmartCategoryInput input, String categoryPk, String? subPk) async {
    (await _get()).learn(input, categoryPk, subPk);
  }

  /// Rebuilds from the database now; returns how many transactions it
  /// learned from.
  Future<int> retrain() async {
    invalidate();
    return (await _get()).examplesLearned;
  }

  /// Suggestion without the minimum-confidence cut, for the training screen.
  Future<SmartCategorySuggestion?> explain(SmartCategoryInput input) async =>
      (await _get()).suggest(input);

  /// Warms the model up so the first suggestion is instant.
  Future<void> prepare() async {
    await _get();
  }

  Future<SmartCategorySuggestion?> suggest(SmartCategoryInput input) async {
    SmartCategorySuggestion? s = (await _get()).suggest(input);
    if (s == null || s.confidence < minConfidenceToShow) return null;
    return s;
  }
}
