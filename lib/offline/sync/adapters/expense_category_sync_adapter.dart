import '../../offline_constants.dart';
import '../sync_adapter.dart';

/// Expense category records (`expensecategories/{id}`). Admin-only on the
/// server. No screen writes categories locally yet, so this adapter only
/// makes the type syncable when one does; it adds no new write path.
class ExpenseCategorySyncAdapter extends SyncAdapter {
  const ExpenseCategorySyncAdapter();

  @override
  String get entityType => SyncEntity.expenseCategory;

  @override
  String get remotePath => 'expensecategories';

  @override
  String? get referenceType => ReferenceType.expenseCategory;

  @override
  int get dependencyRank => 5;
}
