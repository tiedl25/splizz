import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_speed_dial/flutter_speed_dial.dart';
import 'package:splizz/bloc/detailview_states.dart';
import 'package:splizz/bloc/transactionDialog_bloc.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/resources/strings.dart';

import 'package:splizz/ui/dialogs/payoffdialog.dart';
import 'package:splizz/ui/dialogs/sharedialog.dart';
import 'package:splizz/ui/dialogs/transactiondialog.dart';
import 'package:splizz/ui/widgets/imageSelection.dart';
import 'package:splizz/ui/widgets/detailviewMemberBar.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/ui/widgets/transactionList.dart';
import 'package:splizz/ui/widgets/uiModels.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

class DetailView extends StatefulWidget {
  const DetailView({super.key, this.themeMode});

  final themeMode;

  @override
  State<DetailView> createState() => _DetailViewState();
}

class _DetailViewState extends State<DetailView> {
  bool _isSearching = false;
  String _transactionQuery = '';

  var _transactionControllers = TransactionListControllers();

  @override
  void dispose() {
    _transactionControllers.dispose();
    super.dispose();
  }

  void _updateTransactionSearch({required bool isSearching, String query = ''}) {
    if (_isSearching == isSearching && _transactionQuery == query) return;

    final previousControllers = _transactionControllers;
    setState(() {
      _isSearching = isSearching;
      _transactionQuery = query;
      _transactionControllers = TransactionListControllers();
    });

    // Dispose after the rows using the previous controllers have unmounted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      previousControllers.dispose();
    });
  }

  // Show Dialog Methods

  void showTransactionDialog(state, BuildContext context) async {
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
            create: (context) => TransactionDialogCubit(cubit, state.item),
            child: TransactionDialog()
          ),
        );
      },
    );
  }

  void showShareDialog(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return BlocProvider.value(
          value: cubit,
          child: Supabase.instance.client.auth.currentUser == null
            ? const AuthDialog()
            : ShareDialog(),
        );
      },
    );
  }

  void showPayoffDialog(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    showDialog(
      context: context, 
      barrierDismissible: true, // user must tap button!
      builder: (BuildContext context) {
        return BlocProvider.value(
          value: cubit, 
          child: PayoffDialog()
        );
      },
    );
  }

  void showPastPayoffDialog(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return BlocProvider.value(
          value: cubit,
          child: PayoffDialog(),
        );
      },
    );
  }

  //Custom Widgets

  Widget transactionHeader(bool unbalanced, BuildContext context) {
    final cubit = context.read<DetailViewCubit>();
    final colors = Theme.of(context).colorScheme;
    const searchBorder = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(25)),
      borderSide: BorderSide.none,
    );

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: _isSearching
                ? TextField(
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    style: Theme.of(context).textTheme.bodyMedium,
                    decoration: InputDecoration(
                      hintText: searchTransactions,
                      isDense: true,
                      filled: true,
                      fillColor: colors.surfaceContainerHigh,
                      border: searchBorder,
                      enabledBorder: searchBorder,
                      focusedBorder: searchBorder.copyWith(
                        borderSide: BorderSide(color: colors.primary),
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                      prefixIcon: const Icon(Icons.search, size: 20),
                      prefixIconColor: colors.onSurfaceVariant,
                      suffixIcon: IconButton(
                        tooltip: closeTransactionSearch,
                        icon: const Icon(Icons.close, size: 20),
                        color: colors.onSurfaceVariant,
                        onPressed: () =>
                            _updateTransactionSearch(isSearching: false),
                      ),
                    ),
                    onChanged: (value) => _updateTransactionSearch(
                      isSearching: true,
                      query: value.trim().toLowerCase(),
                    ),
                  )
                : const Text(transactions, style: TextStyle(fontSize: 30)),
          ),
          if (_isSearching)
            const SizedBox(width: 8)
          else
            IconButton(
              tooltip: searchTransactions,
              icon: const Icon(Icons.search),
              onPressed: () => _updateTransactionSearch(isSearching: true),
            ),
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: unbalanced
                ? Colors.green
                : colors.surface),
            child: IconButton(
              splashRadius: 25,
              onPressed: () => cubit.showPayoffDialog(),
              icon: const Icon(
                Icons.handshake,
                color: Colors.white,
              )),
          )
        ],
      ),
    );
  }

  Widget body(BuildContext context, double availableHeight) {
    final cubit = context.read<DetailViewCubit>();

    final themeMode = widget.themeMode;
    bool isDarkTheme = themeMode == ThemeMode.system
      ? MediaQuery.of(context).platformBrightness == Brightness.dark
      : themeMode == ThemeMode.dark;
    final width = MediaQuery.sizeOf(context).width;
    final normalHeight = width / 2.2;
    const spaceBelowImage = 180.0;
    final imageHeight = math.min(
      normalHeight,
      math.max(0.0, availableHeight - spaceBelowImage),
    );
    final imageHeader = BlocBuilder<DetailViewCubit, DetailViewState>(
      buildWhen: (previous, current) =>
          current.runtimeType != previous.runtimeType ||
          current.item.image != previous.item.image ||
          current is DetailViewEditMode,
      builder: (context, state) {
        final image = state.item.image;
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(
            bottom: Radius.circular(25),
          ),
          child: state is DetailViewEditMode
              ? ImageSelection(
                  themeMode: themeMode,
                  state: state,
                  context: context,
                  onImageSelected: (croppedImage) =>
                      cubit.changeImage(croppedImage),
                )
              : image == null
                  ? Container(
                      color: isDarkTheme ? Colors.white24 : Colors.black26,
                      width: width,
                      height: imageHeight,
                      child: Icon(
                        Icons.image_not_supported,
                        size: math.min(100.0, imageHeight),
                        color: const Color.fromARGB(179, 128, 8, 8),
                      ),
                    )
                  : Image.memory(
                      image,
                      width: width,
                      height: imageHeight,
                      fit: imageHeight < normalHeight
                          ? BoxFit.cover
                          : BoxFit.fill,
                    ),
        );
      },
    );
    return Column(
      children: [
        imageHeader,
        BlocConsumer<DetailViewCubit, DetailViewState>(
          bloc: cubit,
          listenWhen: (_, current) => current is DetailViewListener,
          listener: (context, state) {
            switch (state.runtimeType) {
              case DetailViewShowTransactionDialog:
                showTransactionDialog(state, context);
                break;
              case DetailViewShowShareDialog:
                showShareDialog(context);
                break;
              case DetailViewShowSnackBar:
                showOverlayMessage(
                  context: context, 
                  message: (state as DetailViewShowSnackBar).message,
                  backgroundColor: Theme.of(context).colorScheme.primary,
                );
                break;
              case DetailViewShowPayoffDialog:
                showPayoffDialog(context);
                break;
              case DetailViewShowPastPayoffDialog:
                showPastPayoffDialog(context);
                break;
            }
          },
          buildWhen: (_, current) =>
            current.runtimeType == DetailViewLoading ||
            current.runtimeType == DetailViewLoaded ||
            current.runtimeType == DetailViewEditMode,
          builder: (BuildContext context, DetailViewState state) {
            if (state.runtimeType == DetailViewLoading) {
              return const Center(
                child: CircularProgressIndicator(),
              );
            } else if (state.runtimeType == DetailViewLoaded) {
              state = state as DetailViewLoaded;

              return Expanded(
                child: Column(
                  children: [
                    const SizedBox(height: 8),
                    DetailviewMemberBar(),
                    const SizedBox(height: 16),
                    transactionHeader(state.unbalanced, context),
                    const SizedBox(height: 8),
                    TransactionList(
                      key: ValueKey((_isSearching, _transactionQuery)),
                      isSearching: _isSearching,
                      query: _transactionQuery,
                      expansionControllers: _transactionControllers,
                      item: state.item,
                      context: context,
                    ),
                  ],
                ),
              );
            } else {
              return const Center();
            }
          }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    return BlocBuilder<DetailViewCubit, DetailViewState>(
      bloc: cubit,
      builder: (context, state) {
        return Scaffold(
          extendBodyBehindAppBar: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          appBar: AppBar(
            backgroundColor: Colors.black26,
            title: BlocBuilder<DetailViewCubit, DetailViewState>(
              bloc: cubit,
              builder: (context, state) {
                return state is DetailViewEditMode
                  ? TextField(
                    controller: state.name,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                    ),
                    style: Theme.of(context).textTheme.titleLarge,
                  )
                  : Text(state.item.name);
              },
            ),
            actions: [
                if (state.item.owner && state is! DetailViewLoading)
                  Row(
                    children: [
                      IconButton(
                        tooltip: state is DetailViewEditMode ? 'Save group' : 'Edit group',
                        onPressed: () { if(state.runtimeType == DetailViewLoaded || state.runtimeType == DetailViewEditMode) cubit.toggleEditMode(update: state.runtimeType == DetailViewEditMode); },
                        icon: state.runtimeType == DetailViewEditMode ? const Icon(Icons.done) : const Icon(Icons.edit)
                      ),
                      IconButton(
                        onPressed: () { 
                          if(state.runtimeType == DetailViewLoaded) cubit.showShareDialog(); 
                          else if (state.runtimeType == DetailViewEditMode) cubit.toggleEditMode();
                        },
                        icon: state.runtimeType == DetailViewEditMode ? const Icon(Icons.cancel_outlined) : const Icon(Icons.share)
                      ),
                    ],
                  )
            ],
          ),
          body: LayoutBuilder(
            builder: (context, constraints) =>
                body(context, constraints.maxHeight),
          ),
          floatingActionButton: state is DetailViewLoading ||
              state is DetailViewEditMode ? null : AppConfig.isDebug
            ? SpeedDial(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
                spacing: 5,
                animatedIcon: AnimatedIcons.menu_close,
                animatedIconTheme: const IconThemeData(size: 22.0),
                foregroundColor: Colors.white,
                curve: Curves.bounceIn,
                overlayColor: Colors.black,
                overlayOpacity: 0.5,
                children: [
                  SpeedDialChild(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.all(Radius.circular(20)),
                    ),
                    backgroundColor: Colors.purple,
                    foregroundColor: Colors.white,
                    child: const Icon(Icons.add),
                    onTap: cubit.showTransactionDialog,
                  ),
                  if (state.item.owner) SpeedDialChild(
                    child: const Icon(Icons.bug_report),
                    onTap: () => showLoadingEntry(context: context, onWait: () async => await cubit.addDebugTransaction()),
                  ),
                  // add more options as needed
                ],
              )
            : FloatingActionButton(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(20)),
                ),
                onPressed: cubit.showTransactionDialog,
                tooltip: addTransaction,
                foregroundColor: Colors.white,
                child: const Icon(Icons.add),
              ),
        );
      },
    );
  }
}
