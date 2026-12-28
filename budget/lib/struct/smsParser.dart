/// Turns bank SMS (HDFC formats for now) into transactions.
///
/// Ported and widened from the expense tracker's HDFC parser so it also
/// understands credit card spends, card payments and account debits.

class SmsMessage {
  const SmsMessage({
    required this.id,
    required this.sender,
    required this.body,
    required this.receivedAt,
  });
  final String id;
  final String sender;
  final String body;

  final DateTime receivedAt;
}

class ParsedSms {
  const ParsedSms({
    required this.smsId,
    required this.amount,
    required this.income,
    required this.merchant,
    required this.last4,
    required this.isCard,
    required this.date,
    required this.body,
    this.cardBillPayment = false,
    this.paidCardLast4,
  });

  final String smsId;

  /// Always positive.
  final double amount;

  /// Money in: a credit to the account, or a payment/refund on a card.
  final bool income;
  final String merchant;

  /// Account or card number ending, if the SMS has one.
  final String? last4;
  final bool isCard;
  final DateTime date;
  final String body;

  /// A bank debit that pays a credit card bill (or a card's "payment
  /// received" message). These are transfers, not spending.
  final bool cardBillPayment;

  /// For a bank debit paying a card: which card, if the SMS says.
  final String? paidCardLast4;

  /// Key for the account mapping, e.g. "card:2002" or "acct:1001".
  String get accountKey => (isCard ? "card:" : "acct:") + (last4 ?? "????");
}

final RegExp _amount =
    RegExp(r'(?:rs\.?|inr|₹)\s*([\d,]+(?:\.\d{1,2})?)', caseSensitive: false);

/// Messages about money that did not move (yet).
final RegExp _notATransaction = RegExp(
  r'\b(otp|one time password|declined|failed|will be (?:debited|charged|deducted)|is due|due (?:on|date|by)|minimum amount due|total amount due|statement|e-?mandate|autopay (?:set|registered)|request(?:ed)? (?:money|rs)|has requested|requesting|limit (?:increase|enhance)|pre-?approved|offer|reward points|cashback of)\b',
  caseSensitive: false,
);

final RegExp _cardWords = RegExp(
    r'credit card|card\s*\(?\s*(?:no\.?\s*)?(?:ending|x+|\*+|xx)?\s*(?:with\s*)?[x*]*\d{4}|cardmember',
    caseSensitive: false);
final RegExp _cardLast4 = RegExp(
    r'card\s*\(?\s*(?:no\.?\s*)?(?:ending(?:\s*with)?|x+|\*+)?\s*[x*]*(\d{4})\b',
    caseSensitive: false);
final RegExp _acctLast4 = RegExp(
    r'(?:a/c|acct|account)\s*(?:no\.?\s*)?(?:ending\s*(?:with\s*)?)?[x*]*(\d{4})\b|hdfc bank\s+[x*]+(\d{4})\b',
    caseSensitive: false);

final RegExp _creditWord = RegExp(
    r'\b(credited|deposited|received|refund(?:ed)?|reversed|reversal)\b',
    caseSensitive: false);
final RegExp _debitWord = RegExp(
    r'\b(debited|spent|sent|withdrawn|paid|money transfer|purchase|txn|used)\b',
    caseSensitive: false);

final List<RegExp> _debitMerchant = [
  RegExp(r'\bto\s+(?:vpa\s+)?(.+?)(?=\s*\n|\s+on\s|\s+ref|\s*\(|\s+upi\b|\s+date\b|\.\s|$)',
      caseSensitive: false),
  RegExp(r'\bat\s+(.+?)(?=\s*\n|\s+on\s|\s+by\s|\s+via\s|\.\s|\s+avl|$)',
      caseSensitive: false),
  RegExp(r'\btowards\s+(?:upi\s+to\s+)?(?:vpa\s+)?(.+?)(?=\s*\n|\s+on\s|\.\s|$)',
      caseSensitive: false),
  RegExp(r'\binfo:?\s*(.+?)(?=\.\s|\s+avl|\n|$)', caseSensitive: false),
];

final List<RegExp> _creditMerchant = [
  RegExp(r'\bfrom\s+(?:vpa\s+)?(.+?)(?=\s*\(|\s*\n|\s+on\s|\.\s|$)',
      caseSensitive: false),
  RegExp(r'\bby\s+(?:vpa\s+)?(.+?)(?=\s*\(|\s*\n|\s+on\s|\.\s|$)',
      caseSensitive: false),
  RegExp(r'\bfor\s+(?:neft|imps|rtgs|upi)[^-\n]*-[^-\n]*-([^-\n]+?)-',
      caseSensitive: false),
  RegExp(r'\binfo:?\s*(.+?)(?=\.\s|\s+avl|\n|$)', caseSensitive: false),
];

const Map<String, int> _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// Dates as banks write them: 20-12-26, 18/12/2026, 01-DEC-26,
/// 2026-12-19:20:31:22.
DateTime? parseSmsBodyDate(String text) {
  RegExpMatch? iso =
      RegExp(r'\b(20\d\d)-(\d{1,2})-(\d{1,2})(?::(\d\d):(\d\d))?').firstMatch(text);
  if (iso != null) {
    int y = int.parse(iso.group(1)!), m = int.parse(iso.group(2)!);
    int d = int.parse(iso.group(3)!);
    if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
      return DateTime(y, m, d, int.tryParse(iso.group(4) ?? "") ?? 0,
          int.tryParse(iso.group(5) ?? "") ?? 0);
    }
  }
  RegExpMatch? m = RegExp(
          r'\b(\d{1,2})[-/ ]([a-z]{3}|\d{1,2})[-/ ,]+(\d{4}|\d{2})\b',
          caseSensitive: false)
      .firstMatch(text);
  if (m == null) return null;
  int day = int.parse(m.group(1)!);
  String monthText = m.group(2)!.toLowerCase();
  int? month = int.tryParse(monthText) ?? _months[monthText];
  int year = int.parse(m.group(3)!);
  if (year < 100) year += 2000;
  if (month == null || month < 1 || month > 12 || day < 1 || day > 31) {
    return null;
  }
  return DateTime(year, month, day);
}

String _cleanMerchant(String raw) {
  String s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  s = s.replaceAll(RegExp(r'^(vpa|upi)\s+', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'^[*]+'), '');
  s = s.replaceAll(RegExp(r'[\s.,:;-]+$'), '');
  if (s.length > 40) s = s.substring(0, 40).trim();
  return s;
}

/// Times, dates and bare numbers are never merchants ("at 10:30:00").
bool _looksLikeNoise(String s) =>
    RegExp(r'^[\d\s:/.,-]+$').hasMatch(s) ||
    s.toLowerCase() == "na" || // HDFC's "At NA": payee not given
    RegExp(r'^\d{1,2}[:.]\d{2}').hasMatch(s);

/// "VPA ******2222@ybl (Sample general store)": the name in brackets.
final RegExp _vpaWithName = RegExp(
    r'vpa\s+\S+@\S+\s*\((?!upi\b|ref)([^)\d]*[a-z][^)\d]*)\)',
    caseSensitive: false);

bool _looksLikeOurAccount(String s) => RegExp(
        r'^(hdfc bank|your|a/c|acct|account|card|credit card)\b',
        caseSensitive: false)
    .hasMatch(s);

ParsedSms? parseBankSms(SmsMessage sms) {
  String body = sms.body;
  if (_notATransaction.hasMatch(body)) return null;
  RegExpMatch? amountMatch = _amount.firstMatch(body);
  if (amountMatch == null) return null;
  double? amount = double.tryParse(amountMatch.group(1)!.replaceAll(",", ""));
  if (amount == null || amount <= 0) return null;

  int creditAt = _creditWord.firstMatch(body)?.start ?? -1;
  int debitAt = _debitWord.firstMatch(body)?.start ?? -1;
  if (creditAt < 0 && debitAt < 0) return null;
  bool income = debitAt < 0 || (creditAt >= 0 && creditAt < debitAt);

  bool isCard = _cardWords.hasMatch(body);
  String? last4;
  String? paidCardLast4;
  bool cardBillPayment = false;
  RegExpMatch? acct = _acctLast4.firstMatch(body);
  if (isCard && acct != null && !income) {
    // Money left a bank account towards a credit card: a bill payment
    isCard = false;
    paidCardLast4 = _cardLast4.firstMatch(body)?.group(1);
    last4 = acct.group(1) ?? acct.group(2);
    cardBillPayment = true;
  } else if (isCard) {
    last4 = _cardLast4.firstMatch(body)?.group(1);
    cardBillPayment = income &&
        RegExp(r'payment|received towards', caseSensitive: false)
            .hasMatch(body);
  } else {
    RegExpMatch? a = _acctLast4.firstMatch(body);
    last4 = a?.group(1) ?? a?.group(2);
  }

  // The help-line tail ("Not You? ... SMS BLOCK to ...") confuses merchants.
  String head = body.split(RegExp(r'not you\??', caseSensitive: false)).first;
  List<RegExp> patterns = income
      ? _creditMerchant
      : isCard
          ? [_debitMerchant[1], ..._debitMerchant]
          : _debitMerchant;
  String? merchant;
  RegExpMatch? named = _vpaWithName.firstMatch(head);
  if (named != null) merchant = _cleanMerchant(named.group(1)!);
  for (RegExp r in merchant == null ? patterns : <RegExp>[]) {
    for (RegExpMatch match in r.allMatches(head)) {
      String candidate = _cleanMerchant(match.group(1) ?? "");
      if (candidate.length < 2 ||
          _looksLikeOurAccount(candidate) ||
          _looksLikeNoise(candidate)) continue;
      merchant = candidate;
      break;
    }
    if (merchant != null) break;
  }
  if (merchant == null) {
    if (isCard && income) {
      merchant = "Card payment";
    } else {
      merchant = income
          ? "Money received"
          : isCard
              ? "Card purchase"
              : "Bank debit";
    }
  }

  // Bank SMS usually carry a date but no time: keep the arrival time when
  // it's the same day.
  DateTime date = sms.receivedAt;
  DateTime? bodyDate = parseSmsBodyDate(body);
  if (bodyDate != null &&
      !(bodyDate.year == date.year &&
          bodyDate.month == date.month &&
          bodyDate.day == date.day) &&
      bodyDate.isBefore(date) &&
      date.difference(bodyDate).inDays < 60) {
    date = bodyDate;
  }

  return ParsedSms(
    smsId: sms.id,
    amount: amount,
    income: income,
    merchant: merchant,
    last4: last4,
    isCard: isCard,
    cardBillPayment: cardBillPayment ||
        (!income &&
            RegExp(r'\b(cred\.club|cred club|billdesk.*card|card ?bill|creditcard)\b',
                    caseSensitive: false)
                .hasMatch(body)),
    paidCardLast4: paidCardLast4,
    date: date,
    body: body,
  );
}
