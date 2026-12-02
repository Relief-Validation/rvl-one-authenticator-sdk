/// Identifies which OneAuth workflow owns a push notification challenge or action.
enum OneAuthPushFlowType {
  /// Device enrollment flow (`startEnrollmentFlow`).
  enrollment,

  /// Authentication type change flow (`startChangeAuthTypeFlow`).
  changeAuthType,

  /// Transaction signing & verification flow (`verifyTransaction`).
  transaction,
}

/// Metadata describing the currently active interactive push flow.
class OneAuthActivePushFlowContext {
  final OneAuthPushFlowType flowType;
  final String? sessionToken;
  final String? customerUniqueKey;
  final String? preferredAuthenticationType;
  final String? txnId;

  const OneAuthActivePushFlowContext({
    required this.flowType,
    this.sessionToken,
    this.customerUniqueKey,
    this.preferredAuthenticationType,
    this.txnId,
  });
}

/// Parses a flow-type string value into [OneAuthPushFlowType] if recognized.
OneAuthPushFlowType? parseOneAuthPushFlowType(dynamic rawValue) {
  if (rawValue == null) return null;
  final normalized = rawValue.toString().trim().toUpperCase().replaceAll('-', '_');
  if (normalized.isEmpty) return null;

  if (normalized == 'CHANGEAUTHTYPE' ||
      normalized == 'CHANGE_AUTH_TYPE' ||
      normalized == 'AUTH_TYPE_CHANGE' ||
      normalized.contains('CHANGE_AUTH') ||
      normalized.contains('AUTH_TYPE_CHANGE')) {
    return OneAuthPushFlowType.changeAuthType;
  }

  if (normalized == 'TRANSACTION' ||
      normalized == 'TXN' ||
      normalized == 'VERIFY_TRANSACTION' ||
      normalized.contains('TRANSACTION')) {
    return OneAuthPushFlowType.transaction;
  }

  if (normalized == 'ENROLLMENT' ||
      normalized == 'ENROLL' ||
      normalized.contains('ENROLL')) {
    return OneAuthPushFlowType.enrollment;
  }

  return null;
}

/// Resolves which of the three OneAuth flows an incoming push payload belongs to.
OneAuthPushFlowType resolveOneAuthPushFlowType(
  Map<String, dynamic> data, {
  OneAuthPushFlowType? activeFlow,
}) {
  // 1. Explicit internal or server flow markers take highest priority
  final explicitMarker = data['__oneAuthFlowType'] ??
      data['flowType'] ??
      data['flow_type'] ??
      data['flow'] ??
      data['eventType'] ??
      data['event_type'] ??
      data['action'];
  final parsedExplicit = parseOneAuthPushFlowType(explicitMarker);
  if (parsedExplicit != null) {
    return parsedExplicit;
  }

  // 2. Transaction payloads always carry a transaction identifier
  final txnId = data['txnId'] ?? data['txn_id'] ?? data['transactionId'];
  if (txnId != null && txnId.toString().trim().isNotEmpty) {
    return OneAuthPushFlowType.transaction;
  }

  // 3. Fall back to the currently active interactive flow (e.g. Change Auth Type vs Enrollment)
  if (activeFlow != null) {
    return activeFlow;
  }

  // 4. Default to enrollment when no transaction ID or active flow marker is present
  return OneAuthPushFlowType.enrollment;
}
