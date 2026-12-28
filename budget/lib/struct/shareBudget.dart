import 'dart:async';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/transactionEntry/swipeToSelectTransactions.dart';
import 'package:flutter/material.dart';

/// Cashew could share budgets through its own Firebase server. Ledgerly has
/// no server, so these do nothing; the database columns stay so existing
/// data and backups keep working.
Future<bool> shareBudget(Budget? budgetToShare, context) async => false;
Future<bool> removedSharedFromBudget(Budget sharedBudget) async => false;
Future<bool> leaveSharedBudget(Budget sharedBudget) async => false;
Future<bool> addMemberToBudget(
        String sharedKey, String member, Budget budget) async =>
    false;
Future<bool> removeMemberFromBudget(
        String sharedKey, String member, Budget budget) async =>
    false;
Future<dynamic> getMembersFromBudget(String sharedKey, Budget budget) async =>
    null;
Future<bool> getCloudBudgets() async => false;
Future<bool> syncPendingQueueOnServer() async => false;
Future<bool> sendTransactionSet(Transaction transaction, Budget budget) async =>
    false;
Future<bool> sendTransactionAdd(Transaction transaction, Budget budget) async =>
    false;
Future<bool> sendTransactionDelete(
        Transaction transaction, Budget budget) async =>
    false;
Future<bool> updateTransactionOnServerAfterChangingCategoryInformation(
        TransactionCategory category) async =>
    false;

class SharedBudgetRefresh extends StatefulWidget {
  const SharedBudgetRefresh(
      {required this.child, required this.scrollController, super.key});
  final Widget child;
  final ScrollController scrollController;

  @override
  State<SharedBudgetRefresh> createState() => _SharedBudgetRefreshState();
}

class _SharedBudgetRefreshState extends State<SharedBudgetRefresh> {
  double totalDragY = 0;
  bool swipeDownToRefresh = false;

  _onPointerMove(PointerMoveEvent ptr) {
    // want to make sure user isn't selecting transactions
    if (swipeDownToRefresh && selectingTransactionsActive == 0) {
      totalDragY = totalDragY + ptr.delta.dy;
    }
  }

  _onPointerUp(PointerUpEvent event) {
    if (totalDragY > 125 && swipeDownToRefresh) {
      _refreshBudgets();
    }
    totalDragY = 0;
  }

  _onPointerDown(PointerDownEvent event) {
    if (widget.scrollController.offset != 0) {
      swipeDownToRefresh = false;
    } else {
      swipeDownToRefresh = true;
    }
  }

  _refreshBudgets() async {
    print(appStateSettings["currentUserEmail"]);
    if (appStateSettings["currentUserEmail"] != "") {
      runAllCloudFunctions(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
        onPointerMove: (ptr) => {_onPointerMove(ptr)},
        onPointerUp: (ptr) => {_onPointerUp(ptr)},
        onPointerDown: (ptr) => {_onPointerDown(ptr)},
        behavior: HitTestBehavior.opaque,
        child: widget.child);
  }
}
