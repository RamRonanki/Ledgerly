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
}
