import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// 保存错题 / 生成分析之后跳到详情页。
///
/// 先把「题库」列表铺回 tab 分支，再把详情压到根导航器：
/// 这样详情页返回会回到列表，切回「题库」tab 也不会停在详情页。
void openQuestionAfterSave(BuildContext context, int questionId) {
  final router = GoRouter.of(context);
  router.go('/bank');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    router.push('/questions/$questionId');
  });
}

/// 正常编辑返回来源；独立打开编辑页时，重建题库 → 详情栈。
void leaveQuestionEditor(BuildContext context, int questionId) {
  if (context.canPop()) {
    context.pop();
  } else {
    openQuestionAfterSave(context, questionId);
  }
}
