import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';

class FundGoalsScreen extends StatelessWidget {
  const FundGoalsScreen({super.key});

  Future<void> _add(BuildContext context) async {
    if (!await requirePro(context, 'fund_goals')) return;
    if (!context.mounted) return;
    final title = TextEditingController();
    final target = TextEditingController();
    final goalId = newId();
    var saved = false;
    await showAppSheet(
      context,
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('new_goal'), style: T.h2),
          const SizedBox(height: 12),
          FieldBlock(label: context.tr('goal_title'), child: TextField(controller: title)),
          const SizedBox(height: 12),
          FieldBlock(
              label: context.tr('target_pkr'),
              child: TextField(controller: target, keyboardType: TextInputType.number)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () {
              final t = int.tryParse(target.text.trim()) ?? 0;
              if (title.text.trim().isEmpty || t <= 0) return;
              if (saved) return; // second tap while the sheet closes
              saved = true;
              context.read<AppState>().saveGoal(FundGoal(id: goalId, title: title.text.trim(), target: t));
              Navigator.pop(context);
            },
            child: Text(context.tr('save')),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('fund_goals'))),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        backgroundColor: C.g700,
        foregroundColor: Colors.white,
        onPressed: () => _add(context),
        child: const Icon(Icons.add),
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (final g in s.data.goals) ...[
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.title, style: T.h2),
              const SizedBox(height: 8),
              ProgressBar(s.goalRaised(g) / g.target),
              const SizedBox(height: 8),
              Text(context.tr('goal_raised',
                  {'a': pkr(s.goalRaised(g)), 'b': pkr(g.target), 'n': s.goalSupporters(g)}), style: T.sub),
              const SizedBox(height: 8),
              for (final e in s.liveEntries.where((e) => e.fundGoalId == g.id))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [
                    Expanded(child: Text(e.partyName, style: T.body)),
                    Text(pkr(e.amount), style: T.grotesk(14, 700, C.success)),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 12),
        ],
        if (s.data.goals.isEmpty)
          EmptyState(
            icon: Icons.flag_outlined,
            title: context.tr('fund_goals'),
            subtitle: context.tr('pro_f3'),
          ),
      ]),
    );
  }
}
