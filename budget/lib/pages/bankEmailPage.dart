import 'package:budget/colors.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/smsImportPage.dart';
import 'package:budget/struct/bankEmail.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/smsParser.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Connect a mailbox (Gmail app password) so bank alert emails are
/// imported alongside bank SMS.
class BankEmailPage extends StatefulWidget {
  const BankEmailPage({super.key});

  @override
  State<BankEmailPage> createState() => _BankEmailPageState();
}

class _BankEmailPageState extends State<BankEmailPage> {
  BankEmailAccount? account;
  String email = "";
  String password = "";
  bool busy = false;
  String? result;
  bool resultOk = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(Duration.zero, () async {
      account = await loadBankEmailAccount();
      if (mounted) setState(() {});
    });
  }

  Future<void> test(BankEmailAccount a) async {
    setState(() {
      busy = true;
      result = null;
    });
    try {
      List<SmsMessage> mails = await fetchBankEmails(days: 7, account: a);
      int transactions = mails.where((m) => parseBankSms(m) != null).length;
      resultOk = true;
      result = "email-test-ok".tr(namedArgs: {
        "emails": mails.length.toString(),
        "transactions": transactions.toString(),
      });
    } catch (e) {
      resultOk = false;
      String msg = e.toString();
      result = RegExp(r'auth|login|credential|invalid', caseSensitive: false)
              .hasMatch(msg)
          ? "email-test-login-failed".tr()
          : "email-test-failed".tr(namedArgs: {"error": msg});
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> connect() async {
    if (!email.contains("@") || password.replaceAll(" ", "").length < 8) {
      setState(() {
        resultOk = false;
        result = "email-need-details".tr();
      });
      return;
    }
    BankEmailAccount a = BankEmailAccount(email.trim(), password);
    await test(a);
    if (resultOk) {
      await saveBankEmailAccount(a);
      account = await loadBankEmailAccount();
      if (mounted) setState(() {});
    }
  }

  Widget para(String text, {bool light = true}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        child: TextFont(
          text: text,
          fontSize: 14,
          maxLines: 12,
          textColor: light ? getColor(context, "textLight") : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "bank-emails".tr(),
      dragDownToDismiss: true,
      listWidgets: [
        para("bank-emails-intro".tr()),
        if (account != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.mark_email_read_rounded,
                    color: Theme.of(context).colorScheme.primary),
                SizedBox(width: 12),
                Expanded(
                  child: TextFont(
                    text: "email-connected"
                        .tr(namedArgs: {"email": account!.email}),
                    fontSize: 16,
                    maxLines: 2,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Button(
                    label: "email-check-now".tr(),
                    onTap: busy ? () {} : () => test(account!),
                  ),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Button(
                    label: "email-disconnect".tr(),
                    color: Theme.of(context).colorScheme.errorContainer,
                    textColor: Theme.of(context).colorScheme.onErrorContainer,
                    onTap: () async {
                      await forgetBankEmailAccount();
                      account = null;
                      result = null;
                      setState(() {});
                    },
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
            child: Button(
              label: "email-open-import".tr(),
              onTap: () => pushRoute(context, SmsImportPage()),
            ),
          ),
        ] else ...[
          para("bank-emails-steps".tr(), light: false),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () =>
                    openUrl("https://myaccount.google.com/apppasswords"),
                icon: Icon(Icons.open_in_new_rounded),
                label: Text("email-get-app-password".tr()),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
            child: TextInput(
              labelText: "email-address".tr(),
              keyboardType: TextInputType.emailAddress,
              padding: EdgeInsets.zero,
              onChanged: (t) => email = t,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
            child: TextInput(
              labelText: "email-app-password".tr(),
              obscureText: true,
              padding: EdgeInsets.zero,
              onChanged: (t) => password = t,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Button(
              label: busy ? "email-checking".tr() : "email-connect".tr(),
              onTap: busy ? () {} : connect,
              expandedLayout: true,
            ),
          ),
        ],
        if (busy)
          Padding(
            padding: const EdgeInsets.all(10),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (result != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: TextFont(
              text: result!,
              fontSize: 15,
              maxLines: 6,
              textColor: resultOk
                  ? getColor(context, "incomeAmount")
                  : getColor(context, "expenseAmount"),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(left: 20, right: 20, top: 20),
          child: TextFont(
              text: "email-senders".tr(),
              fontSize: 16,
              fontWeight: FontWeight.bold),
        ),
        para("email-senders-description".tr()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: TextInput(
            labelText: "hdfcbank",
            initialValue: appStateSettings["emailSenderFilter"] ?? "hdfcbank",
            padding: EdgeInsets.zero,
            onChanged: (t) => updateSettings("emailSenderFilter",
                t.trim().isEmpty ? "hdfcbank" : t.trim(),
                updateGlobalState: false),
          ),
        ),
        para("bank-emails-privacy".tr()),
        SizedBox(height: 40),
      ],
    );
  }
}
