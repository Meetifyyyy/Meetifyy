/// Canonical group settings values (`groupSettings.js`).
abstract final class GroupWhoCanJoin {
  static const anyone = 'ANYONE';
  static const approval = 'APPROVAL';

  static String normalize(String? value) {
    final v = (value ?? '').trim().toUpperCase().replaceAll(RegExp(r'[\s-]+'), '_');
    return v == 'APPROVAL' ||
            v == 'APPROVAL_REQUIRED' ||
            v == 'REQUEST_REQUIRED'
        ? approval
        : anyone;
  }
}

abstract final class GroupEditPermission {
  static const admin = 'ADMIN';
  static const everyone = 'EVERYONE';

  static String normalize(String? value) {
    final v = (value ?? '').trim().toUpperCase();
    return v == 'EVERYONE' || v == 'ALL_MEMBERS' || v == 'ALL'
        ? everyone
        : admin;
  }
}
