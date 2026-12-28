import 'dart:math';

/// Picks a title for a bank payment from what you called earlier payments.
///
/// The same shop or person can be tea in the morning and lunch at one, so
/// a title is only reused when the payee, the amount and the time of day
/// all look alike. Otherwise the bank's own payee name is kept.

String payeeKey(String raw) => raw.trim().toLowerCase();

/// The bank didn't say who was paid: these share nothing but the wording.
bool isGenericPayee(String raw) =>
    RegExp(r'^(bank debit|money received|card payment|card purchase)$', caseSensitive: false)
        .hasMatch(raw.trim());

/// "*3333@axl" or "9876543210": useless as a title by itself.
bool isUnreadablePayee(String raw) =>
    raw.contains('@') ||
    raw.contains('*') ||
    !RegExp(r'[a-zA-Z]{3}').hasMatch(raw);

bool hasTime(DateTime d) => d.hour != 0 || d.minute != 0;

/// Hours between two times of day, the short way round midnight.
double hoursApart(DateTime a, DateTime b) {
  double d = ((a.hour + a.minute / 60) - (b.hour + b.minute / 60)).abs();
  return min(d, 24 - d);
}

class TitleExample {
  const TitleExample({
    required this.payee,
    required this.title,
    required this.amount,
    required this.income,
    required this.date,
  });
  final String payee;
  final String title;

  /// Absolute amount
  final double amount;
  final bool income;
  final DateTime date;
}

class TitleSuggester {
  TitleSuggester({
    this.examples = const [],
    this.alwaysNames = const {},
    this.oldNames = const {},
  });

  final List<TitleExample> examples;

  /// payeeKey -> name you chose for every payment to this payee
  final Map<String, String> alwaysNames;

  /// Names saved by earlier versions, which put them on every payment.
  /// Now only used where the bank's name can't be read.
  final Map<String, String> oldNames;

  /// 0 = a different kind of payment, 1 = same amount at the same time.
  static double similarity(
      double amountA, DateTime a, double amountB, DateTime b) {
    if (amountA <= 0 || amountB <= 0) return 0;
    double ratio = log(amountA / amountB).abs();
    if (ratio > 0.3) return 0; // about 35% more or less
    bool sameAmount = (amountA - amountB).abs() < 0.01;
    double amountScore = 1 - ratio / 0.6;
    if (!hasTime(a) || !hasTime(b)) return amountScore * 0.7;
    double hours = hoursApart(a, b);
    // Rent, EMIs and subscriptions: the exact amount says it all
    if (sameAmount && amountA >= 500) return max(0.7, 1 - hours / 24);
    if (hours > 3) return 0;
    return amountScore * (1 - hours / 6);
  }

  /// The title to use, or null to keep the bank's payee name.
  String? suggest({
    required String payee,
    required double amount,
    required bool income,
    required DateTime date,
  }) {
    String key = payeeKey(payee);
    if (isGenericPayee(payee)) return null;
    String? always = alwaysNames[key];
    if (always != null) return always;

    Map<String, double> votes = {};
    Map<String, String> spelling = {};
    double total = 0;
    String? oldName = oldNames[key];
    int payments = 0;
    int withOldName = 0;
    for (TitleExample e in examples) {
      if (e.income != income || payeeKey(e.payee) != key) continue;
      if (e.title.trim().isEmpty) continue;
      payments++;
      if (e.title.trim().toLowerCase() == oldName?.toLowerCase()) withOldName++;
      double s = similarity(e.amount, e.date, amount, date);
      if (s <= 0) continue;
      String t = e.title.trim().toLowerCase();
      votes[t] = (votes[t] ?? 0) + s;
      spelling.putIfAbsent(t, () => e.title.trim());
      total += s;
    }
    if (votes.isNotEmpty) {
      MapEntry<String, double> best =
          votes.entries.reduce((a, b) => a.value >= b.value ? a : b);
      // Two different titles for look-alike payments: don't guess
      if (best.value / total >= 0.6) return spelling[best.key];
    }
    // The bank hides most of a UPI ID, so different shops can look the same.
    // Only trust the old name if you haven't been changing it.
    return isUnreadablePayee(payee) && withOldName == payments
        ? oldName
        : null;
  }
}
