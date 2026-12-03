/// Pure rules for the collect form: which EMI is being collected, how much a partial payment may be, what moves to the
/// next EMI, and how the amount splits between cash and the online (UPI / card) part. The server re-checks all of it.
library;

import '../../../core/format/money.dart';
import 'field_models.dart';

enum CollectAmount { full, partial }

enum CollectMethod {
  cash('Cash'),
  online('Online (UPI / card)'),
  both('Both');

  const CollectMethod(this.label);
  final String label;
}

/// The oldest instalment that is not fully paid, and the one after it (where a partial payment's rest goes).
class CollectTarget {
  const CollectTarget({required this.loanId, required this.current, this.next, required this.outstandingPaise});
  final String loanId;
  final Instalment current;
  final Instalment? next;
  final int outstandingPaise;

  /// Null when nothing is left to collect.
  static CollectTarget? of(AgentLoan loan) {
    final all = [...loan.instalments]..sort((a, b) => a.n.compareTo(b.n));
    final i = all.indexWhere((x) => x.paidPaise < x.duePaise);
    if (i < 0) return null;
    return CollectTarget(loanId: loan.loanId, current: all[i], next: i + 1 < all.length ? all[i + 1] : null, outstandingPaise: loan.outstandingPaise);
  }

  /// What is left to pay on the current instalment.
  int get leftPaise => current.duePaise - current.paidPaise;

  /// A partial payment carries the rest to the next instalment, so the last one cannot be paid partly.
  bool get canPartial => next != null;

  /// What a partial payment of [paidPaise] moves onto the next instalment.
  int carryPaise(int paidPaise) => leftPaise - paidPaise;

  /// Turns the form into the request, or says what to fix. [partialPaise] / [cashPaise] are null when empty or not a
  /// whole-rupee amount; [cashPaise] is only read for [CollectMethod.both].
  ({CollectionDraft? draft, String? error}) plan({required CollectAmount amount, required CollectMethod method, int? partialPaise, int? cashPaise}) {
    final partial = amount == CollectAmount.partial;
    if (partial && !canPartial) return (draft: null, error: 'This is the last EMI, so nothing can move to a next one. Collect the full amount.');
    if (partial && partialPaise == null) return (draft: null, error: 'Enter the amount the customer is paying, in whole rupees.');
    if (partial && (partialPaise! <= 0 || partialPaise >= leftPaise)) {
      return (draft: null, error: 'A partial payment must be more than ₹0 and less than ${formatPaise(leftPaise)}.');
    }
    final total = partial ? partialPaise! : leftPaise;
    final (cash, online) = switch (method) {
      CollectMethod.cash => (total, 0),
      CollectMethod.online => (0, total),
      CollectMethod.both => (cashPaise ?? -1, total - (cashPaise ?? -1)),
    };
    if (method == CollectMethod.both && (cash <= 0 || online <= 0)) {
      return (draft: null, error: 'For both, the cash part must be more than ₹0 and less than ${formatPaise(total)}.');
    }
    return (draft: CollectionDraft(loanId: loanId, cashPaise: cash, onlinePaise: online, carryForward: partial), error: null);
  }
}
