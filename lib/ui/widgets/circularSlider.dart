import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:splizz/bloc/transactionDialog_bloc.dart';
import 'dart:math' as math;

import 'package:splizz/bloc/transactionDialog_states.dart';

class CircularSlider extends StatelessWidget {
  late final context;
  late final cubit;

  @override
  Widget build(BuildContext context) {
    this.context = context;
    this.cubit = context.read<TransactionDialogCubit>();

    return BlocBuilder<TransactionDialogCubit, TransactionDialogState>(
      bloc: cubit,
      buildWhen: (_, current) => current is TransactionDialogLoaded,
      builder: (context, state) {
        int numberOfSelectedMembers = (state as TransactionDialogLoaded).memberSelection.where((e) => e == true).length;
        List<Map<String, dynamic>> members = state.involvedMembers;

        final locked = state.sum == 0.0 || numberOfSelectedMembers <= 1;

        return GestureDetector(
          onPanDown: (value) {},
          onPanUpdate: locked
              ? null
              : (DragUpdateDetails details) =>
                  cubit.updateCircularSliderPositionStepwise(details, context.findRenderObject() as RenderBox),
          //onPanEnd: cubit.getInvolvedMembers(members),
          onVerticalDragStart: (_) {
            // prevent scroll view from winning vertical drag
          },
          onVerticalDragUpdate: locked
              ? null
              : (DragUpdateDetails details) =>
                  cubit.updateCircularSliderPositionStepwise(details, context.findRenderObject() as RenderBox),
          child: CustomPaint(
            size: Size(200, 200),
            painter: CircularSliderPainter(
              members,
              state.sum,
              locked,
            ))
        );
      },
    );
  }
}

class CircularSliderPainter extends CustomPainter {
  final List<Map<String, dynamic>> members;
  final double sum;
  bool lock;

  CircularSliderPainter(this.members, this.sum, this.lock);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.grey
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0;

    final radius = size.width / 2;
    final center = Offset(size.width / 2, size.height / 2);

    canvas.drawCircle(center, radius, paint);

    // Draw segments between handles
    final segmentPaint = Paint()
      ..color = Colors.grey
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10.0;

    for (int i = 0; i < members.length; i++) {
      final startAngle = members[(i - 1 + members.length) % members.length]['angle'];
      final endAngle = members[i]['angle'];
      final path = Path();
      path.arcTo(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        (endAngle - startAngle) % (2 * math.pi),
        false,
      );
      segmentPaint.color = Color.alphaBlend(
          this.lock
              ? Color.fromARGB(136, 97, 97, 97)
              : Color.fromARGB(0, 255, 255, 255),
          Color(members[i]['color']));
      canvas.drawPath(path, segmentPaint);
    }

    for (double angle in members.map((e) => e['angle'])) {
      _drawHandle(canvas, center, radius, angle);
    }

    if (this.lock) return;

    for (int i = 0; i < members.length; i++) {
      final double start = members[(i - 1 + members.length) % members.length]['angle'];
      final double end = members[i]['angle'];
      final labelPos = start + (end - start) % (2 * math.pi) / 2;

      _drawLabel(
          canvas,
          center,
          radius,
          labelPos > 2 * math.pi ? labelPos - 2 * math.pi : labelPos,
          members[i]['balance']);
    }
  }

  void _drawHandle(Canvas canvas, Offset center, double radius, double angle) {
    final handlePaint = Paint()
      ..color = Colors.grey
      ..style = PaintingStyle.fill;

    final handleCenter = Offset(
      center.dx + radius * math.cos(angle),
      center.dy + radius * math.sin(angle),
    );
    canvas.drawCircle(handleCenter, 15.0, handlePaint);
  }

  void _drawLabel(Canvas canvas, Offset center, double radius, double angle,
      double balance) {
    final labelCenter = Offset(
      center.dx + radius * math.cos(angle),
      center.dy + radius * math.sin(angle),
    );
    //canvas.drawCircle(labelCenter, 12.0, labelPaint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: labelCenter,
          width: 50,
          height: 20,
        ),
        Radius.circular(10),
      ),
      Paint()..color = Colors.white,
    );

    // Draw labels
    final textPainter = TextPainter(
      text: TextSpan(
        text: balance.toStringAsFixed(2) + ' €',
        style: TextStyle(color: Colors.black, fontSize: 12),
      ),
      textDirection: TextDirection.ltr,
    );
    textPainter.layout(minWidth: 0, maxWidth: 50);
    final offset = Offset(labelCenter.dx - textPainter.width / 2, labelCenter.dy - textPainter.height / 2);
    textPainter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) {
    return true;
  }
}
