import 'package:commstat_go/saved_groups.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('normalizes group names', () {
    expect(SavedGroups.normalize('watcher'), '@WATCHER');
    expect(SavedGroups.normalize(' @ghostnet '), '@GHOSTNET');
    expect(SavedGroups.normalize('toolongname'), isNull);
    expect(SavedGroups.normalize(''), isNull);
  });

  test('saves groups and last used values', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await SavedGroups.load(), SavedGroups.defaults);
    await SavedGroups.save(['@A', '@B']);
    expect(await SavedGroups.load(), ['@A', '@B']);
    await LastUsed.set('report_grid', 'EM63');
    expect(await LastUsed.get('report_grid'), 'EM63');
    expect(await LastUsed.get('nothing'), '');
  });
}
