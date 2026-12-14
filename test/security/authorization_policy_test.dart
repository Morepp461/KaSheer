import 'package:flutter_test/flutter_test.dart';
import 'package:kasheer/security/authorization_policy.dart';

void main() {
  const policy = AuthorizationPolicy();

  AuthorizationPrincipal principal(
    KasheerRole role, {
    String business = 'business-1',
    Set<String> outlets = const {'outlet-1'},
    Set<KasheerPermission> grants = const {},
    Set<KasheerPermission> denials = const {},
  }) => AuthorizationPrincipal(
    userId: 'user-1',
    businessId: business,
    role: role,
    outletIds: outlets,
    additionalGrants: grants,
    explicitDenials: denials,
  );

  group('AuthorizationPolicy', () {
    test('cashier can create sales but cannot refund or export', () {
      final cashier = principal(KasheerRole.cashier);
      expect(policy.allows(cashier, KasheerPermission.saleCreate,
          businessId: 'business-1', outletId: 'outlet-1'), isTrue);
      expect(policy.allows(cashier, KasheerPermission.refundCreate,
          businessId: 'business-1', outletId: 'outlet-1'), isFalse);
      expect(policy.allows(cashier, KasheerPermission.reportExport,
          businessId: 'business-1', outletId: 'outlet-1'), isFalse);
    });

    test('explicit denial overrides role and additional grant', () {
      final user = principal(KasheerRole.owner,
        grants: {KasheerPermission.refundCreate},
        denials: {KasheerPermission.refundCreate});
      expect(policy.allows(user, KasheerPermission.refundCreate,
          businessId: 'business-1'), isFalse);
    });

    test('business boundary is mandatory', () {
      expect(policy.allows(principal(KasheerRole.owner),
          KasheerPermission.saleRead, businessId: 'another-business'), isFalse);
    });

    test('outlet boundary is mandatory', () {
      expect(policy.allows(principal(KasheerRole.supervisor),
          KasheerPermission.saleRead,
          businessId: 'business-1', outletId: 'outlet-2'), isFalse);
    });

    test('empty outlet scope grants no outlet access', () {
      expect(policy.allows(principal(KasheerRole.owner, outlets: {}),
          KasheerPermission.saleRead,
          businessId: 'business-1', outletId: 'outlet-1'), isFalse);
    });

    test('a scoped additional grant can add a permission', () {
      final user = principal(KasheerRole.cashier,
        grants: {KasheerPermission.refundCreate});
      expect(policy.allows(user, KasheerPermission.refundCreate,
          businessId: 'business-1', outletId: 'outlet-1'), isTrue);
    });

    test('require throws a typed exception on denial', () {
      expect(() => policy.require(principal(KasheerRole.cashier),
          KasheerPermission.userManage, businessId: 'business-1'),
          throwsA(isA<AuthorizationException>()));
    });
  });
}
