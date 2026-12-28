import 'package:budget/database/tables.dart';
import 'package:budget/struct/smartCategoriser.dart';
import 'package:flutter_test/flutter_test.dart';

TransactionCategory category(String pk, String name, {String? mainPk}) =>
    TransactionCategory(
      categoryPk: pk,
      name: name,
      dateCreated: DateTime(2026, 1, 1),
      order: 0,
      income: false,
      mainCategoryPk: mainPk,
    );

SmartCategoryInput input(String title, {double amount = 250, int hour = 13}) =>
    SmartCategoryInput(
      title: title,
      amount: amount,
      income: false,
      date: DateTime(2026, 12, 16, hour),
    );

void main() {
  late SmartCategoriser c;
  setUp(() {
    c = SmartCategoriser();
    c.categories = [
      category("dining", "Dining"),
      category("groceries", "Groceries"),
      category("shopping", "Shopping"),
      category("amazon", "Amazon", mainPk: "shopping"),
      category("transit", "Transit"),
    ];
  });

  test("starter rules match category names before any history", () {
    SmartCategorySuggestion? s = c.suggest(input("Swiggy order 1234"));
    expect(s?.categoryPk, "dining");
    expect(s?.source, SmartSuggestionSource.keywordRule);
  });

  test("your history beats the starter rules", () {
    // You file Swiggy under Groceries (Instamart), not Dining
    for (int i = 0; i < 3; i++) {
      c.learn(input("Swiggy"), "groceries", null);
    }
    SmartCategorySuggestion? s = c.suggest(input("SWIGGY"));
    expect(s?.categoryPk, "groceries");
    expect(s!.confidence, greaterThan(0.7));
  });

  test("learns subcategories", () {
    c.learn(input("Amazon pay", amount: 1200), "shopping", "amazon");
    c.learn(input("Amazon", amount: 800), "shopping", "amazon");
    c.learn(input("Uber trip"), "transit", null);
    SmartCategorySuggestion? s = c.suggest(input("amazon"));
    expect(s?.categoryPk, "shopping");
    expect(s?.subCategoryPk, "amazon");
  });

  test("model generalises from shared words to new titles", () {
    c.learn(input("Uber auto"), "transit", null);
    c.learn(input("Uber cab office"), "transit", null);
    c.learn(input("Rapido bike"), "transit", null);
    c.learn(input("Dmart"), "groceries", null);
    SmartCategorySuggestion? s = c.suggest(input("cab to airport"));
    expect(s?.categoryPk, "transit");
    expect(s?.source, SmartSuggestionSource.learnedModel);
  });

  test("ignores deleted categories and blank titles", () {
    c.learn(input("Gym"), "deleted-category", null);
    expect(c.suggest(input("Gym")), isNull);
    expect(c.suggest(input(" ")), isNull);
  });

  test("your rules beat history and the model", () {
    for (int i = 0; i < 3; i++) {
      c.learn(input("Foodcourt"), "groceries", null);
    }
    c.userRules = {"foodcourt": "dining", "amazon prime": "shopping|amazon"};
    SmartCategorySuggestion? s = c.suggest(input("FOODCOURT order 12"));
    expect(s?.categoryPk, "dining");
    expect(s?.source, SmartSuggestionSource.yourRule);
    expect(c.suggest(input("Amazon Prime renewal"))?.subCategoryPk, "amazon");
  });

  test("same place, different amount and time: different subcategory", () {
    c.categories.addAll([
      category("tea", "Tea", mainPk: "dining"),
      category("lunch", "Lunch", mainPk: "dining"),
    ]);
    SmartCategoryInput at(double amount, int hour) => SmartCategoryInput(
          title: "Sri Sai",
          payee: "SRI SAI",
          amount: amount,
          income: false,
          date: DateTime(2026, 12, 16, hour),
        );
    for (int i = 0; i < 3; i++) {
      c.learn(at(20, 8), "dining", "tea");
      c.learn(at(160, 13), "dining", "lunch");
    }
    expect(c.suggest(at(22, 8))?.subCategoryPk, "tea");
    expect(c.suggest(at(150, 13))?.subCategoryPk, "lunch");
  });

  test("the bank's payee still helps after you change the title", () {
    c.learn(
        SmartCategoryInput(
            title: "Vegetables",
            payee: "RAMESH K",
            amount: 100,
            income: false,
            date: DateTime(2026, 12, 16, 18)),
        "groceries",
        null);
    SmartCategorySuggestion? s = c.suggest(SmartCategoryInput(
        title: "RAMESH K",
        payee: "RAMESH K",
        amount: 110,
        income: false,
        date: DateTime(2026, 12, 18, 18)));
    expect(s?.categoryPk, "groceries");
  });
}
