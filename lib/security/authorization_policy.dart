/// Local authorization primitives for KaSheer application/domain services.
///
/// UI visibility is not an authorization boundary. Every command that changes
/// business data must call [AuthorizationPolicy.require] before executing.
enum KasheerRole {
  owner,
  supervisor,
  cashier,
  inventoryStaff,
  accountant,
  enterpriseAdministrator,
}

enum KasheerPermission {
  businessManage, userManage, outletManage, devicePair, deviceRevoke,
  moduleConfigure, productRead, productWrite, saleCreate, saleRead, saleVoid,
  refundCreate, discountApply, stockRead, stockAdjust, stockReceive,
  supplierManage, shiftOpen, shiftClose, cashMovement, expenseManage,
  reportRead, reportExport, auditRead, licenseManage,
}

class AuthorizationPrincipal {
  const AuthorizationPrincipal({
    required this.userId,
    required this.businessId,
    required this.role,
    this.outletIds = const {},
    this.additionalGrants = const {},
    this.explicitDenials = const {},
  });

  final String userId;
  final String businessId;
  final KasheerRole role;
  final Set<String> outletIds;
  final Set<KasheerPermission> additionalGrants;
  final Set<KasheerPermission> explicitDenials;
}

class AuthorizationPolicy {
  const AuthorizationPolicy();

  static const Set<KasheerPermission> _ownerPermissions = {
    KasheerPermission.businessManage, KasheerPermission.userManage,
    KasheerPermission.outletManage, KasheerPermission.devicePair,
    KasheerPermission.deviceRevoke, KasheerPermission.moduleConfigure,
    KasheerPermission.productRead, KasheerPermission.productWrite,
    KasheerPermission.saleCreate, KasheerPermission.saleRead,
    KasheerPermission.saleVoid, KasheerPermission.refundCreate,
    KasheerPermission.discountApply, KasheerPermission.stockRead,
    KasheerPermission.stockAdjust, KasheerPermission.stockReceive,
    KasheerPermission.supplierManage, KasheerPermission.shiftOpen,
    KasheerPermission.shiftClose, KasheerPermission.cashMovement,
    KasheerPermission.expenseManage, KasheerPermission.reportRead,
    KasheerPermission.reportExport, KasheerPermission.auditRead,
    KasheerPermission.licenseManage,
  };

  static const Map<KasheerRole, Set<KasheerPermission>> _rolePermissions = {
    KasheerRole.owner: _ownerPermissions,
    KasheerRole.enterpriseAdministrator: _ownerPermissions,
    KasheerRole.supervisor: {
      KasheerPermission.productRead, KasheerPermission.productWrite,
      KasheerPermission.saleCreate, KasheerPermission.saleRead,
      KasheerPermission.saleVoid, KasheerPermission.refundCreate,
      KasheerPermission.discountApply, KasheerPermission.stockRead,
      KasheerPermission.stockAdjust, KasheerPermission.stockReceive,
      KasheerPermission.supplierManage, KasheerPermission.shiftOpen,
      KasheerPermission.shiftClose, KasheerPermission.cashMovement,
      KasheerPermission.expenseManage, KasheerPermission.reportRead,
      KasheerPermission.reportExport, KasheerPermission.auditRead,
    },
    KasheerRole.cashier: {
      KasheerPermission.productRead, KasheerPermission.saleCreate,
      KasheerPermission.saleRead, KasheerPermission.shiftOpen,
      KasheerPermission.cashMovement,
    },
    KasheerRole.inventoryStaff: {
      KasheerPermission.productRead, KasheerPermission.productWrite,
      KasheerPermission.stockRead, KasheerPermission.stockAdjust,
      KasheerPermission.stockReceive, KasheerPermission.supplierManage,
    },
    KasheerRole.accountant: {
      KasheerPermission.saleRead, KasheerPermission.reportRead,
      KasheerPermission.reportExport, KasheerPermission.auditRead,
      KasheerPermission.expenseManage,
    },
  };

  bool allows(
    AuthorizationPrincipal principal,
    KasheerPermission permission, {
    required String businessId,
    String? outletId,
  }) {
    if (principal.userId.trim().isEmpty ||
        principal.businessId != businessId ||
        businessId.trim().isEmpty ||
        principal.explicitDenials.contains(permission)) {
      return false;
    }

    final hasPermission =
        _rolePermissions[principal.role]!.contains(permission) ||
        principal.additionalGrants.contains(permission);
    if (!hasPermission) return false;

    if (outletId != null && !principal.outletIds.contains(outletId)) {
      return false;
    }
    return true;
  }

  void require(
    AuthorizationPrincipal principal,
    KasheerPermission permission, {
    required String businessId,
    String? outletId,
  }) {
    if (!allows(principal, permission,
        businessId: businessId, outletId: outletId)) {
      throw AuthorizationException(permission);
    }
  }
}

class AuthorizationException implements Exception {
  const AuthorizationException(this.permission);
  final KasheerPermission permission;

  @override
  String toString() =>
      'Not authorized to perform ${permission.name} in this business scope.';
}
