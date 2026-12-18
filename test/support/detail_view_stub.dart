import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/models/transaction.model.dart';

class DetailViewStub extends Fake implements DetailViewCubit {
  final deleted = <Transaction>[];
  int refreshes = 0;

  @override
  Future<void> fetchData() async {
    refreshes++;
  }

  @override
  Future<void> deleteTransaction(
    Transaction transaction, {
    List<Transaction>? payoffTransactions,
  }) async {
    deleted.add(transaction);
  }
}
