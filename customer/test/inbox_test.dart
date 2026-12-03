import 'package:customer/features/inbox/domain/inbox_repository.dart';
import 'package:customer/features/inbox/presentation/inbox_providers.dart';
import 'package:customer/features/inbox/presentation/screens/inbox_screens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeInbox implements InboxRepository {
  bool markedAll = false;

  @override
  Future<NotificationFeed> notifications() async => NotificationFeed.fromJson({
        'unread': 1,
        'notifications': [
          {'id': 'n1', 'title': 'Payment received', 'body': 'We got your instalment', 'read': false, 'createdAt': '2026-12-01T10:00:00Z'},
        ],
      });
  @override
  Future<void> markAllRead() async => markedAll = true;
  @override
  Future<List<LoanDocument>> documents(String loanId) async => [
        LoanDocument.fromJson({'docId': 'd1', 'title': 'Loan agreement', 'status': 'active', 'serial': 'SM-001'}),
        LoanDocument.fromJson({'docId': 'd2', 'title': 'Receipt', 'status': 'revoked'}),
      ];
  @override
  Future<Uri> documentLink(String docId) async => Uri.parse('https://example.test/$docId');
  @override
  Future<RewardsSummary> rewards() async => RewardsSummary.fromJson({
        'rewards': [
          {'rwdId': 'r1', 'amountPaise': 50000, 'status': 'paid'},
        ],
        'totals': {'pendingPaise': 25000, 'paidPaise': 50000},
      });
}

Widget _app(Widget child, List<Override> overrides) => ProviderScope(overrides: overrides, child: MaterialApp(home: child));

void main() {
  test('RewardsSummary reads totals and rewards', () {
    final s = RewardsSummary.fromJson({
      'rewards': [
        {'rwdId': 'r1', 'amountPaise': 100, 'status': 'pending'},
      ],
      'totals': {'pendingPaise': 100, 'paidPaise': 0},
    });
    expect(s.rewards.single.status, 'pending');
    expect(s.pendingPaise, 100);
  });

  test('only an active document can be opened', () {
    expect(LoanDocument.fromJson({'docId': 'a', 'status': 'active'}).canOpen, isTrue);
    expect(LoanDocument.fromJson({'docId': 'a', 'status': 'revoked'}).canOpen, isFalse);
    expect(LoanDocument.fromJson({'docId': 'a'}).canOpen, isFalse);
  });

  testWidgets('notifications screen lists messages and marks all read', (tester) async {
    final repo = _FakeInbox();
    await tester.pumpWidget(_app(const NotificationsScreen(), [inboxRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();
    expect(find.text('Payment received'), findsOneWidget);
    await tester.tap(find.text('Mark all read'));
    await tester.pumpAndSettle();
    expect(repo.markedAll, isTrue);
  });

  testWidgets('documents screen flags a withdrawn paper', (tester) async {
    await tester.pumpWidget(_app(const LoanDocumentsScreen(loanId: 'ln_1'), [inboxRepositoryProvider.overrideWithValue(_FakeInbox())]));
    await tester.pumpAndSettle();
    expect(find.text('Loan agreement'), findsOneWidget);
    expect(find.text('Withdrawn'), findsOneWidget);
  });
}
