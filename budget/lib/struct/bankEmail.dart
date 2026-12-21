import 'package:budget/struct/settings.dart';
import 'package:budget/struct/smsParser.dart';
import 'package:enough_mail/enough_mail.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Reads bank alert emails (e.g. alerts@hdfcbank.bank.in) from Gmail over
/// IMAP with an app password, and turns them into the same messages the
/// SMS importer understands. Everything stays on the phone: the password
/// lives in Android's encrypted storage, never in the app's backups.

const FlutterSecureStorage _storage = FlutterSecureStorage();
const String _emailKey = "bankEmailAddress";
const String _passwordKey = "bankEmailAppPassword";

class BankEmailAccount {
  const BankEmailAccount(this.email, this.appPassword);
  final String email;
  final String appPassword;

  String get host {
    String domain = email.split("@").last.toLowerCase();
    if (domain == "outlook.com" || domain == "hotmail.com" || domain == "live.com") {
      return "outlook.office365.com";
    }
    if (domain.startsWith("yahoo.")) return "imap.mail.yahoo.com";
    return "imap.gmail.com";
  }
}

Future<BankEmailAccount?> loadBankEmailAccount() async {
  try {
    String? email = await _storage.read(key: _emailKey);
    String? password = await _storage.read(key: _passwordKey);
    if (email == null || password == null || email.isEmpty) return null;
    return BankEmailAccount(email, password);
  } catch (e) {
    return null;
  }
}

Future<void> saveBankEmailAccount(BankEmailAccount account) async {
  await _storage.write(key: _emailKey, value: account.email.trim());
  await _storage.write(
      key: _passwordKey, value: account.appPassword.replaceAll(" ", ""));
}

Future<void> forgetBankEmailAccount() async {
  await _storage.delete(key: _emailKey);
  await _storage.delete(key: _passwordKey);
}

String _imapDate(DateTime d) {
  const months = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
  ];
  return "${d.day}-${months[d.month - 1]}-${d.year}";
}

/// FROM "a" or FROM "b" or ... in IMAP's prefix notation.
String _fromCriteria(List<String> senders) {
  List<String> parts = senders.map((s) => 'FROM "${s.replaceAll('"', '')}"').toList();
  String out = parts.last;
  for (int i = parts.length - 2; i >= 0; i--) {
    out = "OR ${parts[i]} $out";
  }
  return out;
}

/// Plain text of an email body, HTML stripped.
String emailBodyText(MimeMessage m) {
  String? text = m.decodeTextPlainPart();
  if (text == null || text.trim().isEmpty) {
    String html = m.decodeTextHtmlPart() ?? "";
    text = html
        .replaceAll(RegExp(r'<(style|script)[^>]*>.*?</\1>',
            caseSensitive: false, dotAll: true), " ")
        .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</tr>|</td>',
            caseSensitive: false), "\n")
        .replaceAll(RegExp(r'<[^>]+>'), " ")
        .replaceAll("&nbsp;", " ")
        .replaceAll("&amp;", "&")
        .replaceAll("&#8377;", "₹")
        .replaceAll("&#x20B9;", "₹")
        .replaceAll("&rsquo;", "'")
        .replaceAll(RegExp(r'&#\d+;|&[a-z]+;'), " ");
  }
  return text;
}

/// Keeps only the transaction sentence(s): bank emails have greetings and
/// footers ("offers", "statement", ...) that would confuse the parser.
String focusOnTransaction(String text) {
  String flat = text.replaceAll(RegExp(r'[ \t\r]+'), " ");
  flat = flat.replaceAll(RegExp(r'\n\s*\n+'), "\n").trim();
  RegExpMatch? amount =
      RegExp(r'(?:rs\.?|inr|₹)\s*[\d,]+', caseSensitive: false).firstMatch(flat);
  if (amount == null) return flat.length > 400 ? flat.substring(0, 400) : flat;
  int start = [
    flat.lastIndexOf("\n", amount.start) + 1,
    flat.lastIndexOf("! ", amount.start) + 2,
  ].reduce((a, b) => a > b ? a : b);
  if (start > amount.start) start = amount.start;
  String rest = flat.substring(start);
  RegExpMatch? footer = RegExp(
          r'(if you (?:did not|have not)|warm regards|regards,|not you\?|for more details|this is a system|please (?:call|do not)|disclaimer)',
          caseSensitive: false)
      .firstMatch(rest);
  if (footer != null) rest = rest.substring(0, footer.start);
  if (rest.length > 400) rest = rest.substring(0, 400);
  return rest.replaceAll("\n", " ").trim();
}

/// Bank alert emails from the last [days] days, newest first.
Future<List<SmsMessage>> fetchBankEmails({
  int days = 3,
  int limit = 150,
  BankEmailAccount? account,
}) async {
  account ??= await loadBankEmailAccount();
  if (account == null) return [];
  List<String> senders =
      ((appStateSettings["emailSenderFilter"] as String?) ?? "hdfcbank")
          .split(",")
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
  if (senders.isEmpty) senders = ["hdfcbank"];

  ImapClient client = ImapClient(
    defaultResponseTimeout: Duration(seconds: 30),
  );
  List<SmsMessage> out = [];
  try {
    await client.connectToServer(account.host, 993, isSecure: true);
    await client.login(account.email, account.appPassword);
    await client.selectInbox();
    String since = _imapDate(DateTime.now().subtract(Duration(days: days)));
    SearchImapResult found = await client.uidSearchMessages(
        searchCriteria: "${_fromCriteria(senders)} SINCE $since");
    List<int> uids = found.matchingSequence?.toList() ?? [];
    if (uids.isEmpty) return [];
    uids.sort();
    if (uids.length > limit) uids = uids.sublist(uids.length - limit);
    FetchImapResult fetched = await client.uidFetchMessages(
        MessageSequence.fromIds(uids, isUid: true), "BODY.PEEK[]");
    for (MimeMessage m in fetched.messages) {
      String id = m.getHeaderValue("message-id")?.trim() ??
          "${account.email}:${m.uid}";
      String body = focusOnTransaction(emailBodyText(m));
      if (body.isEmpty) continue;
      out.add(SmsMessage(
        id: "mail:" + id,
        sender: m.from?.isNotEmpty == true ? m.from!.first.email : "email",
        body: body,
        receivedAt: (m.decodeDate() ?? DateTime.now()).toLocal(),
      ));
    }
  } finally {
    try {
      await client.logout();
    } catch (_) {}
    try {
      await client.disconnect();
    } catch (_) {}
  }
  out.sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
  return out;
}
