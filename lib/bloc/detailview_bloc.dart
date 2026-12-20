import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:splizz/bloc/masterview_bloc.dart';

import 'package:splizz/data/database.dart';
import 'package:splizz/bloc/detailview_states.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/models/user.model.dart';
import 'package:splizz/resources/colormap.dart';
import 'package:splizz/resources/helper.dart';
import 'package:splizz/resources/invitation_link.dart';
import 'package:splizz/resources/strings.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

class DetailViewCubit extends Cubit<DetailViewState> {
  MasterViewCubit masterViewCubit;

  DetailViewCubit(Item item, {required this.masterViewCubit})
    : super(DetailViewLoading(item: item)) {
      fetchData();
    }

  fetchData() async {
    final item = await DatabaseHelper.instance.getItem(state.item.id);
    item.owner = await DatabaseHelper.instance.canEditItem(item.id);
    final newState = DetailViewLoaded(
      item: item,
      unbalanced: checkBalances(item.members)
    );

    emit(newState);
  }

  addDebugTransaction() async {
    if (!state.item.owner) return;
    final newState = (state as DetailViewLoaded).copyWith();

    final members = newState.item.members.where((m) => !m.deleted).toList();

    final int memberListIndex = Random().nextInt(members.length);

    List<Map<String, dynamic>> involvedMembers = members
      .asMap()
      .entries
      .map((entry) => {
            'listId': entry.key,
            'id': entry.value.id,
            'balance': double.parse(
                (22.00 / members.length).toStringAsFixed(2))
          })
      .toList();

    Transaction transaction = Transaction(
      description: 'test',
      value: 22.00,
      date: DateTime.now(),
      memberId: members[memberListIndex].id,
      itemId: newState.item.id
    );
    
    newState.item.addTransaction(memberListIndex, transaction, involvedMembers);

    newState.unbalanced = checkBalances(newState.item.members);

    await DatabaseHelper.instance.insertTransaction(transaction);

    emit(newState);
  }

  addTransaction(Transaction transaction, selection, involvedMembers) async {
    final newState = (state as DetailViewLoaded).copyWith();

    newState.item.addTransaction(selection, transaction, involvedMembers);
    newState.unbalanced = checkBalances(newState.item.members);
    emit(newState);
  }

  updateTransaction(Transaction transaction) async {
    final newState = (state as DetailViewLoaded).copyWith();

    newState.item.history[newState.item.history.indexWhere((element) => element.id == transaction.id)] = transaction;
    newState.unbalanced = checkBalances(newState.item.members);
    emit(newState);
  }

  deleteTransaction(Transaction transaction, {List<Transaction>? payoffTransactions}) async {
    if (!state.item.owner) return;
    final whichState = state.runtimeType == DetailViewPayoffDialog ? state as DetailViewPayoffDialog : state as DetailViewLoaded;
    final newState = whichState.copyWith();

    if (payoffTransactions != null) {
      final deletedIds = newState.item.members.where((m) => m.deleted).map((m) => m.id).toSet();

      final hasDeletedInvolved = payoffTransactions.any((t) {
        return t.operations.any((o) {
          if (o.memberId != null) return deletedIds.contains(o.memberId);
          return false;
        });
      });

      if (hasDeletedInvolved) {
        emit(DetailViewShowSnackBar(
          item: state.item,
          message: cannotRemovePayoffWithDeletedMembers
        ));
        emit(newState);
        return;
      }

      newState.item.history.where((element) => element.payoffId == transaction.id).forEach((element) {
        element.payoffId = null;
      });

      await Future.wait(
        payoffTransactions.map((t) {
          t.payoffId = null;
          return DatabaseHelper.instance.updateTransaction(t);
        })
      );

      final store = DatabaseHelper.instance;
      await store.deleteTransaction(transaction);
      final item = await store.getItem(newState.item.id);
      item.owner = newState.item.owner;
      emit(DetailViewLoaded(item: item, unbalanced: checkBalances(item.members)));
      return;
    } else {
      newState.item.deleteTransaction(transaction);
      final deletedTransaction = newState.item.history.firstWhere(
        (entry) => entry.id == transaction.id,
      );
      await DatabaseHelper.instance.updateTransaction(deletedTransaction);
    }
    
    newState.unbalanced = checkBalances(newState.item.members);
    emit(newState);
  }

  Future<void> setMemberActivity(Member member, bool value) async {
    if (!state.item.owner) return;
    final updated = Member.fromMember(member, active: value, timestamp: DateTime.now());
    await DatabaseHelper.instance.updateMember(updated);
    final current = state;
    final index = current.item.members.indexWhere((candidate) => candidate.id == member.id);
    current.item.members[index] = updated;
    if (current is DetailViewMemberDialog && current.member.id == member.id) {
      emit(current.copyWith(member: updated));
    }
  }

  changeMemberColor(Member member, Color color) {
    final newState = (state as DetailViewMemberDialog).copyWith();

    //newState.item.members.firstWhere((m) => m.id == member.id).color = color.value;
    newState.color = color;

    emit(newState);
  }

  changeMemberName(String name) {
    final newState = (state as DetailViewMemberDialog).copyWith();

    //newState.item.members.firstWhere((m) => m.id == member.id).name = name;
    //newState.name = name;

    emit(newState);
  }

  changeNewMemberColor(Color color) {
    final newState = (state as DetailViewAddMemberDialog).copyWith();

    newState.color = color;

    emit(newState);
  }

  addMember(String name) async {
    if (!state.item.owner) return;
    final newState = (state as DetailViewLoaded).copyWith();
    final member = Member(name: name, color: (state as DetailViewAddMemberDialog).color.value, itemId: newState.item.id);
    newState.item.members.add(member);
    await DatabaseHelper.instance.insertMember(member);

    emit(newState);
  }

  showTransactionDialog() {
    final newState = DetailViewLoaded.fromState(state);

    emit(DetailViewShowTransactionDialog(item: state.item));

    emit(newState);
  }

  showShareDialog() async {
    if (!state.item.owner) {
      final current = state;
      emit(DetailViewShowSnackBar(item: current.item, message: notAuthorizedShareItem));
      emit(current);
      return;
    }

    final newState = DetailViewShareDialog.fromLoaded((state as DetailViewLoaded));

    emit(DetailViewShowShareDialog(item: state.item));

    emit(newState);
  }

  closeShareDialog() {
    final newState = DetailViewLoaded.from(state);

    emit(newState);
  }

  toggleAccess() {
    final newState = (state as DetailViewShareDialog).copyWith();
    newState.fullAccess = !newState.fullAccess;

    emit(newState);
  }

  addPayoff() {
    if (!state.item.owner) return;
    final newState = (state as DetailViewLoaded).copyWith();

    newState.item.payoff();
    newState.unbalanced = checkBalances(newState.item.members);

    List<Transaction> payoffTransactions = newState.item.history.where((element) => element.payoffId == null && (element.description != "payoff" || element.memberId != null)).toList();

    DatabaseHelper.instance.insertTransaction(newState.item.history.last, payoffTransactions: payoffTransactions);

    emit(newState);
  }

  bool checkBalances(members) {
    for (var m in members) {
      if (!approximatelyZero(m.balance)) return true;
    }
    return false;
  }

  Future<void> showLink(String email) async {
    final sharing = state as DetailViewShareDialog;
    final address = email.trim();
    final result = await DatabaseHelper.instance.addPermission(
      User(
        itemId: sharing.item.id,
        fullAccess: sharing.fullAccess,
        userEmail: address.isEmpty ? null : address,
        expirationDate: DateTime.now().add(const Duration(days: 1)),
      ),
    );

    if (isClosed || state is! DetailViewShareDialog) return;
    final newState = state;
    if (!result.isSuccess)
      emit(DetailViewShareDialogShowSnackBar(item: state.item, message: result.message!));
    else {
      final User permission = result.value!;
      String message = invitedToSplizz;
      message += invitationLink(permission.id).toString();
      emit(DetailViewShareDialogShowLink(item: state.item, message: message));
    }
    
    emit(newState);
  }

  showPayoffDialog() {
    if (!(state as DetailViewLoaded).unbalanced) {
      final newState = state.copyWith();

      emit(DetailViewShowSnackBar(
        item: state.item, 
        message: noUnbalancedTransactions)
      );
      
      emit(newState);
      return;
    }

    final newState = DetailViewPayoffDialog.fromLoaded(state as DetailViewLoaded);

    emit(DetailViewShowPayoffDialog(item: state.item));

    emit(newState);
  }

  showPastPayoffDialog(String id) {
    final newState = DetailViewPayoffDialog.fromLoaded(state as DetailViewLoaded, past: true)..payoffId = id;

    emit(DetailViewShowPastPayoffDialog(item: state.item));

    emit(newState);
  }

  dismissPayoffDialog() {
    final current = state;
    if (current is! DetailViewPayoffDialog) return;
    emit(DetailViewLoaded.fromPayoffDialog(current));
  }

  showAddMemberDialog() {
    if (!state.item.owner) return;
    final newState = DetailViewAddMemberDialog.fromState(state, colormap[0]);
    emit(newState);
  }

  void closeAddMemberDialog() {
    final current = state;
    if (current is! DetailViewAddMemberDialog) return;
    emit(DetailViewLoaded.from(current));
  }

  showMemberDialog(Member member, {GlobalKey? key}) {
    final newState = DetailViewMemberDialog.fromState(state, member, false, TextEditingController(text: member.name), Color(member.color));

    emit(DetailViewShowMemberDialog(item: state.item, member: member, memberKey: key));

    emit(newState);
  }

  closeMemberDialog() {
    final current = state;
    if (current is! DetailViewMemberDialog) return;
    emit(DetailViewLoaded.from(current, unbalanced: checkBalances(current.item.members)));
  }

  toggleMemberEditMode() {
    if (!state.item.owner) return;
    final newState = (state as DetailViewMemberDialog).copyWith(editMode: !(state as DetailViewMemberDialog).editMode, name: TextEditingController(text: (state as DetailViewMemberDialog).member.name), color: Color((state as DetailViewMemberDialog).member.color));
    emit(newState);
  }

  deleteMember() async {
    if (!state.item.owner) return;
    final current = state as DetailViewMemberDialog;
    await DatabaseHelper.instance.markMemberDeleted(current.member);
    emit(DetailViewLoaded.from(current));
  }

  updateMember() async {
    if (!state.item.owner) return;
    final newMember = Member.fromMember((state as DetailViewMemberDialog).member, name: (state as DetailViewMemberDialog).name!.text, color: (state as DetailViewMemberDialog).color?.value);
    
    final newState = (state as DetailViewMemberDialog).copyWith(editMode: false, member: newMember);

    await DatabaseHelper.instance.updateMember(newMember);

    int index = newState.item.members.indexOf((state as DetailViewMemberDialog).member);
    newState.item.members[index] = newMember;

    emit(newState);
  }

  setMemberIsMe(Member member, bool isMe) async {
    if (!state.item.owner) return;
    bool isSignedIn = Supabase.instance.client.auth.currentSession != null;

    final newState = (state as DetailViewMemberDialog).copyWith();
    if (isMe) {
      final email = isSignedIn ? Supabase.instance.client.auth.currentUser?.email : "thisIsMe";
      newState.item.members.where((m) => m.email == email).forEach((m) => m.email = "");
      newState.item.members.firstWhere((m) => m.id == member.id).email = email;
      await Future.wait(newState.item.members.map((member) => DatabaseHelper.instance.updateMember(member)));
    } else {
      final selected = newState.item.members.firstWhere((m) => m.id == member.id);
      selected.email = "";
      await DatabaseHelper.instance.updateMember(selected);
    }
    emit(newState);
  }

  toggleEditMode({bool update=false}) {
    if (!state.item.owner) return;
    final newState;

    if (state.runtimeType == DetailViewLoaded) {
      newState = DetailViewEditMode.fromState(state as DetailViewLoaded);
    } else if (state.runtimeType == DetailViewEditMode) {
      newState = DetailViewLoaded.fromState(state as DetailViewEditMode, unbalanced: checkBalances((state as DetailViewEditMode).item.members));

      if (update) {
        updateItem();
        return;
      }
    } else return;

    emit(newState);
  }

  changeImage(CroppedFile? image) async {
    if (image == null) return;

    final newState = (state as DetailViewEditMode).copyWith();

    newState.imageFile = await (image.readAsBytes());

    emit(newState);
  }

  updateItem() async {
    if (!state.item.owner) return;
    final edit = state as DetailViewEditMode;
    final imageChanged = edit.imageFile != edit.item.image;
    Item newItem = Item.copyWith(item: edit.item,
      name: edit.name?.text,
      image: edit.imageFile);

    final newState = DetailViewLoaded.fromState(state as DetailViewEditMode, unbalanced: checkBalances(newItem.members)).copyWith(item: newItem);

    emit(newState);

    await DatabaseHelper.instance.updateItem(newItem, updateImage: imageChanged);

    masterViewCubit.fetchData();
  }

  changeWhatToShare(List<bool> whatToShare) {
    final newState = (state as DetailViewPayoffDialog).copyWith(whatToShare: whatToShare);
    emit(newState);
  }

  togglePieChart({bool? showPieChart}) {
    final newState = (state as DetailViewLoaded).copyWith(showPieChart: showPieChart ??!(state as DetailViewLoaded).showPieChart);

    emit(newState);
  }
}
