import '../api_client.dart';
import '../models/campus_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';
import 'account_api.dart';

/// `/api/campus/affiliation*`, `/api/academics/colleges`,
/// `/api/auth/request-college`, `/api/users/campus`, `/api/users/directory`.
class CampusApi {
  CampusApi(this._client);

  final ApiClient _client;

  /// `GET /api/campus/affiliation`.
  Future<CampusAffiliationStatus> getAffiliation() => _client.get(
        '/api/campus/affiliation',
        CampusAffiliationStatus.fromJson,
      );

  /// `POST /api/campus/affiliation/otp`.
  Future<OtpChallenge> sendAffiliationOtp({
    required String collegeId,
    required String email,
    String? reauthToken,
  }) =>
      _client.post(
        '/api/campus/affiliation/otp',
        OtpChallenge.fromJson,
        body: <String, Object?>{
          'collegeId': collegeId,
          'email': email,
          if (reauthToken != null && reauthToken.isNotEmpty)
            'reauthToken': reauthToken,
        },
      );

  /// `POST /api/campus/affiliation/verify`.
  Future<CampusAffiliationView> verifyAffiliationOtp({
    required String code,
    String? reauthToken,
  }) =>
      _client.post(
        '/api/campus/affiliation/verify',
        (data) {
          final map = JsonReader.mapOrNull(data);
          final inner = map?['affiliation'];
          return CampusAffiliationView.fromJson(inner ?? data);
        },
        body: <String, Object?>{
          'code': code,
          if (reauthToken != null && reauthToken.isNotEmpty)
            'reauthToken': reauthToken,
        },
      );

  /// `DELETE /api/campus/affiliation`.
  Future<void> removeAffiliation({String? reauthToken, String? password}) =>
      _client.delete(
        '/api/campus/affiliation',
        ApiClient.ignoreBody,
        body: <String, Object?>{
          if (reauthToken != null && reauthToken.isNotEmpty)
            'reauthToken': reauthToken,
          if (password != null && password.isNotEmpty) 'password': password,
        },
      );

  /// `GET /api/academics/colleges` (public).
  Future<List<CollegeOption>> getColleges() => _client.get(
        '/api/academics/colleges',
        (data) {
          final map = JsonReader.mapOrNull(data);
          final raw = map != null ? map['colleges'] : data;
          if (raw is! List) return const <CollegeOption>[];
          return List.unmodifiable([
            for (final item in raw)
              if (item is Map) CollegeOption.fromJson(item),
          ]);
        },
        flags: const RequestFlags(public: true),
      );

  /// `POST /api/auth/request-college` (public, exact 4 fields).
  Future<Map<String, Object?>> requestCollege({
    required String name,
    required String collegeName,
    required String collegeEmail,
    required String personalEmail,
  }) =>
      _client.post(
        '/api/auth/request-college',
        ApiClient.objectBody,
        body: <String, Object?>{
          'name': name,
          'collegeName': collegeName,
          'collegeEmail': collegeEmail,
          'personalEmail': personalEmail,
        },
        flags: const RequestFlags(public: true),
      );

  /// `GET /api/users/campus`.
  Future<List<CampusUserItem>> getCampusUsers({
    int limit = 50,
    int offset = 0,
  }) =>
      _client.get(
        '/api/users/campus',
        (data) {
          final list = data is List
              ? data
              : (JsonReader.mapOrNull(data)?['users'] as List?);
          if (list == null) return const <CampusUserItem>[];
          return List.unmodifiable([
            for (final item in list)
              if (item is Map) CampusUserItem.fromJson(item),
          ]);
        },
        query: {'limit': limit, 'offset': offset},
      );

  /// `GET /api/users/directory`.
  Future<DirectoryPage> getDirectory({
    String? search,
    String? course,
    String? branch,
    int? year,
    int limit = 30,
    String? cursor,
  }) =>
      _client.get(
        '/api/users/directory',
        DirectoryPage.fromJson,
        query: <String, Object?>{
          'limit': limit,
          if (search != null && search.trim().isNotEmpty)
            'search': search.trim(),
          if (course != null && course.isNotEmpty && course != 'All')
            'course': course,
          if (branch != null && branch.isNotEmpty && branch != 'All')
            'branch': branch,
          'year': ?year,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `GET /api/activities?limit=4&scope=campus` lightweight hub preview.
  Future<List<CampusActivityPreview>> getCampusActivitiesPreview({
    int limit = 4,
  }) =>
      _client.get(
        '/api/activities',
        (data) {
          final list = data is List
              ? data
              : (JsonReader.mapOrNull(data)?['activities'] as List?);
          if (list == null) return const <CampusActivityPreview>[];
          return List.unmodifiable([
            for (final item in list)
              if (item is Map) CampusActivityPreview.fromJson(item),
          ]);
        },
        query: {'limit': limit, 'scope': 'campus'},
      );
}
