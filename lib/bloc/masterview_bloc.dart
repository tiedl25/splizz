import 'dart:async';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/result.dart';
import 'package:splizz/resources/colormap.dart';
import 'package:splizz/resources/names.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/bloc/masterview_states.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/resources/strings.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MasterViewCubit extends Cubit<MasterViewState> {
  StreamSubscription<Uri>? _incomingLinks;
  StreamSubscription<Object?>? _joinedGroups;

  MasterViewCubit(SharedPreferences sharedPreferences) : super(MasterViewLoading(sharedPreferences: sharedPreferences)) {
    if (!checkAuth()) {
      return;
    }
    fetchData();
  }

  Future<void> fetchData() async {
    emit(MasterViewLoading(sharedPreferences: state.sharedPreferences));
    final loaded = await _readGroups();
    if (isClosed) return;
    handleIncomingLinks();
    emit(loaded);
    if (kIsWeb && Supabase.instance.client.auth.currentSession != null) {
      await _watchJoinedGroups();
    }
  }

  Future<MasterViewLoaded> _readGroups() async {
    final items = await DatabaseHelper.instance.getItems();
    final balance = items.length > 0 ? items.fold<double>(0.0, (previousValue, element) => previousValue + (element.balance!)) : null;
    
    return MasterViewLoaded(
      items: items, 
      balance: balance,
      sharedPreferences: state.sharedPreferences
    );
  }

  Future<void> _watchJoinedGroups() async {
    final db = await DatabaseHelper.instance.database;
    if (isClosed || _joinedGroups != null) return;
    _joinedGroups = DatabaseHelper.instance.watchGroupIds(db).asyncMap((rows) async {
      final previous = state;
      if (previous is! MasterViewLoaded) return;
      final syncedIds = rows.map((row) => row['id']).toSet();
      if (setEquals(syncedIds, previous.items.map((item) => item.id).toSet())) {
        return;
      }
      final loaded = await _readGroups();
      if (!isClosed && identical(previous, state)) emit(loaded);
    }).listen((_) {}, onError: (Object error) {
      debugPrint('Could not refresh synced groups: $error');
    });
  }

  void showInvitationDialog(String? permissionId) {
    if (permissionId != null) {
      final newState = MasterViewInvitationDialog(
        sharedPreferences: state.sharedPreferences,
        permissionId: permissionId
      );

      emit(MasterViewShowInvitationDialog(sharedPreferences: state.sharedPreferences));

      emit(newState);
    }
  }

  void handleIncomingLinks() {
    if (_incomingLinks != null) return;
    final appLinks = AppLinks();
    _incomingLinks = appLinks.uriLinkStream.listen(
      _handleInvitationLink,
      onError: (Object error) => debugPrint('Could not read invitation link: $error'),
    );
    unawaited(appLinks.getInitialLink().then<void>(_handleInvitationLink,
        onError: (Object error) => debugPrint('Could not read initial invitation link: $error')));
  }

  void _handleInvitationLink(Uri? uri) {
    if (uri == null || isClosed || state is MasterViewInvitationDialog) return;
    final supported = (uri.scheme == 'splizz' && uri.host == 'de.tmc.splizz') ||
        (uri.scheme == 'https' && uri.host == 'tmc.tiedl.rocks' && uri.path == '/splizz');
    final permissionId = uri.queryParameters['id'];
    if (supported && permissionId != null && permissionId.isNotEmpty) {
      showInvitationDialog(permissionId);
    }
  }

  @override
  Future<void> close() async {
    await _incomingLinks?.cancel();
    await _joinedGroups?.cancel();
    return super.close();
  }

  Future<void> acceptInvitation() async {
    final id = (state as MasterViewInvitationDialog).permissionId;
    final result = await DatabaseHelper.instance.confirmPermission(id);
    final joined = result.isSuccess || result.message == itemAlreadyAdded;
    if (!joined) {
      final newState = MasterViewShowSnackBar(
        sharedPreferences: state.sharedPreferences, 
        message: result.message!
      );

      emit(newState);
    }
    await fetchData();
    if (joined) await _watchJoinedGroups();
  }

  void declineInvitation() {
    final newState = MasterViewLoading(sharedPreferences: state.sharedPreferences);
    emit(newState);

    fetchData();
  }

  bool checkAuth() {
    final bool offline = state.sharedPreferences.getBool('offline')!;
    final activeSession = Supabase.instance.client.auth.currentSession;

    if (!offline && activeSession == null) {
      final newState = MasterViewPushAuthView(sharedPreferences: state.sharedPreferences);

      emit(newState);
      emit(state);
      return false;
    } else {
      return true;
    }
  }

  void showItemDialog() {
    final newState = MasterViewItemDialog.fromLoaded(state as MasterViewLoaded);

    emit(MasterViewShowItemDialog(sharedPreferences: state.sharedPreferences));

    emit(newState);
  }

  void dismissItemDialog() {
    final current = state;
    if (current is! MasterViewItemDialog) return;
    emit(MasterViewLoaded.fromItemDialog(current));
  }

  addItem() async {
    final newState = (state as MasterViewItemDialog).copyWith();

    if (newState.title == '') {
      final String message = enterTitle;
      emit(MasterViewItemDialogShowSnackBar(
        sharedPreferences: state.sharedPreferences, 
        message: message
      ));
      emit(newState);
      return Result.failure(message);
    }

    List<Member> membersNew = [];
    for (String name in newState.members) {
      if (name != '') {
        membersNew.add(Member(name: name, color: colormap[membersNew.length].value));
      }
    }

    if (membersNew.length < 2) {
      final String message = addMin2Members;
      emit(MasterViewItemDialogShowSnackBar(
        sharedPreferences: state.sharedPreferences, 
        message: message
      ));
      emit(newState);
      return Result.failure(message);
    }

    final newState2 = MasterViewLoaded(sharedPreferences: newState.sharedPreferences, items: newState.items, balance: newState.balance);
    newState2.items.add(await saveItem(membersNew));

    emit(newState2);

    return Result.success(null);
  }

  void addMember(int i, String name) {
    final newState = (state as MasterViewItemDialog).copyWith();

    if (newState.members.length < i) {
      newState.members.add(name);
    } else {
      newState.members[i-1] = name;
    }
    if (newState.count <= newState.members.length + 1 && newState.count <= 12) {
      newState.count++;
    }

    emit(newState);
  }

  void showColorPicker(int i) {
    final newState = MasterViewItemDialogColorPicker.from(state as MasterViewItemDialog, i: i);

    emit(MasterViewItemDialogShowColorPicker(sharedPreferences: state.sharedPreferences));

    emit(newState);
  }

  void changeColorMap(Color color) {
    final newState = MasterViewItemDialog.fromColorPicker(state as MasterViewItemDialogColorPicker);
    int i = (state as MasterViewItemDialogColorPicker).i;

    for (int a = 0; a < colormap.length; a++) {
      if (colormap[a] == color) {
        Color tmp = colormap[i-1];
        colormap[i-1] = colormap[a];
        colormap[a] = tmp;
      }
    }

    emit(newState);
  }

  void showImagePicker() {
    final newState = MasterViewItemDialogImagePicker.from(state as MasterViewItemDialog);

    emit(MasterViewItemDialogShowImagePicker(sharedPreferences: state.sharedPreferences));

    emit(newState);
  }

  void changeImage(int i) {
    final newState = (state as MasterViewItemDialogImagePicker).copyWith();
    newState.image = i;
    emit(newState);
  }

  Future<void> setImage(CroppedFile? image) async {
    if (image == null || state is! MasterViewItemDialogImagePicker) return;
    final bytes = await image.readAsBytes();
    final current = state;
    if (isClosed || current is! MasterViewItemDialogImagePicker) return;
    emit(current.copyWith(imageFile: bytes, image: 0));
  }

  void dismissImagePicker() {
    final newState = MasterViewItemDialog.fromImagePicker(state as MasterViewItemDialogImagePicker);

    emit(newState);
  }

  Future<Item> saveItem(members) async {
    final newState = (state as MasterViewItemDialog).copyWith();

    Uint8List? imageBytes;

    if (newState.image == 0) {
      imageBytes = newState.imageFile;
    } else {
      ByteData data = await rootBundle.load('images/image_${newState.image}.jpg');
      imageBytes = data.buffer.asUint8List();
    }

    Item newItem = Item(name: newState.title, members: members, image: imageBytes);
    for (Member m in members) {
      m.itemId = newItem.id;
    }

    //DatabaseHelper.instance.add(newItem);
    await DatabaseHelper.instance.insertItem(newItem);

    return newItem;
  }

  void updateItemTitle(String title) {
    final newState = (state as MasterViewItemDialog).copyWith(title: title);
    emit(newState);
  }

  Future<void> deleteItem(Item item) async {
    final newState = (state as MasterViewLoaded).copyWith();

    await DatabaseHelper.instance.deleteItem(item);

    newState.items.remove(item);
    emit(newState);
  }

  addDebugItem() async {
    List<Member> members = [];
    for (int i = 0; i < Random().nextInt(6) + 2; ++i) {
      members.add(Member(
        name: names[Random().nextInt(100)],
        color: colormap[Random().nextInt(16)].value)
      );
    }

    ByteData data = await rootBundle.load('images/image_${Random().nextInt(9) + 1}.jpg');
    final imageBytes = data.buffer.asUint8List();
    Item newItem = Item(
      name: 'Test ${Random().nextInt(9999)}',
      members: members,
      image: imageBytes
    );

    for (Member m in members) {
      m.itemId = newItem.id;
    }

    await DatabaseHelper.instance.insertItem(newItem);

    final newState = (state as MasterViewLoaded).copyWith();
    newState.items.add(newItem);

    emit(newState);
  }

  void removeAll() async {
    final newState = (state as MasterViewLoaded).copyWith(items: []);

    emit(newState);
  }
}
