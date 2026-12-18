import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/bloc/transactionDialog_bloc.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/dialogs/transactiondialog.dart';
import 'package:splizz/ui/widgets/customDialog.dart';
import 'package:splizz/ui/widgets/dismissTile.dart';
import 'package:splizz/ui/widgets/transactionMemberBar.dart';
import 'package:splizz/ui/widgets/transactionPieChart.dart';

class TransactionTileController extends ExpansibleController {
  final _showPieChart = ValueNotifier<bool?>(null);

  @override
  void collapse() {
    super.collapse();
    _showPieChart.value = null;
  }

  @override
  void dispose() {
    _showPieChart.dispose();
    super.dispose();
  }
}

class TransactionListControllers {
  final _transactions = <String, TransactionTileController>{};
  final _payoffs = <(String, bool), ExpansibleController>{};

  TransactionTileController transaction(String id) =>
      _transactions.putIfAbsent(id, TransactionTileController.new);

  ExpansibleController payoff(String id, {required bool initiallyExpanded}) =>
      _payoffs.putIfAbsent((id, initiallyExpanded), () {
        final controller = ExpansibleController();
        if (initiallyExpanded) controller.expand();
        return controller;
      });

  Iterable<TransactionTileController> get transactions => _transactions.values;

  void dispose() {
    for (final controller in _transactions.values) {
      controller.dispose();
    }
    for (final controller in _payoffs.values) {
      controller.dispose();
    }
  }
}

class TransactionList extends StatelessWidget {
  const TransactionList({
    super.key,
    required this.item,
    required this.context,
    required this.expansionControllers,
    this.isSearching = false,
    this.query = '',
  });

  final Item item;
  final BuildContext context;
  final TransactionListControllers expansionControllers;
  final bool isSearching;
  final String query;

  bool _matchesQuery(Transaction transaction) =>
      query.isEmpty ||
      transaction.description.toLowerCase().contains(query);

  bool _isPayoff(Transaction transaction) =>
      transaction.description == 'payoff' && transaction.memberId == null;

  void showTransactionEditDialog(Item item, Transaction transaction, BuildContext context) async {
    final cubit = context.read<DetailViewCubit>();

    showDialog(
      useSafeArea: false,
      context: context, 
      barrierDismissible: true,
      builder: (_) {
        return SafeArea(
          top: true,
          bottom: false,
          child: BlocProvider(
            create: (context) => TransactionDialogCubit.edit(cubit, item, transaction),
            child: TransactionDialog(edit: true)
          ),
        );
      },
    );
  }

  Widget _transactionRow(
    BuildContext context,
    Transaction transaction,
  ) {
    final row = TransactionTile(
      controller: expansionControllers.transaction(transaction.id),
      groupControllers: expansionControllers.transactions,
      item: item,
      transaction: transaction,
      context: context,
      onPressed: () => showTransactionEditDialog(item, transaction, context),
    );

    if (transaction.deleted || !item.owner) {
      return Container(
        key: ValueKey(transaction.id),
        margin: const EdgeInsets.only(bottom: 5),
        child: row,
      );
    }

    return DismissTile(
      key: ValueKey(transaction.id),
      id: transaction.id,
      context: context,
      onPressed: () =>
          context.read<DetailViewCubit>().deleteTransaction(transaction),
      child: row,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    final payoffMatches = <String, List<Transaction>>{};
    if (isSearching) {
      for (final transaction in item.history.reversed) {
        final payoffId = transaction.payoffId;
        if (payoffId != null && _matchesQuery(transaction)) {
          payoffMatches.putIfAbsent(payoffId, () => []).add(transaction);
        }
      }
    }

    final transactions = item.history.reversed.where((transaction) {
      return transaction.payoffId == null &&
          (_matchesQuery(transaction) ||
              (_isPayoff(transaction) &&
                  payoffMatches.containsKey(transaction.id)));
    }).toList();

    return Expanded(
      flex: 50,
      child: Container(
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            border: Border.all(style: BorderStyle.none),
            borderRadius: const BorderRadius.all(Radius.circular(25)),
          ),
          margin: const EdgeInsets.all(10),
          child: RefreshIndicator(
            onRefresh: () => cubit.fetchData(),
            child: transactions.isEmpty
                ? ListView(
                    physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics()),
                    padding: EdgeInsets.symmetric(
                        vertical: query.isEmpty
                            ? MediaQuery.sizeOf(context).height / 4
                            : 24),
                    children: [
                        Center(
                          child: Text(
                            query.isEmpty
                                ? noTransactionsInList
                                : noMatchingTransactions,
                            style: const TextStyle(fontSize: 20),
                          ),
                        ),
                      ])
                : ListView.builder(
                    padding: const EdgeInsets.all(10),
                    physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics()),
                    shrinkWrap: false,
                    itemCount: transactions.length,
                    itemBuilder: (context, i) {
                      final transaction = transactions[i];

                      if (_isPayoff(transaction)) {
                        if (isSearching) {
                          final matches = payoffMatches[transaction.id] ??
                              const <Transaction>[];
                          final initiallyExpanded =
                              query.isNotEmpty && matches.isNotEmpty;
                          return _SearchPayoffTile(
                            key: ValueKey((transaction.id, initiallyExpanded)),
                            payoff: transaction,
                            controller: expansionControllers.payoff(
                              transaction.id,
                              initiallyExpanded: initiallyExpanded,
                            ),
                            emptyMessage: query.isEmpty
                                ? noTransactionsInList
                                : noMatchingTransactions,
                            rows: [
                              for (final match in matches)
                                _transactionRow(context, match),
                            ],
                          );
                        }
                        return PayoffTile(transaction: transaction);
                      }

                      return _transactionRow(context, transaction);
                    },
                  ),
          )),
    );
  }
}

class _SearchPayoffTile extends StatelessWidget {
  const _SearchPayoffTile({
    super.key,
    required this.payoff,
    required this.controller,
    required this.emptyMessage,
    required this.rows,
  });

  final Transaction payoff;
  final ExpansibleController controller;
  final String emptyMessage;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return Expansible(
      controller: controller,
      maintainState: false,
      headerBuilder: (context, animation) => Semantics(
        expanded: controller.isExpanded,
        child: PayoffTile(
          transaction: payoff,
          onTap: controller.toggle,
          trailingIcon: controller.isExpanded
              ? Icons.keyboard_arrow_up
              : Icons.keyboard_arrow_down,
        ),
      ),
      expansibleBuilder: (context, header, body, animation) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: controller.isExpanded
              ? Theme.of(context).colorScheme.surfaceContainerHigh
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [header, body],
        ),
      ),
      bodyBuilder: (context, animation) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Column(
          children: rows.isEmpty
              ? [ListTile(dense: true, title: Text(emptyMessage))]
              : rows,
        ),
      ),
    );
  }
}

// coverage:ignore-start
/// Retained for the expandable settlement layout that shows its expenses inline.
/// The transaction list currently uses [PayoffTile] for settlement rows.
class PayoffExpansionListTile extends StatelessWidget {
  const PayoffExpansionListTile({
    super.key,
    required this.payoffExController,
    required this.exController,
    required this.item,
    required this.payoff,
    required this.index,
    required this.context,
    required this.onEditPressed,
  });

  final List<List<TransactionTileController>> payoffExController;
  final List<ExpansibleController> exController;
  final Item item;
  final Transaction payoff;
  final dynamic index;
  final BuildContext context;
  final VoidCallback onEditPressed;

  Future<bool?> showDismissDialog(transaction, BuildContext context, {List<Transaction>? payoffTransactions}) async {
    final cubit = context.read<DetailViewCubit>();

    return await showDialog(
      context: context,
      builder: (BuildContext context) {
        return CustomDialog(
          title: dismissDialogTitle,
          content: Text(
            dismissDialogText,
            style: TextStyle(fontSize: 20),
          ),
          onConfirmed: () => cubit.deleteTransaction(transaction, payoffTransactions: payoffTransactions),
        );
      },
    ) as bool?;
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    final transactions = item.history.where((Transaction e) => e.payoffId == payoff.id).toList();

    while (payoffExController.length <= index) {
      payoffExController.add([]);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Container(
        margin: const EdgeInsets.only(bottom: 5),
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.all(Radius.circular(20)),
          color: Color.fromARGB(255, 64, 64, 88),
        ),
        child: ExpansionTile(
          clipBehavior: Clip.hardEdge,
          maintainState: true,
          controller: exController[index],
          onExpansionChanged: (value) => exController[index].isExpanded
              ? exController.where((e) => e != exController[index]).forEach((e) => e.collapse())
              : payoffExController[index].forEach((e) => e.collapse()),
          dense: true,
          minTileHeight: 10,
          shape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 0),
          childrenPadding: const EdgeInsets.all(0),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(payoffDialogTitle),
              Text(payoff.formatDate())
            ],
          ),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                IconButton(
                  onPressed: () => showDismissDialog(payoff, context, payoffTransactions: transactions),
                  icon: const Icon(
                    Icons.delete,
                  ),
                ),
                IconButton(
                  onPressed: () => cubit.showPastPayoffDialog(payoff.id),
                  icon: const Icon(
                    Icons.handshake,
                  ),
                )
              ],
            ),
            ListView.builder(
              padding: const EdgeInsets.fromLTRB(0, 5, 0, 0),
              physics: const BouncingScrollPhysics(),
              shrinkWrap: true,
              itemCount: transactions.length,
              itemBuilder: (context, i) {
                while (payoffExController[index].length <= i) {
                  payoffExController[index].add(TransactionTileController());
                }

                Transaction transaction = transactions[transactions.length - 1 - i];
                return Container(
                  margin: EdgeInsets.only(bottom: i != transactions.length - 1 ? 5 : 0, left: 0, right: 0),
                  child: TransactionTile(
                    controller: payoffExController[index][i],
                    groupControllers: payoffExController[index],
                    item: item,
                    transaction: transaction,
                    context: context,
                    onPressed: onEditPressed,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

// coverage:ignore-end

class TransactionTile extends StatelessWidget {
  const TransactionTile({
    super.key,
    required this.controller,
    required this.groupControllers,
    required this.item,
    required this.transaction,
    required this.context,
    required this.onPressed,
  });

  final TransactionTileController controller;
  final Iterable<ExpansibleController> groupControllers;
  final Item item;
  final Transaction transaction;
  final BuildContext context;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final shares = transaction.operations.skip(1);
    final hasUnequalShares =
        shares.map((share) => share.value.abs().toStringAsFixed(2)).toSet().length > 1;

    return ValueListenableBuilder<bool?>(
      valueListenable: controller._showPieChart,
      builder: (context, selection, _) => _buildTile(
        context,
        showPieChart: selection ?? hasUnequalShares,
        canShowPieChart: shares.isNotEmpty,
      ),
    );
  }

  Widget _buildTile(
    BuildContext context, {
    required bool showPieChart,
    required bool canShowPieChart,
  }) {
    Color color = Color(item.members.firstWhere((m) => m.id == transaction.memberId).color);
    Color textColor = color.computeLuminance() > 0.2 ? Colors.black : Colors.white;

    List<Member> members = item.members.where((m) => transaction.operations.any((e) => e.memberId == m.id)).toList();

    return Container(
      clipBehavior: Clip.hardEdge,
      foregroundDecoration: transaction.deleted
        ? const BoxDecoration(
            color: Color(0x99000000),
            backgroundBlendMode: BlendMode.darken,
            borderRadius: BorderRadius.all(Radius.circular(20))
          )
        : null,
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.all(Radius.circular(20))),
      child: ExpansionTile(
        maintainState: true,
        controller: controller,
        onExpansionChanged: (expanded) {
          if (expanded) {
            for (final other in groupControllers) {
              if (other != controller && other.isExpanded) other.collapse();
            }
          }
        },
        expandedAlignment: Alignment.centerLeft,
        shape: const Border(),
        collapsedIconColor: textColor,
        iconColor: textColor,
        tilePadding: const EdgeInsets.symmetric(horizontal: 15),
        childrenPadding: const EdgeInsets.symmetric(horizontal: 15),
        title: Text(
          transaction.description,
          style: TextStyle(color: textColor),
        ),
        subtitle: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${transaction.value.toStringAsFixed(2)}€',
              style: TextStyle(
                  decoration:
                      transaction.deleted ? TextDecoration.lineThrough : null,
                  color: textColor),
            ),
            Text(
              transaction.formatDate(),
              style: TextStyle(color: textColor),
            )
          ],
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOut,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 500),
              reverseDuration: const Duration(milliseconds: 200),
              switchInCurve: Curves.easeInOut,
              switchOutCurve: Curves.easeInOut,
              transitionBuilder: (child, animation) {
                return ScaleTransition(
                  scale: animation,
                  child: child,
                );
              },
              child: showPieChart
                ? TransactionPieChart(context: context, members: members, transaction: transaction, textColor: textColor)
                : TransactionMemberBar(members: members, transaction: transaction, textColor: textColor)
            ),
          ),
          if (!transaction.deleted) Padding(
            padding: const EdgeInsets.all(5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                IconButton(
                  onPressed: canShowPieChart
                      ? () => controller._showPieChart.value = !showPieChart
                      : null,
                  icon: Icon(
                    Icons.pie_chart,
                    color: textColor
                  ),
                ),
                IconButton(
                  onPressed: onPressed,
                  icon: Icon(
                    Icons.edit,
                    color: textColor
                  ),
                )
              ],
            ),
          )
          
        ],
      ),
    );
  }
}

class PayoffTile extends StatelessWidget {
  const PayoffTile({
    super.key,
    required this.transaction,
    this.onTap,
    this.trailingIcon,
  });

  final Transaction transaction;
  final VoidCallback? onTap;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap ??
          () => context.read<DetailViewCubit>().showPastPayoffDialog(transaction.id),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 7, 15, 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(payoffDialogTitle),
            Row(
              children: [
                Text(transaction.formatDate()),
                const SizedBox(width: 15),
                if (trailingIcon != null)
                  Icon(trailingIcon)
                else
                  Transform.rotate(
                    angle: 45 * 3.14159 / 180,
                    child: const Icon(Icons.unfold_more),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
