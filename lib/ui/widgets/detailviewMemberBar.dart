import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:splizz/bloc/detailview_states.dart';
import 'package:splizz/resources/animations.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/dialogs/addMemberDialog.dart';
import 'package:splizz/ui/dialogs/memberDialog.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/models/member.model.dart';

class DetailviewMemberBar extends StatelessWidget {
  late List<GlobalKey> memberKeys;
  late bool alreadyInit = false;

  DetailviewMemberBar();

  List<GlobalKey> createMemberKeys(state) {
    List<Member> members = state.item.members;

    return List.generate(members.length, (index) {
      return GlobalKey();
    });
  }

  void showAnimatedMemberDialog(Member member, GlobalKey memberKey, BuildContext context, DetailViewCubit cubit) {
    final box = memberKey.currentContext?.findRenderObject() as RenderBox?;
    final position = box?.localToGlobal(box.size.center(Offset.zero));
    final screen = MediaQuery.sizeOf(context);
    final origin = position == null
        ? Alignment.bottomCenter
        : Alignment(2 * position.dx / screen.width - 1, 2 * position.dy / screen.height - 1);

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: dialogDismiss,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, _) => BlocProvider.value(
        value: cubit,
        child: MemberDialog(opacity: animation.drive(CurveTween(curve: SlowStartCurve()))),
      ),
      transitionBuilder: (context, animation, _, child) {
        final scale = Tween(begin: 0.2, end: 1.0)
            .chain(CurveTween(curve: SlowEndCurve()))
            .animate(animation);
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(alignment: origin, scale: scale, child: child),
        );
      },
    );
  }

  void showAddMemberDialog(BuildContext context, DetailViewCubit cubit) {
    cubit.showAddMemberDialog();
    showDialog(
      context: context,
      builder: (_) {
        return BlocProvider.value(value: cubit, child: AddMemberDialog());
      });
  }

  List<Widget> memberBar(state, DetailViewCubit cubit) {
    List<Member> members = state.item.members;
    members = members.where((m) => !m.deleted).toList();
    if (!alreadyInit) {
      alreadyInit = true;
      memberKeys = createMemberKeys(state);
    } else if (memberKeys.length != members.length) {
      memberKeys = createMemberKeys(state);
    }

    return List.generate(members.length, (index) {
      return MemberTile(
        member: members[index], 
        memberKey: memberKeys[index], 
        onPressed: () => cubit.showMemberDialog(members[index], key: memberKeys[index])
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    DetailViewCubit cubit = context.read<DetailViewCubit>();

    return SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        scrollDirection: Axis.horizontal,
        child: BlocConsumer<DetailViewCubit, DetailViewState>(
          bloc: cubit,
          listener: (BuildContext context, DetailViewState state) {
            switch (state.runtimeType) {
              case DetailViewShowMemberDialog:
                showAnimatedMemberDialog((state as DetailViewShowMemberDialog).member, state.memberKey!, context, cubit);
                break;
            }
          },
          builder: (context, state) => Row(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: memberBar(state, cubit),
              ),
              if (state.item.owner) Container(
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.secondary,
                    border: Border.all(style: BorderStyle.none, width: 0),
                    borderRadius: const BorderRadius.all(Radius.circular(20)),
                  ),
                  child: IconButton(
                      iconSize: 30,
                      onPressed: () => showAddMemberDialog(context, cubit),
                      icon: Icon(Icons.add, color: Colors.white)))
            ],
          ),
        ));
  }
}

class MemberTile extends StatelessWidget {
  final Member member;
  final GlobalKey memberKey;
  final Function onPressed;

  const MemberTile({
    super.key, 
    required this.member, 
    required this.memberKey,
    required this.onPressed
    });

  @override
  Widget build(BuildContext context) {
    Color textColor = Color(member.color).computeLuminance() > 0.2
      ? Colors.black
      : Colors.white;

    return Container(
      foregroundDecoration: !member.active
          ? const BoxDecoration(
              color: Color(0x99000000),
              backgroundBlendMode: BlendMode.darken,
              borderRadius: BorderRadius.all(Radius.circular(20)))
          : null,
      decoration: BoxDecoration(
        color: Color(member.color),
        border: Border.all(style: BorderStyle.none, width: 0),
        borderRadius: const BorderRadius.all(Radius.circular(20)),
      ),
      margin: const EdgeInsets.all(2),
      child: IntrinsicWidth(
        key: memberKey,
        child: GestureDetector(
          onTap: () => onPressed(),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  member.name,
                  style: TextStyle(fontSize: 20, color: textColor),
                ),
              ),
              Container(
                decoration: const BoxDecoration(
                    color: Color(0xAAD5D5D5),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(20))),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                        member.balance >= 0
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                        color: member.balance >= 0
                            ? Colors.green[700]
                            : Colors.red[700]),
                    Text('${member.balance.abs().toStringAsFixed(2)}€',
                        style: TextStyle(
                            fontSize: 20,
                            color: member.balance >= 0
                                ? Colors.green[700]
                                : Colors.red[700])),
                  ],
                ),
              )
            ],
          ),
        )
      )
    );
  }
}