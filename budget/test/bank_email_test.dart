import 'package:budget/struct/bankEmail.dart';
import 'package:budget/struct/smsParser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("HDFC alert email body is trimmed to the transaction and parsed", () {
    String email = """Dear Customer,

Greetings from HDFC Bank!

Rs.75.00 is debited from your account ending 1001 towards VPA ******2222@ybl (Sample general store) on 20-12-26.

UPI transaction reference no.: 100000000001.

If you did not authorize this transaction, please report it immediately by calling 18002586161.

Warm Regards,
HDFC Bank
Explore exclusive offers on your statement""";
    String body = focusOnTransaction(email);
    expect(body.startsWith("Rs.75.00"), true);
    expect(body.contains("offers"), false);
    ParsedSms? p = parseBankSms(SmsMessage(
        id: "mail:x",
        sender: "alerts@hdfcbank.bank.in",
        body: body,
        receivedAt: DateTime(2026, 12, 20, 18, 0)));
    expect(p, isNotNull);
    expect(p!.amount, 75);
    expect(p.merchant, "Sample general store");
    expect(p.accountKey, "acct:1001");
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
Rs.30.00 has been debited from your RuPay Credit Card (ending 3003)
Paid to ******1111@ybl
Date: 20-12-26
UPI Transaction Reference Number: 100000000002""");
    expect(p, isNotNull);
    expect(p!.amount, 30);
    expect(p.income, false);
    expect(p.accountKey, "card:3003");
    expect(p.merchant, "1111@ybl");
  });

  test("account UPI email with payee name", () {
    ParsedSms? p = fromEmail("""Dear Customer,

Greetings from HDFC Bank!

Rs.900.00 is debited from your account ending 1001 towards VPA **********12-3@okicici (SAMPLE PAYEE NAME) on 20-12-26.

UPI transaction reference no.: 100000000003.""");
    expect(p!.amount, 900);
    expect(p.accountKey, "acct:1001");
    expect(p.merchant, "SAMPLE PAYEE NAME");
  });
}
