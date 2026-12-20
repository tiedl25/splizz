import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:share_plus/share_plus.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/resources/invitation_link.dart';
import 'package:splizz/ui/widgets/uiModels.dart';
import 'package:splizz/ui/widgets/customDialog.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/bloc/share_options_bloc.dart';
import 'package:splizz/bloc/detailview_states.dart';

class AuthDialog extends StatelessWidget {
  const AuthDialog({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DetailViewCubit>();

    return CustomDialog(
      content: Text(wannaSignIn, style: TextStyle(fontSize: 20)),
      onConfirmed: () => Navigator.pushReplacementNamed(context, '/auth'),
      onDismissed: () => cubit.closeShareDialog(),
      pop: false,
    );
  }
}

class ShareDialog extends StatelessWidget {
  const ShareDialog({super.key});

  Future<void> _manageGuestLink(
    BuildContext context,
    String itemId,
    String action,
  ) async {
    final options = context.read<ShareOptionsCubit>();
    if (options.state.updating) return;
    try {
      final token = await options.updateGuestAccess(itemId, action);
      if (!context.mounted) return;
      if (token != null) {
        final url = invitationLink(token, allowsGuests: true);
        await Share.share('$invitedToSplizz$url');
        return;
      }
      showOverlayMessage(
        context: context,
        message: action == 'disable'
            ? guestLinkDisabled
            : guestsRemoved,
        backgroundColor: Theme.of(context).colorScheme.primary,
      );
    } on Exception {
      if (!context.mounted) return;
      showOverlayMessage(
        context: context,
        message: updateGuestAccessTryAgain,
        backgroundColor: Theme.of(context).colorScheme.primary,
      );
    }
  }

  Future<void> _handleGuestAction(
    BuildContext context,
    String itemId,
    String action,
  ) async {
    if (action == 'remove_guests') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => CustomDialog(
          title: removeGuestAccessTitle,
          content: const Text(removeGuestAccessWarning),
          rightText: removeGuests,
          onConfirmed: () {},
        ),
      );
      if (!context.mounted || confirmed != true) return;
    }
    await _manageGuestLink(context, itemId, action);
  }

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => ShareOptionsCubit(),
    child: Builder(builder: _buildDialog),
  );

  Widget _buildDialog(BuildContext context) {
    final options = context.read<ShareOptionsCubit>();
    final cubit = context.read<DetailViewCubit>();

    return BlocConsumer<DetailViewCubit, DetailViewState>(
      bloc: cubit,
      listenWhen: (_, current) =>
          current is DetailViewShareDialogShowSnackBar ||
          current is DetailViewShareDialogShowLink,
      listener: (context, state) {
        switch (state.runtimeType) {
          case DetailViewShareDialogShowSnackBar:
            showOverlayMessage(
              context: context,
              message: (state as DetailViewShareDialogShowSnackBar).message,
              backgroundColor: Theme.of(context).colorScheme.primary,
            );
            break;
          case DetailViewShareDialogShowLink:
            Share.share((state as DetailViewShareDialogShowLink).message);
            break;
        }
      },
      buildWhen: (_, current) => current is DetailViewShareDialog,
      builder: (context, state) {
        final sharing = context.watch<ShareOptionsCubit>().state;
        return CustomDialog(
          pop: false,
          title: shareSplizzDialogTitle,
          content: SizedBox(
            width: MediaQuery.of(context).size.width,
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: ListTile(
                          contentPadding: const EdgeInsets.only(left: 5),
                          title: const Text(guestLinkLabel),
                          trailing: Semantics(
                            label: guestLinkLabel,
                            child: Switch(
                              value: sharing.guestLink,
                              onChanged: sharing.updating
                                  ? null
                                  : options.selectGuestLink,
                            ),
                          ),
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: manageGuestAccess,
                        clipBehavior: Clip.antiAlias,
                        menuPadding: EdgeInsets.zero,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(20)),
                        ),
                        enabled: !sharing.updating,
                        onSelected: (action) =>
                            _handleGuestAction(context, state.item.id, action),
                        itemBuilder: (context) => const [
                          PopupMenuItem(
                            value: 'disable',
                            child: Text(disableGuestLink),
                          ),
                          PopupMenuItem(
                            value: 'remove_guests',
                            child: Text(removeGuests),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (sharing.guestLink)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text(guestLinkHint),
                    )
                  else ...[
                    TextField(
                      keyboardType: TextInputType.emailAddress,
                      controller: options.email,
                      decoration: TfDecorationModel(
                        context: context,
                        title: optionalInvitationEmail,
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(reusableInvitationHint),
                    ),
                    const SizedBox(height: 10),
                    ListTile(
                      title: const Text(
                        fullAccess,
                        style: TextStyle(fontSize: 20),
                      ),
                      contentPadding: const EdgeInsets.fromLTRB(5, 0, 0, 0),
                      trailing: Switch(
                        value: (state as DetailViewShareDialog).fullAccess,
                        onChanged: (_) => cubit.toggleAccess(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          onConfirmed: sharing.guestLink
              ? () => _manageGuestLink(context, state.item.id, 'create')
              : () => cubit.showLink(options.email.text),
          onDismissed: () => cubit.closeShareDialog(),
        );
      },
    );
  }
}
