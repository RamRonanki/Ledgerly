import 'package:budget/struct/titleSuggester.dart';
import 'package:flutter_test/flutter_test.dart';

TitleExample paid(String title, double amount, int hour,
        {int day = 10, String payee = "SRI SAI STORES"}) =>
    TitleExample(
      payee: payee,
      title: title,
      amount: amount,
      income: false,
      date: DateTime(2026, 12, day, hour, 10),
    );

void main() {
  String? ask(TitleSuggester t, double amount, int hour,
          {String payee = "Sri Sai Stores"}) =>
      t.suggest(
        payee: payee,
        amount: amount,
        income: false,
        date: DateTime(2026, 12, 20, hour, 30),
      );

  test("one title is not copied to every payment to the same place", () {
    TitleSuggester t = TitleSuggester(
      examples: [paid("Morning tea", 20, 8)],
      oldNames: {"sri sai stores": "Morning tea"},
    );
    expect(ask(t, 20, 9), "Morning tea");
    expect(ask(t, 180, 13), isNull, reason: "different amount");
    expect(ask(t, 20, 18), isNull, reason: "different time");
  });

  test("tells apart several habits at one place", () {
    TitleSuggester t = TitleSuggester(examples: [
      paid("Morning tea", 20, 8),
      paid("Lunch", 150, 13),
      paid("Evening snacks", 25, 18),
    ]);
    expect(ask(t, 22, 8), "Morning tea");
    expect(ask(t, 160, 13), "Lunch");
    expect(ask(t, 25, 19), "Evening snacks");
  });

  test("no guess when look-alike payments had different titles", () {
    TitleSuggester t = TitleSuggester(
        examples: [paid("Tea", 20, 8), paid("Biscuits", 20, 8, day: 11)]);
    expect(ask(t, 20, 8), isNull);
  });

  test("rent keeps its title at any hour", () {
    TitleSuggester t = TitleSuggester(examples: [paid("Rent", 8000, 9)]);
    expect(ask(t, 8000, 21), "Rent");
  });

  test("a name chosen for every payment always applies", () {
    TitleSuggester t =
        TitleSuggester(alwaysNames: {"sri sai stores": "Sai Stores"});
    expect(ask(t, 5, 3), "Sai Stores");
  });

  test("old names only replace unreadable payees", () {
    TitleSuggester t = TitleSuggester(
        oldNames: {"*3333@axl": "Asha", "sri sai stores": "Tea"});
    expect(ask(t, 500, 10, payee: "*3333@axl"), "Asha");
    expect(ask(t, 500, 10), isNull);
  });

  test("an old name isn't copied once you've used other titles", () {
    TitleSuggester t = TitleSuggester(
        oldNames: {"abcd@pty": "Milk"},
        examples: [paid("Coconut", 40, 10, payee: "abcd@pty")]);
    expect(ask(t, 15, 17, payee: "abcd@pty"), isNull);
  });

  test("payments without a payee never share titles", () {
    TitleSuggester t =
        TitleSuggester(examples: [paid("Gas", 900, 9, payee: "Bank debit")]);
    expect(ask(t, 900, 9, payee: "Bank debit"), isNull);
  });
}
