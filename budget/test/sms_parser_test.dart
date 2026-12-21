import 'package:budget/struct/smsParser.dart';
import 'package:flutter_test/flutter_test.dart';

ParsedSms? p(String body, {DateTime? at}) => parseBankSms(SmsMessage(
      id: "1",
      sender: "JD-HDFCBK-S",
      body: body,
      receivedAt: at ?? DateTime(2026, 12, 20, 9, 15),
    ));

void main() {
  test("UPI sent from account", () {
    ParsedSms s = p("Sent Rs.39.00\nFrom HDFC Bank A/C *5641\nTo Teja stationary\nOn 18/12/26\nRef 700000000002\nNot You?\nCall 18002586161/SMS BLOCK UPI to 7308080808")!;
    expect(s.amount, 39);
    expect(s.income, false);
    expect(s.merchant, "Teja stationary");
    expect(s.accountKey, "acct:5641");
    expect(s.date, DateTime(2026, 12, 18));
  });

  test("UPI credit to account", () {
    ParsedSms s = p("Credit Alert!\nRs.1,250.00 credited to HDFC Bank A/c XX5641 on 20-12-26 from VPA ravi.k@axisbank (UPI 800000000001)")!;
    expect(s.amount, 1250);
    expect(s.income, true);
    expect(s.merchant, "ravi.k@axisbank");
    expect(s.accountKey, "acct:5641");
    expect(s.date.hour, 9); // same day keeps arrival time
  });

  test("salary deposit", () {
    ParsedSms s = p("Update! INR 85,000.00 deposited in HDFC Bank A/c XX5641 on 01-DEC-26 for NEFT Cr-CITI0000001-ACME SOFTWARE PVT LTD-RAM-CITIN26000001.Avl bal INR 1,00,000.00. Cheque deposits in A/C are subject to clearing",
        at: DateTime(2026, 12, 1, 11))!;
    expect(s.income, true);
    expect(s.amount, 85000);
    expect(s.merchant, "ACME SOFTWARE PVT LTD");
  });

  test("account debit with Info", () {
    ParsedSms s = p("UPDATE: INR 2,500.00 debited from HDFC Bank XX5641 on 19-DEC-26. Info: ACH D- TP ACH ICICIPRULIFE-1234567. Avl bal:INR 10,000.00")!;
    expect(s.income, false);
    expect(s.accountKey, "acct:5641");
    expect(s.merchant, "ACH D- TP ACH ICICIPRULIFE-1234567");
  });

  test("credit card spend", () {
    ParsedSms s = p("Spent Rs.1234.00 On HDFC Bank Card 9724 At AMAZON PAY INDIA On 2026-12-19:20:31:22 Bal Rs.50000.00 Not You? To Block+Reissue Call 18002586161/SMS BLOCK CC 9724 to 7308080808")!;
    expect(s.income, false);
    expect(s.isCard, true);
    expect(s.accountKey, "card:9724");
    expect(s.merchant, "AMAZON PAY INDIA");
    expect(s.date, DateTime(2026, 12, 19, 20, 31));
  });

  test("credit card spend, multi-line format", () {
    ParsedSms s = p("Spent INR 450.00\nHDFC Bank Card x6795\nAt SWIGGY\nOn 2026-12-20:08:02:11\nNot You? Call 18002586161")!;
    expect(s.accountKey, "card:6795");
    expect(s.merchant, "SWIGGY");
  });

  test("credit card UPI", () {
    ParsedSms s = p("Rs.250.00 debited from HDFC Bank Credit Card XX9724 towards UPI to VPA chai.point@ybl on 19-12-26. UPI Ref 6000001")!;
    expect(s.accountKey, "card:9724");
    expect(s.income, false);
    expect(s.merchant, "chai.point@ybl");
  });

  test("card bill payment received", () {
    ParsedSms s = p("DEAR CARDMEMBER, PAYMENT OF Rs. 5,000.00 RECEIVED TOWARDS YOUR CREDIT CARD ENDING WITH 9724 ON 19-12-26. YOUR AVAILABLE LIMIT IS NOW Rs.95,000.00")!;
    expect(s.income, true);
    expect(s.accountKey, "card:9724");
    expect(s.merchant, "Card payment");
    expect(s.cardBillPayment, true);
  });

  test("bank debit paying a credit card bill", () {
    ParsedSms s = p("Rs.12,000.00 debited from A/c XX5641 on 19-12-26 towards HDFC Bank Credit Card XX9724 payment. Not You? Call 18002586161")!;
    expect(s.income, false);
    expect(s.accountKey, "acct:5641");
    expect(s.cardBillPayment, true);
    expect(s.paidCardLast4, "9724");
  });

  test("CRED payment from account is a card bill", () {
    ParsedSms s = p("Sent Rs.5000.00\nFrom HDFC Bank A/C *5641\nTo CRED\nOn 19/12/26\nRef 123456789012\nVPA cred.club@axisb")!;
    expect(s.cardBillPayment, true);
  });

  test("ignores OTPs, declines, due reminders and mandates", () {
    expect(p("OTP is 123456 for txn of Rs.500.00 at AMAZON on HDFC Bank Card 9724"), isNull);
    expect(p("TXN DECLINED: Rs.2399.00 on 18-12-2026 at CLAUDE on HDFC Bank Credit Card 6795. Reason: Intl usage disabled"), isNull);
    expect(p("Payment of Rs.12,000.00 for HDFC Bank Credit Card XX9724 is due on 25-12-26. Minimum amount due Rs.600"), isNull);
    expect(p("Rs.499.00 will be debited from your HDFC Bank A/c XX5641 on 22-12-26 towards NETFLIX e-mandate"), isNull);
  });

  group("HDFC alert emails", () {
    SmsMessage mail(String body) => SmsMessage(
        id: "mail:1",
        sender: "alerts@hdfcbank.bank.in",
        body: body,
        receivedAt: DateTime(2026, 12, 20, 19, 5));

    test("UPI debit from the account, name in brackets", () {
      ParsedSms? p = parseBankSms(mail(
          "Rs.54.00 is debited from your account ending 5641 towards VPA ******5636@ybl (Teja kirana general store) on 20-12-26. UPI transaction reference no.: 132448583419."));
      expect(p, isNotNull);
      expect(p!.amount, 54);
      expect(p.income, false);
      expect(p.isCard, false);
      expect(p.last4, "5641");
      expect(p.merchant, "Teja kirana general store");
    });

    test("UPI credit to the account", () {
      ParsedSms? p = parseBankSms(mail(
          "Rs. 500.00 is successfully credited to your account **5641 by VPA ravi@okaxis RAVI KUMAR on 20-12-26. Your UPI transaction reference number is 1234."));
      expect(p!.income, true);
      expect(p.last4, "5641");
      expect(p.merchant.toLowerCase(), contains("ravi"));
    });

    test("credit card spend, merchant not a time", () {
      ParsedSms? p = parseBankSms(mail(
          "Rs.1,234.00 has been debited from your HDFC Bank Credit Card ending 9724 towards AMAZON PAY INDIA on 20 Dec, 2026 at 10:30:00."));
      expect(p!.amount, 1234);
      expect(p.isCard, true);
      expect(p.last4, "9724");
      expect(p.merchant, "AMAZON PAY INDIA");
    });
  });
}
