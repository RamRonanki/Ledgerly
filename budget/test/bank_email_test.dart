import 'package:budget/struct/bankEmail.dart';
import 'package:budget/struct/smsParser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("HDFC alert email body is trimmed to the transaction and parsed", () {
    String email = """Dear Customer,

Greetings from HDFC Bank!

Rs.54.00 is debited from your account ending 5641 towards VPA ******5636@ybl (Teja kirana general store) on 20-12-26.

UPI transaction reference no.: 132448583419.

If you did not authorize this transaction, please report it immediately by calling 18002586161.

Warm Regards,
HDFC Bank
Explore exclusive offers on your statement""";
    String body = focusOnTransaction(email);
    expect(body.startsWith("Rs.54.00"), true);
    expect(body.contains("offers"), false);
    ParsedSms? p = parseBankSms(SmsMessage(
        id: "mail:x",
        sender: "alerts@hdfcbank.bank.in",
        body: body,
        receivedAt: DateTime(2026, 12, 20, 18, 0)));
    expect(p, isNotNull);
    expect(p!.amount, 54);
    expect(p.merchant, "Teja kirana general store");
    expect(p.accountKey, "acct:5641");
  });

  ParsedSms? fromEmail(String email) => parseBankSms(SmsMessage(
      id: "mail:y",
      sender: "alerts@hdfcbank.bank.in",
      body: focusOnTransaction(email),
      receivedAt: DateTime(2026, 12, 20, 21, 0)));

  test("RuPay credit card UPI email", () {
    ParsedSms? p = fromEmail("""Dear Customer,

Greetings from HDFC Bank!

We're sharing this alert to help you quickly check a recent UPI transaction made using your RuPay Credit Card.

Transaction Details:
Rs.20.00 has been debited from your RuPay Credit Card (ending 6795)
Paid to ******5323@ybl
Date: 20-12-26
UPI Transaction Reference Number: 426996908955""");
    expect(p, isNotNull);
    expect(p!.amount, 20);
    expect(p.income, false);
    expect(p.accountKey, "card:6795");
    expect(p.merchant, "5323@ybl");
  });

  test("account UPI email with payee name", () {
    ParsedSms? p = fromEmail("""Dear Customer,

Greetings from HDFC Bank!

Rs.1000.00 is debited from your account ending 5641 towards VPA **********25-2@okicici (GOLLAPALLI HARI PRIYA) on 20-12-26.

UPI transaction reference no.: 819361957416.""");
    expect(p!.amount, 1000);
    expect(p.accountKey, "acct:5641");
    expect(p.merchant, "GOLLAPALLI HARI PRIYA");
  });
}
