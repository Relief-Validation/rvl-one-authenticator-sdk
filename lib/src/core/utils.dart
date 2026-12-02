import 'dart:convert';
import 'package:flutter/services.dart';
import 'exceptions.dart';

/// Formats raw number matching code or notification number to preserve leading zeros
/// and full string format (e.g. "012").
String? formatNumberMatchingCode(dynamic rawCode) {
  if (rawCode == null) return null;
  final str = rawCode.toString().trim();
  if (str.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(str) && str.length < 3) {
    return str.padLeft(3, '0');
  }
  return str;
}

/// Generates 3 distinct shuffled number-matching choices guaranteed to include [code].
List<String> generateNumberMatchingChoices(String code) {
  final target = code.trim().isNotEmpty ? code.trim() : '108';
  final codeInt = int.tryParse(target) ?? 108;
  final targetLen = target.isNotEmpty ? target.length : 3;

  final choices = <String>[target];
  final offsets = [17, 43, 71, 97];
  for (final offset in offsets) {
    if (choices.length >= 3) break;
    final candidate = ((codeInt + offset) % 150 + 10).toString().padLeft(targetLen, '0');
    if (!choices.contains(candidate)) {
      choices.add(candidate);
    }
  }

  return choices..shuffle();
}

/// Returns true when a push challenge payload represents a user denial or failure.
bool isPushPayloadDenied(Map<String, dynamic> data) {
  final status = data['status']?.toString().toUpperCase();
  final userResp = data['userResponse']?.toString().toLowerCase();
  return status == 'DECLINED' ||
      status == 'DENIED' ||
      status == 'REJECTED' ||
      status == 'FAILED' ||
      userResp == 'false' ||
      userResp == 'no';
}

/// Returns true when a push challenge payload represents an explicit approval.
bool isPushPayloadApproved(
  Map<String, dynamic> data, {
  bool includeUserApproved = false,
}) {
  final status = data['status']?.toString().toUpperCase();
  final userResp = data['userResponse']?.toString().toLowerCase();
  if (userResp == 'false' || userResp == 'no') return false;

  return status == 'VERIFIED' ||
      status == 'SUCCESS' ||
      status == 'APPROVED' ||
      (includeUserApproved && status == 'USER_APPROVED');
}

/// Extracts a human-readable error message from a backend API response body.
String formatApiErrorMessage(dynamic data, [String? fallback]) {
  Map<String, dynamic>? dataMap;

  if (data is Map<String, dynamic>) {
    dataMap = data;
  } else if (data is Map) {
    dataMap = Map<String, dynamic>.from(data);
  } else if (data is String && data.trim().isNotEmpty) {
    try {
      final parsed = jsonDecode(data);
      if (parsed is Map) {
        dataMap = Map<String, dynamic>.from(parsed);
      }
    } catch (_) {}
  }

  if (dataMap != null) {
    final mainMsg = dataMap['message']?.toString() ??
        dataMap['error']?.toString() ??
        dataMap['reason']?.toString() ??
        dataMap['detail']?.toString();

    String? detailsMsg;
    final detailsRaw = dataMap['details'];

    if (detailsRaw != null) {
      if (detailsRaw is Map) {
        detailsMsg = detailsRaw['message']?.toString() ??
            detailsRaw['error']?.toString() ??
            detailsRaw['reason']?.toString() ??
            detailsRaw['detail']?.toString();
      } else if (detailsRaw is String && detailsRaw.trim().isNotEmpty) {
        try {
          final parsedDetails = jsonDecode(detailsRaw);
          if (parsedDetails is Map) {
            detailsMsg = parsedDetails['message']?.toString() ??
                parsedDetails['error']?.toString() ??
                parsedDetails['reason']?.toString() ??
                parsedDetails['detail']?.toString();
          } else {
            detailsMsg = detailsRaw;
          }
        } catch (_) {
          detailsMsg = detailsRaw;
        }
      }
    }

    if (mainMsg != null && mainMsg.trim().isNotEmpty) {
      final cleanMain = mainMsg.trim();
      if (detailsMsg != null && detailsMsg.trim().isNotEmpty) {
        final cleanDetails = detailsMsg.trim();
        if (cleanDetails != cleanMain && !cleanMain.contains(cleanDetails)) {
          final separator = cleanMain.endsWith('.') ||
                  cleanMain.endsWith('!') ||
                  cleanMain.endsWith('?')
              ? ' '
              : ': ';
          return '$cleanMain$separator$cleanDetails';
        }
      }
      return cleanMain;
    } else if (detailsMsg != null && detailsMsg.trim().isNotEmpty) {
      return detailsMsg.trim();
    }
  }

  return fallback ?? 'An unexpected network error occurred.';
}

/// Converts raw biometric / `local_auth` exceptions into short, user-friendly messages.
String formatBiometricErrorMessage(Object error) {
  if (error is OneAuthException) {
    return error.message;
  }

  if (error is PlatformException) {
    switch (error.code.toLowerCase()) {
      case 'lockedout':
        return 'Too many failed attempts. Please wait 30 seconds and try again.';
      case 'permanentlylockedout':
        return 'Biometrics locked. Unlock your device with your screen lock, then try again.';
      case 'notenrolled':
        return 'No biometrics enrolled on this device. Please set up biometrics in Settings.';
      case 'passcodenotset':
        return 'No device screen lock set. Please enable a PIN, pattern, or password in Settings.';
      case 'notavailable':
      case 'otheroperatingsystem':
        return 'Biometric authentication is not available on this device.';
      case 'auth_in_progress':
        return 'Biometric verification is already in progress.';
      default:
        return 'Biometric authentication failed. Please try again.';
    }
  }

  return 'Biometric authentication failed. Please try again.';
}
