import 'package:flutter/material.dart';

import '../app_state.dart';
import '../theme.dart';
import 'common.dart';

Future<bool> showConsultationCancelDialog(
  BuildContext context,
  String consultationId,
) async {
  final state = AppScope.of(context);
  final cancelled = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ConsultationCancelDialog(
      onConfirm: () => state.cancelMemberConsultation(consultationId),
    ),
  );
  if (cancelled == true && context.mounted) {
    AppSnackbar.success(context, '상담을 취소했어요.');
  }
  return cancelled == true;
}

class _ConsultationCancelDialog extends StatefulWidget {
  const _ConsultationCancelDialog({required this.onConfirm});

  final Future<void> Function() onConfirm;

  @override
  State<_ConsultationCancelDialog> createState() =>
      _ConsultationCancelDialogState();
}

class _ConsultationCancelDialogState extends State<_ConsultationCancelDialog> {
  bool _submitting = false;
  bool _failed = false;

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _failed = false;
    });
    try {
      await widget.onConfirm();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_submitting,
    child: AlertDialog(
      scrollable: true,
      title: const Text('상담을 취소할까요?'),
      content: _failed
          ? Text(
              '상담을 취소하지 못했어요. 잠시 후 다시 시도해주세요.',
              key: const ValueKey('consultation-cancel-error'),
              style: TextStyle(color: context.setflowColors.error),
            )
          : const Text('취소한 상담은 과거 상담 이력에서 볼 수 있어요.'),
      actions: [
        TextButton(
          key: const ValueKey('consultation-cancel-keep'),
          onPressed: _submitting ? null : () => Navigator.pop(context, false),
          child: const Text('이대로 두기'),
        ),
        FilledButton(
          key: const ValueKey('consultation-cancel-confirm'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? '취소하는 중…' : '상담 취소'),
        ),
      ],
    ),
  );
}
