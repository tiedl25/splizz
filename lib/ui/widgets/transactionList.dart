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

class TransactionList extends StatelessWidget {
  TransactionList({
    super.key,
    required this.item,
    required this.showPieChart,
    required this.context,
    this.isSearching = false,
    this.query = '',
  });

  final List<ExpansibleController> exController = [];
  final List<dynamic> payoffExController = [];
  final Item item;
  final bool showPieChart;
  final BuildContext context;
  final bool isSearching;
  final String query;

  bool _matchesQuery(Transaction transaction) =>
      query.isEmpty || transaction.description.toLowerCase().contains(query);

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
    List<ExpansibleController> controllers,
    int index,
  ) {
    final row = TransactionTile(
      exController: controllers,
      payoffExController: payoffExController,
      item: item,
      transaction: transaction,
      showPieChart: showPieChart,
      context: context,
      onPressed: () => showTransactionEditDialog(item, transaction, context),
      i: index,
    );

    if (transaction.deleted) {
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

    final transactions = item.history.where((transaction) {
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
                      Transaction transaction = transactions[transactions.length - 1 - i];

                      if (_isPayoff(transaction)) {
                        if (isSearching) {
                          final matches =
                              payoffMatches[transaction.id] ?? const <Transaction>[];
                          final initiallyExpanded =
                              query.isNotEmpty && matches.isNotEmpty;
                          final controllers = [
                            for (final _ in matches) ExpansibleController(),
                          ];
                          return _SearchPayoffTile(
                            key: ValueKey((transaction.id, initiallyExpanded)),
                            payoff: transaction,
                            initiallyExpanded: initiallyExpanded,
                            emptyMessage: query.isEmpty
                                ? noTransactionsInList
                                : noMatchingTransactions,
                            rows: [
                              for (final (index, match) in matches.indexed)
                                _transactionRow(context, match, controllers, index),
                            ],
                          );
                        }
                        return PayoffTile(transaction: transaction);
                      }

                      while (exController.length <= i) {
                        exController.add(ExpansibleController());
                      }
                      return _transactionRow(context, transaction, exController, i);
                    },
                  ),
          )),
    );
  }
}

class _SearchPayoffTile extends StatefulWidget {
  const _SearchPayoffTile({
    super.key,
    required this.payoff,
    required this.initiallyExpanded,
    required this.emptyMessage,
    required this.rows,
  });

  final Transaction payoff;
  final bool initiallyExpanded;
  final String emptyMessage;
  final List<Widget> rows;

  @override
  State<_SearchPayoffTile> createState() => _SearchPayoffTileState();
}

class _SearchPayoffTileState extends State<_SearchPayoffTile> {
  final _controller = ExpansibleController();

  @override
  void initState() {
    super.initState();
    if (widget.initiallyExpanded) _controller.expand();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Expansible(
      controller: _controller,
      maintainState: false,
      headerBuilder: (context, animation) => Semantics(
        expanded: _controller.isExpanded,
        child: PayoffTile(
          transaction: widget.payoff,
          onTap: _controller.toggle,
          trailingIcon: _controller.isExpanded
              ? Icons.keyboard_arrow_up
              : Icons.keyboard_arrow_down,
        ),
      ),
      expansibleBuilder: (context, header, body, animation) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: _controller.isExpanded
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
          children: widget.rows.isEmpty
              ? [ListTile(dense: true, title: Text(widget.emptyMessage))]
              : widget.rows,
        ),
      ),
    );
  }
}

class PayoffExpansionListTile extends StatelessWidget {
  const PayoffExpansionListTile({
    super.key,
    required this.payoffExController,
    required this.exController,
    required this.item,
    required this.payoff,
    required this.showPieChart,
    required this.index,
    required this.context,
    required this.onEditPressed,
  });

  final List<dynamic> payoffExController;
  final List<ExpansibleController> exController;
  final Item item;
  final Transaction payoff;
  final bool showPieChart;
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

    if (payoffExController.length < transactions.length) {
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
                if (payoffExController[index].length < transactions.length) {
                  payoffExController[index].add(ExpansibleController());
                }
        
                Transaction transaction = transactions[transactions.length - 1 - i];
                return Container(
                  margin: EdgeInsets.only(bottom: i != transactions.length - 1 ? 5 : 0, left: 0, right: 0),
                  child: TransactionTile(
                    exController: exController, 
                    payoffExController: payoffExController, 
                    item: item,
                    transaction: transaction, 
                    showPieChart: showPieChart,
                    context: context, 
                    onPressed: onEditPressed, 
                    i: index, 
                    j: i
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

class TransactionTile extends StatelessWidget {
  const TransactionTile({
    super.key,
    required this.exController,
    required this.payoffExController,
    required this.item,
    required this.transaction,
    required this.showPieChart,
    required this.context,
    required this.onPressed,
    required this.i,
    this.j,
  });

  final List<ExpansibleController> exController;
  final List<dynamic> payoffExController;
  final Item item;
  final Transaction transaction;
  final bool showPieChart;
  final BuildContext context;
  final VoidCallback onPressed;
  final int i;
  final int? j;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    Color color = Color(item.members.firstWhere((m) => m.id == transaction.memberId).color);
    Color textColor = color.computeLuminance() > 0.2 ? Colors.black : Colors.white;

    List<Member> members = item.members.where((m) => transaction.operations.any((e) => e.memberId == m.id)).toList();

    ExpansibleController exco = j == null ? exController[i] : payoffExController[i][j];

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
        controller: exco,
        onExpansionChanged: (value) => exco.isExpanded ? (j == null ? exController : payoffExController[i]).where((e) => e != exco).forEach((e) => e.collapse()) : cubit.togglePieChart(showPieChart: false),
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
                  onPressed: () => cubit.togglePieChart(),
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
