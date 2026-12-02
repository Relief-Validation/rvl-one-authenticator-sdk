import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_auth/src/core/exceptions.dart';
import 'package:one_auth/src/core/utils.dart';

void main() {
  group('formatBiometricErrorMessage', () {
    test('maps LockedOut PlatformException to short readable message', () {
      final err = PlatformException(
        code: 'LockedOut',
        message:
            'The operation was canceled because the API is locked out due to too many attempts. This occurs after 5 failed attempts, and lasts for 30 seconds.',
      );

      final message = formatBiometricErrorMessage(err);
      expect(
        message,
        'Too many failed attempts. Please wait 30 seconds and try again.',
      );
      expect(message, isNot(contains('PlatformException')));
    });

    test('maps PermanentlyLockedOut to readable message', () {
      final err = PlatformException(code: 'PermanentlyLockedOut');
      expect(
        formatBiometricErrorMessage(err),
        'Biometrics locked. Unlock your device with your screen lock, then try again.',
      );
    });

    test('maps NotEnrolled and PasscodeNotSet to readable messages', () {
      expect(
        formatBiometricErrorMessage(PlatformException(code: 'NotEnrolled')),
        'No biometrics enrolled on this device. Please set up biometrics in Settings.',
      );
      expect(
        formatBiometricErrorMessage(PlatformException(code: 'PasscodeNotSet')),
        'No device screen lock set. Please enable a PIN, pattern, or password in Settings.',
      );
    });

    test('preserves OneAuthException message and sanitizes unknown errors', () {
      expect(
        formatBiometricErrorMessage(OneAuthException('Server rejected signature')),
        'Server rejected signature',
      );
      expect(
        formatBiometricErrorMessage(PlatformException(code: 'UnknownCode')),
        'Biometric authentication failed. Please try again.',
      );
      expect(
        formatBiometricErrorMessage(Exception('raw internal error')),
        'Biometric authentication failed. Please try again.',
      );
    });
  });
}
