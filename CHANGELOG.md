## 0.14.1

* Derived TOTP secret from enrollment nonce, exposed `sessionToken`, and added enrollment nonce fallback fetch with retry button in TOTP setup.
* Validated number matching and failure responses in Change Auth Type flow with unit tests.
* Updated `README.md` with Number Matching, custom environment alignment, CBS API examples, and version reference `v0.14.1`.

## 0.14.0

* Migrated `android/build.gradle` to AGP 9 / Built-in Kotlin (removed `apply plugin: 'kotlin-android'`, migrated `kotlinOptions` to `compilerOptions`, updated `compileSdk` to `36` and `minSdk` to `23`).
* Handled nullable `PackageInfo.signingInfo` in `OneAuthPlugin.kt` for Android API 36 compatibility.
* Upgraded dependencies: `freerasp` to `^9.1.0` (updated `SecurityService` config parameters), `device_info_plus` to `^13.3.0`, `package_info_plus` to `^10.2.2`, and `flutter_secure_storage` to `^11.2.0`.
* Raised minimum iOS deployment target to `13.0` (required by `freerasp ^9.1.0`).
* Updated `README.md` requirements, AGP 9 / Built-in Kotlin notes, host dependency compatibility, and version reference to `v0.14.0`.

## 0.13.0

* Isolated push flows (`PushFlowType`), added `OneAuthChangeAuthTypePushScreen`, and extracted flow orchestrators for enrollment, auth type change, and transaction verification.
* Enforced enrollment/transfer guards and added unit tests (`enrollment_transfer_guard_test.dart`, `push_flow_separation_test.dart`).
* Refactored shared push challenge widgets (`push_challenge_widgets.dart`) and utilities, updated verification push streams, and added controller disposal.
* Updated API error message formatting, fresh key attestation, push notification handling, and local enrollment data cleanup.
* Updated `README.md` version reference to `v0.13.0`.

## 0.12.7

* Updated auth type change flow and completion callbacks.
* Updated `README.md` version reference to `v0.12.7`.

## 0.12.6

* Reused existing CSR and keypair during enrollment and added clear CSR data support.
* Updated `README.md` version reference to `v0.12.6`.

## 0.12.5

* Removed automatic notification permission request from FCM initialization and moved notification permission check to OneAuth flows.
* Updated `README.md` version reference to `v0.12.5`.

## 0.12.4

* Added notification icon fallback and requested notification permission on initialization.
* Updated `README.md` version reference to `v0.12.4`.

## 0.12.3

* Updated auth type change navigation and push approval actions.
* Updated `README.md` version reference to `v0.12.3`.

## 0.12.2

* Updated notification permission handling.
* Updated `README.md` version reference to `v0.12.2`.

## 0.12.1

* Passed and saved TOTP secret from the `choose_type` API response in the change TOTP setup flow.
* Updated `README.md` version reference to `v0.12.1`.

## 0.12.0

* Preserved device binding on logout (`clearSession()`) and added account mismatch validation in `OneAuth`.
* Added explicit notification permission request method (`requestNotificationPermission`) in `OneAuth` and `PushManager`.
* Added deterministic notification IDs and updated notification permissions and foreground push handling in `PushManager`.
* Exposed `nonceBase64` on `OneAuth` / `OneAuthInterface` and updated TOTP secret generation.
* Updated enrollment status flow with `isAlreadyValid` check across enrollment, PIN verification, and TOTP setup screens.
* Updated `README.md` with Android notification icon drawable requirements, host/bank app wording, and version reference.

## 0.11.0

* Added `clearSession()` method to `OneAuth` / `OneAuthInterface` to clear active session tokens, authenticator user ID, and temporary state during logout.
* Exported `OneAuthException` classes (`src/core/exceptions.dart`) from `package:one_auth/one_auth.dart`.
* Improved API error message extraction in `ErrorInterceptor` and `OneAuth` network calls (parsing `message`, `error`, `reason`, and `detail` from both JSON maps and JSON strings).
* Improved error display in PIN, TOTP, Biometric, Push, and Change Auth Type screens to surface clean `OneAuthException` messages via `OneAuthSnackBar`.
* Added enrollment nonce fallback in TOTP setup when generating a TOTP secret.
* Updated `README.md` setup guide (`strings.xml` alternative to `google-services.json`, `clearSession()` usage, and version reference).

## 0.10.1

* Exported `FirebaseOptions` from `package:one_auth/one_auth.dart`.
* Added comprehensive 3-step Push Notifications & Firebase setup guide in `README.md`.
* Documented Android notification channel and icon metadata requirements.

## 0.10.0

* Added session token support to `PushManager` for auth type change verification in background challenge handling.
* Enhanced push challenge notification listener to dispatch both approved and declined states immediately.
* Added interactive tap handlers on push verification screen banner buttons (YES / NO) for direct confirmation and denial handling.
* Added `USE_BIOMETRIC` permission declaration in Android manifest.
* Removed hardcoded credentials and improved security configurations.

## 0.9.0

* Added Change Authentication Type feature (`startChangeAuthTypeFlow`).
* Added `OneAuthChangeAuthTypeScreen` supporting switches between PIN, Biometrics, TOTP, and Push notification with number matching.
* Added backend session APIs: `initiateAuthTypeChange`, `chooseAuthType`, `sendAuthTypeNotification`, `verifyAuthTypeChange`, and `confirmAuthTypeChange`.
* Added active status validation (`OneAuth is not Active`) before allowing authentication type change.
* Refactored screen exports into modular `screens.dart`.

## 0.8.0

* Public IP added.

## 0.7.0

* Added `TransactionHashService` supporting SHA-256 canonical JSON transaction hashing and payload verification.
* Exposed `TransactionHashService` and `TransactionChallengeRequest` in public SDK API exports.
* Enhanced `OneAuth` transaction challenge creation and signing orchestration (`createTransactionChallenge`, `submitTransactionSignature`).
* Added `OneAuthSnackBar` UI notification component for styled feedback messages.
* Comprehensive documentation and integration guide updates in `README.md`.

## 0.6.0

* Added `SecurityService` with real-time threat monitoring stream (`threatStream`), detecting root/jailbreak, emulators, debuggers, hooking frameworks (Frida), and active VPN connections.
* Added native Android threat detection and security alert handling via `OneAuthPlugin`.
* Integrated end-to-end MFA Enrollment Flow (`startEnrollmentFlow`) and Transaction Signing & Verification (`verifyTransaction`) into SDK orchestration.
* Enhanced TOTP setup flow, responsive PIN verification, and Push approval UI components.

## 0.5.0

* Added `deviceName` extraction (Android model/manufacturer and iOS device name) included in CSR submission payload.
* Updated CSR submit documentation and navigation flow sample code.

## 0.4.0

* Added Biometric verification screen (`OneAuthBiometricVerificationScreen`).
* Integrated biometric authentication flow into transaction signing and MFA navigation.
* Enhanced enrollment persistence and recovery for biometric authentications.
* Documentation updates and code improvements.

## 0.3.0

* Added Push Notification authentication flow (Push setup, approval, and verification with number matching).
* Added in-app notification banner widget (`OneAuthNotificationBanner`).
* Enhanced PIN verification and secure ID manager.
* Updated Firebase messaging and environment configurations.
* General performance optimizations and SDK improvements.

## 0.2.0

* Added TOTP authentication flow and responsive TOTP PIN input widget.
* Added hardware-backed Certificate Signing Request (CSR) and attestation manager (`OneAuthCsrManager`).
* Improved error handling across authentication flows and HTTP requests.
* Code refactoring and static analysis improvements.

## 0.1.0

* Initial release of OneAuth SDK.
* Multi-factor authentication (Biometrics, PIN, TOTP, Push).
* Automated client handshake and pre-authenticated Dio networking.
* Obfuscated environment config and secure storage support.
