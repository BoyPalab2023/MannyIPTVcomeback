import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/account/account_sync.dart';

void main() {
  test('AccountSync Firebase transport library loads', () {
    expect(AccountSync.status.value, isEmpty);
  });
}
