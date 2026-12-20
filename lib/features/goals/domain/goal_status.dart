import 'financial_goal.dart';
import 'goal_funding.dart';
import 'goal_projection.dart';

enum GoalStatus {
  planning('Planning'),
  active('Active'),
  onTrack('On track'),
  atRisk('At risk'),
  behindSchedule('Behind schedule'),
  completed('Completed'),
  paused('Paused'),
  cancelled('Cancelled');

  const GoalStatus(this.label);

  final String label;

  bool get isOpen => this != completed && this != cancelled && this != paused;
}

/// Derives the status of a goal from actual progress, the target date and
/// the planned contributions. The rules, in order:
///
/// 1. Cancelled, paused or marked complete by the user.
/// 2. Completed when the funding value reached the target.
/// 3. Planning when the start date is ahead, or when nothing is funded and
///    there is neither a deadline nor a planned contribution to measure.
/// 4. Active when funded but without a deadline to measure against.
/// 5. Behind schedule when the deadline passed.
/// 6. On track when the projection reaches the target by the deadline.
/// 7. At risk when the projected shortfall is at most
///    [atRiskShortfallShare] of the target, otherwise behind schedule.
class GoalStatusEvaluator {
  const GoalStatusEvaluator._();

  static const double atRiskShortfallShare = 0.15;

  static GoalStatus evaluate({
    required FinancialGoal goal,
    required GoalFunding funding,
    required GoalProjection projection,
    required DateTime now,
  }) {
    switch (goal.lifecycle) {
      case GoalLifecycle.cancelled:
        return GoalStatus.cancelled;
      case GoalLifecycle.paused:
        return GoalStatus.paused;
      case GoalLifecycle.completed:
        return GoalStatus.completed;
      case GoalLifecycle.active:
        break;
    }
    if (funding.isFunded) return GoalStatus.completed;
    if (goal.startDate.isAfter(now)) return GoalStatus.planning;
    final deadline = goal.targetDate;
    if (deadline == null) {
      return funding.hasFunding ? GoalStatus.active : GoalStatus.planning;
    }
    if (!funding.hasFunding && goal.plannedContributionMinor == 0) {
      return GoalStatus.planning;
    }
    if (now.isAfter(deadline)) return GoalStatus.behindSchedule;
    final shortfall = projection.shortfallMinor ?? 0;
    if (shortfall <= 0) return GoalStatus.onTrack;
    return shortfall <= goal.targetMinor * atRiskShortfallShare
        ? GoalStatus.atRisk
        : GoalStatus.behindSchedule;
  }
}
