import 'package:fl_clash/my_plan/managed_surface.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isHorizonManagedProfile detects Horizon profiles and excludes third-party profiles', () {
    expect(
      isHorizonManagedProfile(
        profileId: 10,
        profileUrl: 'https://panel.example.test/api/sub/token',
        sessionServerHost: 'panel.example.test',
        managedProfileIds: const {},
        appliedProfileId: null,
        hasHorizonCfHeader: false,
      ),
      isTrue,
    );
    expect(
      isHorizonManagedProfile(
        profileId: 11,
        profileUrl: 'https://other.example.net/sub/abc',
        sessionServerHost: 'panel.example.test',
        managedProfileIds: const {11},
        appliedProfileId: null,
        hasHorizonCfHeader: false,
      ),
      isTrue,
    );
    expect(
      isHorizonManagedProfile(
        profileId: 12,
        profileUrl: 'https://other.example.net/config.yaml',
        sessionServerHost: 'panel.example.test',
        managedProfileIds: const {11},
        appliedProfileId: 11,
        hasHorizonCfHeader: true,
      ),
      isTrue,
    );
    expect(
      isHorizonManagedProfile(
        profileId: 99,
        profileUrl: 'https://thirdparty.example.org/clash.yaml',
        sessionServerHost: 'panel.example.test',
        managedProfileIds: const {10, 11},
        appliedProfileId: 10,
        hasHorizonCfHeader: false,
      ),
      isFalse,
    );
  });
}
