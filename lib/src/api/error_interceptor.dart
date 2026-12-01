import 'dart:convert';
import 'package:dio/dio.dart';

class ErrorInterceptor extends Interceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    String errorMessage;

    switch (err.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        errorMessage = 'Connection timed out. Please check your internet connection and try again.';
        break;
      case DioExceptionType.badResponse:
        final data = err.response?.data;
        if (data != null) {
          errorMessage = _formatApiErrorMessage(data, 'The server responded with an error (${err.response?.statusCode}).');
        } else {
          errorMessage = 'The server responded with an error (${err.response?.statusCode}).';
        }
        break;
      case DioExceptionType.cancel:
        errorMessage = 'The request was cancelled.';
        break;
      case DioExceptionType.connectionError:
        errorMessage = 'No internet connection detected. Please check your network settings.';
        break;
      case DioExceptionType.badCertificate:
        errorMessage = 'Secure connection failed. Please ensure your device clock is correct.';
        break;
      default:
        errorMessage = 'An unexpected network error occurred. Please try again later.';
    }

    // Create a new DioException with the friendly message as the error object
    final friendlyException = DioException(
      requestOptions: err.requestOptions,
      response: err.response,
      type: err.type,
      error: errorMessage,
      message: errorMessage,
    );

    return handler.next(friendlyException);
  }

  static String _formatApiErrorMessage(dynamic data, [String? fallback]) {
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
      String? mainMsg = dataMap['message']?.toString() ??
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
            final separator = cleanMain.endsWith('.') || cleanMain.endsWith('!') || cleanMain.endsWith('?')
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
}
